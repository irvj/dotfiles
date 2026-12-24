#!/bin/bash
set -eo pipefail

# Runs the real vps route on a disposable CI server, from this checkout, then
# logs in over SSH the way its owner would. Run as root. The server is set up to
# be awkward: SSH on a second port, passwords on, root's key restricted as cloud
# images do, and another process holding apt's lock. It replaces the SSH and
# firewall configuration, so it refuses to run outside CI.

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI" >&2; exit 1; }

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
WORK=$(mktemp -d)
PORT=2222

fail() { echo "FAIL: $1" >&2; exit 1; }

# Run a command on this server over SSH as a user, with the test key only.
login() {
  local user="$1"
  shift
  ssh -p "$PORT" -i "$WORK/key" -o IdentitiesOnly=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    -o NumberOfPasswordPrompts=0 "$user@127.0.0.1" "$@" < /dev/null
}

# Check that the login user gets in with sudo, and that nothing else does.
check_logins() {
  local refusal

  [[ "$(login deploy 'sudo -n whoami')" == root ]] || fail "deploy cannot log in and use sudo"
  if login root true 2> /dev/null; then
    fail "root can still log in"
  fi
  # the refusal names every method the server would accept
  refusal=$(ssh -p "$PORT" -o PubkeyAuthentication=no -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o NumberOfPasswordPrompts=0 \
    deploy@127.0.0.1 true 2>&1 < /dev/null || true)
  [[ "$refusal" == *"(publickey)"* ]] || fail "more than keys is accepted: $refusal"
  grep -qE "^$PORT/tcp +ALLOW" <<< "$(ufw status)" || fail "the firewall does not allow port $PORT"
}

# undo what only GitHub's image does: it points every user's XDG_CONFIG_HOME at
# the runner's home, and makes /usr/share writable by all, which compinit rejects
unset XDG_CONFIG_HOME
sed -i '/^XDG_CONFIG_HOME=/d' /etc/environment
chmod -R go-w /usr/share

# setup.sh clones from GitHub; hand it this checkout instead
git config --system --add safe.directory '*'
git clone -q --bare "$REPO" /srv/dotfiles.git
chmod -R a+rX /srv/dotfiles.git
git config --system url./srv/dotfiles.git.insteadOf https://github.com/irvj/dotfiles.git

ssh-keygen -q -t ed25519 -N '' -f "$WORK/key"
mkdir -p /root/.ssh /etc/ssh/sshd_config.d
echo "no-port-forwarding,command=\"echo 'Please login as the user \\\"ubuntu\\\" rather than the user \\\"root\\\".';echo;sleep 10;exit 142\" $(cat "$WORK/key.pub")" \
  > /root/.ssh/authorized_keys
chmod 700 /root/.ssh
chmod 600 /root/.ssh/authorized_keys
printf '%s\n' "Port 22" "Port $PORT" "PermitRootLogin yes" "PasswordAuthentication yes" \
  "KbdInteractiveAuthentication yes" > /etc/ssh/sshd_config.d/50-cloud-init.conf
systemctl daemon-reload
if systemctl is-active --quiet ssh.socket; then
  systemctl restart ssh.socket
fi
systemctl restart ssh
grep -q "Please login as" <<< "$(login root true 2> /dev/null)" || fail "the server is not set up as intended"

python3 - <<'PY' &
import fcntl, time
lock = open("/var/lib/apt/lists/lock", "w")
fcntl.lockf(lock, fcntl.LOCK_EX)
time.sleep(20)
PY
sleep 1

echo "=== first run"
bash -s vps < "$REPO/setup.sh" 2>&1 | tee "$WORK/log"
grep -q "Waiting for another package manager" "$WORK/log" || fail "setup did not wait for apt's lock"
check_logins

echo "=== second run"
bash -s vps -y < "$REPO/setup.sh" 2>&1 | tee -a "$WORK/log"
check_logins
if grep -q "Some optional steps failed" "$WORK/log"; then
  fail "setup finished with problems"
fi

# what the server is for: a shell that starts without complaint, and an editor
output=$(login deploy 'zsh -ic exit' 2>&1)
[[ -z "$output" ]] || fail "zsh printed: $output"
login deploy 'zsh -ic "nvim --headless +qa"'
echo "=== all logins checked"
