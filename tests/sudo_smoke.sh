#!/bin/bash
set -eo pipefail

# Runs the real dotup in a simulated terminal, as a new user whose sudo asks for
# a password: usage: sudo_smoke.sh, as root. Checks that dotup asks exactly once
# and that the login lasts, even when it was given before the run and would
# expire partway through. It creates a user and installs packages, so it refuses
# to run outside CI.

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI" >&2; exit 1; }

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
WORK=$(mktemp -d)
PROMPT="[sudo] password for tester:"

fail() { echo "FAIL: $1" >&2; exit 1; }
trap 'echo "FAIL: line $LINENO: $BASH_COMMAND" >&2' ERR

# Run a command as the user in its own terminal, typing a password at each
# prompt. Prints the final screen and returns the command's status.
in_terminal() {
  local password="$1"
  shift
  sudo -H -u tester env TERMINAL_ANSWER="$password" TERMINAL_TIMEOUT=900 \
    python3 /home/tester/.dotfiles/tests/terminal.py --answer "$PROMPT" "$@" 2>&1
}

# undo what only GitHub's image does; see setup_smoke.sh
unset XDG_CONFIG_HOME
sed -i '/^XDG_CONFIG_HOME=/d' /etc/environment

password=$(openssl rand -hex 12)
adduser --disabled-password --gecos "" tester
chpasswd <<< "tester:$password"
usermod -aG sudo tester
# a login that expires within 90 seconds, so only refreshing keeps it alive
echo 'Defaults:tester timestamp_timeout=1.5' > /etc/sudoers.d/tester
chmod 0440 /etc/sudoers.d/tester
visudo -c -f /etc/sudoers.d/tester

cp -R "$REPO" /home/tester/.dotfiles
echo workstation > /home/tester/.dotfiles/.platform
chown -R tester: /home/tester/.dotfiles

cd /home/tester
if sudo -H -u tester sudo -n true 2> /dev/null; then
  fail "sudo does not ask the user for a password"
fi

echo "=== wrong password"
status=0
in_terminal "not the password" .dotfiles/update.sh --skip-pull > "$WORK/wrong" || status=$?
cat "$WORK/wrong"
[[ "$status" -eq 1 ]] || fail "expected exit 1, got $status"
grep -q "sudo is needed to update this machine" "$WORK/wrong" || fail "no reason given"

# a step longer than the login, which was given before the steps began
cat > "$WORK/expiry.sh" <<'STEPS'
#!/bin/bash
set -eo pipefail
DOTFILES="$HOME/.dotfiles"
PLATFORM=workstation
export XDG_STATE_HOME="$HOME/expiry-state"
source "$DOTFILES/lib/common.sh"
source "$DOTFILES/lib/ui.sh"
source "$DOTFILES/lib/linux.sh"
trap ui_cleanup EXIT
sudo -v
ui_init
init_linux
long_step() { sleep 130; }
sudo_step() { run $SUDO true || warn "the sudo login expired"; }
plan "long step" 0 long_step
plan "sudo step" 0 sudo_step
run_plan
print_summary
[[ ${#PROBLEMS[@]} -eq 0 ]]
STEPS
chmod 755 "$WORK" "$WORK/expiry.sh"
in_terminal "$password" bash "$WORK/expiry.sh" > "$WORK/expiry" &
expiry=$!

echo "=== right password"
status=0
in_terminal "$password" .dotfiles/update.sh --skip-pull > "$WORK/right" || status=$?
cat "$WORK/right"
[[ "$status" -eq 0 ]] || fail "expected exit 0, got $status"
grep -qx "answered: 1" "$WORK/right" || fail "dotup did not ask exactly once"

echo "=== login given before the run"
status=0
wait "$expiry" || status=$?
cat "$WORK/expiry"
[[ "$status" -eq 0 ]] || fail "the login did not last through a long step"
grep -qx "answered: 1" "$WORK/expiry" || fail "the password was asked for again"
echo "=== sudo checked"
