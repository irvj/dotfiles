#!/bin/bash
set -eo pipefail

# Bootstraps a machine: the one-time work (server provisioning, the optional
# shell reset, cloning this repo, recording the platform), then hands off to
# update.sh, which installs and configures everything else. Safe to re-run.

# the vps route's login user; override with --user
VPS_USER="deploy"
VPS_USER_SET=false
DOTFILES_REPO="https://github.com/irvj/dotfiles.git"
AUTO_YES=false

# --- argument parsing ---

# Print usage and exit 1.
usage() {
  echo "Usage: $0 <mac|vps|proxmox|workstation> [-y] [--user NAME]"
  echo ""
  echo "  mac          Personal Mac setup (run as current user)"
  echo "  vps          VPS provisioning (run as root)"
  echo "  proxmox      Proxmox host setup (run as root)"
  echo "  workstation  Linux workstation setup (run as current user)"
  echo "  -y           Skip reset confirmation prompt"
  echo "  --user NAME  vps only: the login user to create or use (default: deploy)"
  exit 1
}

[[ $# -lt 1 ]] && usage

PLATFORM="$1"
shift

case "$PLATFORM" in
  mac|vps|proxmox|workstation) ;;
  *) usage ;;
esac

while [[ $# -gt 0 ]]; do
  case "$1" in
    -y) AUTO_YES=true; shift ;;
    --user)
      [[ $# -ge 2 ]] || usage
      VPS_USER="$2"
      VPS_USER_SET=true
      shift 2
      ;;
    *) usage ;;
  esac
done

if $VPS_USER_SET && [[ "$PLATFORM" != "vps" ]]; then
  echo "Error: --user applies only to the vps route."
  exit 1
fi
# Debian's default username rule, which also keeps the name free of dots:
# sudo ignores a sudoers.d file whose name contains one.
if [[ ! "$VPS_USER" =~ ^[a-z_][a-z0-9_-]*$ || "$VPS_USER" == "root" ]]; then
  echo "Error: '$VPS_USER' is not a valid login user for the vps route."
  exit 1
fi

# enforce privilege model
if [[ "$PLATFORM" == "vps" || "$PLATFORM" == "proxmox" ]]; then
  if [[ $EUID -ne 0 ]]; then
    echo "Error: $PLATFORM setup must be run as root."
    exit 1
  fi
elif [[ "$PLATFORM" == "workstation" ]]; then
  if [[ $EUID -eq 0 ]]; then
    echo "Error: workstation setup should be run as your normal user, not root."
    exit 1
  fi
fi

# the route has to match the machine: each one installs with its own package
# manager, and the vps route would lock down a Proxmox host's SSH
if [[ "$PLATFORM" == "mac" ]]; then
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: the mac route only runs on macOS."
    exit 1
  fi
elif ! command -v apt-get &>/dev/null; then
  echo "Error: the $PLATFORM route needs a Debian or Ubuntu based system."
  exit 1
elif [[ "$PLATFORM" == "vps" ]] && command -v pveversion &>/dev/null; then
  echo "Error: this is a Proxmox host; use the proxmox route."
  exit 1
fi

# --- utility functions ---

# give up on a stalled transfer rather than hang; matches fetch in
# lib/common.sh, which is not available until the repo is cloned
fetch() {
  curl --connect-timeout 15 --speed-limit 1024 --speed-time 30 "$@"
}

# Print a banner for the next setup step.
print_header() {
  echo ""
  echo "=========================================="
  echo " $1"
  echo "=========================================="
  echo ""
}

# Ask a yes/no question; -y answers yes.
confirm() {
  if $AUTO_YES; then
    return 0
  fi
  # under `curl | bash` stdin is the script itself, so read the answer from
  # the terminal; with no terminal the answer is no
  local response
  if ! : 2>/dev/null < /dev/tty; then
    echo "$1 [y/N] no terminal to answer; pass -y to proceed"
    return 1
  fi
  read -rp "$1 [y/N] " response < /dev/tty || return 1
  [[ "$response" =~ ^[Yy]$ ]]
}

# --- reset shell ---

# Offer to move an existing shell, nvim, and tmux setup out of the way, into a
# timestamped directory in the same home. Does nothing when there is none.
reset_shell() {
  local home_dir="$1" run_cmd="$2" path backup existing=()

  for path in .oh-my-zsh .p10k.zsh .zshrc .zsh .config/starship.toml \
    .config/nvim .local/share/nvim .local/state/nvim .cache/nvim \
    .tmux .tmux.conf; do
    if [[ -e "$home_dir/$path" || -L "$home_dir/$path" ]]; then
      existing+=("$path")
    fi
  done
  if [[ ${#existing[@]} -eq 0 ]]; then
    return 0
  fi

  print_header "Reset shell environment"
  backup="$home_dir/.setup-backup.$(date +%Y%m%d%H%M%S)"
  echo "This will move these to $backup:"
  printf '  ~/%s\n' "${existing[@]}"
  echo ""

  if ! confirm "Proceed with reset?"; then
    echo "Skipping reset."
    return 0
  fi

  for path in "${existing[@]}"; do
    $run_cmd mkdir -p "$(dirname "$backup/$path")"
    $run_cmd mv "$home_dir/$path" "$backup/$path"
  done
  echo "Reset complete. Delete $backup once you no longer need it."
}

# --- linux bootstrap packages ---

# Seconds to wait for another process, such as a new server's automatic
# updates, to release apt's locks.
APT_LOCK_TIMEOUT=600

# Run apt-get so that it never asks a question and waits for the dpkg lock. The
# first argument is the command to run it with, "sudo" or nothing.
apt_get() {
  local run_cmd="$1"
  shift
  $run_cmd env LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
    -o DPkg::Lock::Timeout="$APT_LOCK_TIMEOUT" "$@" < /dev/null
}

# Update the package lists, waiting for the list lock, which
# DPkg::Lock::Timeout does not cover.
apt_update() {
  local output deadline=$((SECONDS + APT_LOCK_TIMEOUT))

  while ! output=$(apt_get "$1" update 2>&1); do
    if [[ "$output" == *"Could not get lock"* ]] && ((SECONDS < deadline)); then
      echo "Waiting for another package manager to finish..."
      sleep 10
      continue
    fi
    printf '%s\n' "$output" >&2
    if [[ "$output" == *enterprise.proxmox.com* ]]; then
      echo "" >&2
      echo "Error: this host uses Proxmox's enterprise repository, which needs a" >&2
      echo "subscription. Without one, open the node's Updates > Repositories page," >&2
      echo "disable the enterprise repositories, add the no-subscription one, and run" >&2
      echo "setup again." >&2
    fi
    return 1
  done
}

# Just enough to clone this repo, plus gnupg for the apt repository keys
# update.sh adds. update.sh upgrades the system and installs the declared
# package set from lib/common.sh.
install_bootstrap_packages() {
  local run_cmd="$1"

  print_header "Install bootstrap packages"

  apt_update "$run_cmd"
  apt_get "$run_cmd" install -y git curl ca-certificates gnupg
}

# --- vps hardening ---

# A re-run on a server already in use changes how it is logged in to, so say
# what will change and ask first. A fresh server, where the user does not
# exist yet, is not asked. Declining, or having no terminal to answer without
# -y, exits before anything is installed or changed.
confirm_existing_vps() {
  local home

  if ! id "$VPS_USER" &>/dev/null; then
    return 0
  fi
  home=$(getent passwd "$VPS_USER" | cut -d: -f6)

  print_header "Existing user: $VPS_USER"

  if [[ -d "$home/.dotfiles" ]]; then
    echo "$VPS_USER already exists and has the dotfiles installed."
  else
    echo "$VPS_USER already exists on this machine."
  fi
  echo "Continuing will:"
  echo "  - add $VPS_USER to the sudo group, with passwordless sudo unless"
  echo "    /etc/sudoers.d/$VPS_USER already has other rules"
  echo "  - add root's SSH keys to $VPS_USER's (keys already there are kept)"
  echo "  - turn off SSH login as root and SSH password login"
  echo "  - enable ufw allowing SSH; unless ufw already has rules for them,"
  echo "    all other incoming ports (a web server's 80/443, say) are blocked"
  echo "  - then offer the shell reset and install the dotfiles environment"
  echo ""

  if ! confirm "Continue?"; then
    echo "Setup cancelled; nothing was changed."
    exit 1
  fi
}

# Stop the vps route before SSH has been changed.
refuse() {
  echo "Error: $1" >&2
  echo "SSH was not changed." >&2
  exit 1
}

# Print the keys in an authorized_keys file that give a normal login, one per
# line. Cloud images restrict root's key to a message naming the user to log in
# as; that key is the owner's, so it is printed without the restriction. A key
# tied to any other command, for backups, say, is left out: it was never meant
# to open a shell.
login_keys() {
  local file="$1" line key

  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^[[:space:]]*(#|$) ]]; then
      continue
    fi
    key=$(grep -oE '(ssh|ecdsa|sk)-[a-z0-9@.-]+ AAAA.*' <<< "$line" || true)
    if ! ssh-keygen -l -f /dev/stdin <<< "$key" &>/dev/null; then
      continue
    fi
    if [[ "$line" == *command=* ]]; then
      if [[ "$line" == *"Please login as the user"* ]]; then
        printf '%s\n' "$key"
      fi
      continue
    fi
    printf '%s\n' "$line"
  done < "$file"
}

# Print the value or values sshd uses for a setting when a user logs in.
sshd_setting() {
  local user="$1" name="$2" client

  # Match blocks can depend on where the connection comes from
  client="${SSH_CONNECTION%% *}"
  sshd -T -C "user=$user,host=${client:-localhost},addr=${client:-127.0.0.1}" 2>/dev/null |
    awk -v name="$name" 'tolower($1) == name { $1 = ""; print substr($0, 2) }'
}

# Print every port SSH answers on: the ones configured, the ones systemd
# listens on for it, and the one this session came in through.
ssh_ports() {
  {
    sshd_setting root port
    systemctl show ssh.socket --property=Listen 2>/dev/null |
      sed -n 's/.*:\([0-9][0-9]*\) (Stream).*/\1/p'
    awk '{ print $4 }' <<< "${SSH_CONNECTION:-}"
  } | grep -E '^[0-9]+$' | sort -un || true
}

# Return whether one of the names matches one of the patterns, which arrive one
# or more to a line as sshd prints them. The host part of a USER@HOST pattern is
# ignored.
matches_any() {
  local patterns="$1" pattern name
  shift

  set -f
  for pattern in $patterns; do
    for name in "$@"; do
      # shellcheck disable=SC2053  # the right side is a pattern
      if [[ "$name" == ${pattern%%@*} ]]; then
        set +f
        return 0
      fi
    done
  done
  set +f
  return 1
}

# Refuse to go on when an sshd setting would keep the login user out.
check_ssh_access() {
  local groups value

  groups=$(id -Gn "$VPS_USER")
  value=$(sshd_setting "$VPS_USER" allowusers)
  if [[ -n "$value" ]] && ! matches_any "$value" "$VPS_USER"; then
    refuse "sshd's AllowUsers setting does not include $VPS_USER."
  fi
  value=$(sshd_setting "$VPS_USER" allowgroups)
  # shellcheck disable=SC2086  # one argument per group
  if [[ -n "$value" ]] && ! matches_any "$value" $groups; then
    refuse "sshd's AllowGroups setting includes none of $VPS_USER's groups."
  fi
  if matches_any "$(sshd_setting "$VPS_USER" denyusers)" "$VPS_USER"; then
    refuse "sshd's DenyUsers setting includes $VPS_USER."
  fi
  value=$(sshd_setting "$VPS_USER" denygroups)
  # shellcheck disable=SC2086
  if matches_any "$value" $groups; then
    refuse "sshd's DenyGroups setting includes one of $VPS_USER's groups."
  fi
  if [[ "$(sshd_setting "$VPS_USER" pubkeyauthentication)" != "yes" ]]; then
    refuse "sshd does not accept SSH keys (PubkeyAuthentication)."
  fi
  value=" $(sshd_setting "$VPS_USER" authorizedkeysfile) "
  if [[ "$value" != *" .ssh/authorized_keys "* && "$value" != *" %h/.ssh/authorized_keys "* ]]; then
    refuse "sshd reads keys from$value rather than .ssh/authorized_keys."
  fi
}

# Return whether sshd accepts its configuration and, for both root and the login
# user, allows neither root logins nor passwords.
ssh_is_locked_down() {
  local user

  sshd -t || return 1
  for user in root "$VPS_USER"; do
    [[ "$(sshd_setting "$user" permitrootlogin)" == "no" &&
      "$(sshd_setting "$user" passwordauthentication)" == "no" &&
      "$(sshd_setting "$user" kbdinteractiveauthentication)" == "no" ]] || return 1
  done
}

# Turn off root and password logins. Everything is put back when sshd rejects
# the result, will not restart, or would still allow them, so a failure never
# leaves a configuration that breaks SSH at the next reboot.
lock_down_ssh() {
  local config="/etc/ssh/sshd_config" dropin="/etc/ssh/sshd_config.d/01-hardening.conf"
  local saved settings

  settings="PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no"
  saved=$(mktemp -d)
  cp -p "$config" "$saved/config"
  if [[ -f "$dropin" ]]; then
    cp -p "$dropin" "$saved/dropin"
  fi

  # sshd uses the first value it reads for a setting, and the main config
  # includes the drop-ins near its top. The 01- prefix sorts ahead of
  # cloud-init's 50-cloud-init.conf, which turns passwords on.
  mkdir -p "$(dirname "$dropin")"
  printf '%s\n' "$settings" > "$dropin"
  # a config without that Include needs the settings themselves at its top
  if ! ssh_is_locked_down 2>/dev/null; then
    { printf '%s\n\n' "$settings"; cat "$saved/config"; } > "$config"
  fi

  if ssh_is_locked_down && restart_ssh; then
    rm -rf "$saved"
    return 0
  fi

  cat "$saved/config" > "$config"
  if [[ -f "$saved/dropin" ]]; then
    cat "$saved/dropin" > "$dropin"
  else
    rm -f "$dropin"
  fi
  rm -rf "$saved"
  restart_ssh || true
  echo "Error: sshd did not take the new settings, so the previous ones were restored." >&2
  echo "Look for a Match block in $config that allows root or password logins." >&2
  exit 1
}

restart_ssh() { systemctl restart ssh 2>/dev/null || systemctl restart sshd; }

# Refuse the vps route on a server its login user could not get back into. Runs
# before anything is installed or changed.
check_vps() {
  local home=""

  command -v sshd &>/dev/null || refuse "no SSH server is installed."
  if id "$VPS_USER" &>/dev/null; then
    home=$(getent passwd "$VPS_USER" | cut -d: -f6)
  fi
  if [[ -z "$(login_keys /root/.ssh/authorized_keys)" ]] &&
    [[ -z "$home" || -z "$(login_keys "$home/.ssh/authorized_keys")" ]]; then
    refuse "no usable SSH key in /root/.ssh/authorized_keys. Add yours before running the vps route."
  fi
}

# Creates or adopts the login user and sets VPS_HOME. The user may already
# exist with its own keys and sudo rules, so both are added to, never replaced.
create_vps_user() {
  local sudoers sudoers_rule sudoers_tmp ssh_dir keys key

  print_header "Set up $VPS_USER"

  apt_get "" install -y ufw sudo

  if ! id "$VPS_USER" &>/dev/null; then
    adduser --disabled-password --gecos "" "$VPS_USER"
  fi
  usermod -aG sudo "$VPS_USER"
  VPS_HOME=$(getent passwd "$VPS_USER" | cut -d: -f6)

  # Passwordless sudo, which update.sh needs to run its package steps without
  # a terminal. Validated before it is installed: a malformed file in
  # sudoers.d breaks sudo for every user. A file already there with other
  # rules belongs to someone else and is left alone.
  sudoers="/etc/sudoers.d/$VPS_USER"
  sudoers_rule="$VPS_USER ALL=(ALL) NOPASSWD:ALL"
  if [[ -f "$sudoers" && "$(cat "$sudoers")" != "$sudoers_rule" ]]; then
    echo "Note: $sudoers already has other rules; leaving it unchanged."
    echo "  Without passwordless sudo, dotup asks for $VPS_USER's password."
  else
    sudoers_tmp=$(mktemp)
    echo "$sudoers_rule" > "$sudoers_tmp"
    visudo -c -q -f "$sudoers_tmp"
    install -m 0440 -o root -g root "$sudoers_tmp" "$sudoers"
    rm -f "$sudoers_tmp"
  fi

  # Add root's SSH keys to the user's, skipping any already there. Keys the
  # user already has are kept. A file whose last line lacks a newline gets one
  # first, or the next key would be glued onto that line.
  ssh_dir="$VPS_HOME/.ssh"
  keys="$ssh_dir/authorized_keys"
  mkdir -p "$ssh_dir"
  touch "$keys"
  if [[ -s "$keys" && -n "$(tail -c1 "$keys")" ]]; then
    echo >> "$keys"
  fi
  while IFS= read -r key; do
    if ! grep -qxF -- "$key" "$keys"; then
      printf '%s\n' "$key" >> "$keys"
    fi
  done < <(login_keys /root/.ssh/authorized_keys)
  chown -R "$VPS_USER:" "$ssh_dir"
  chmod 700 "$ssh_dir"
  chmod 600 "$keys"
  # sshd ignores the keys of a user whose home others can write to
  chmod go-w "$VPS_HOME"
}

# Lock down SSH and turn on the firewall, once it is certain the login user can
# still get in.
harden_vps() {
  local port

  print_header "Harden VPS"

  # with socket activation the privilege separation directory may not exist
  # yet, and sshd cannot check its configuration without it
  mkdir -p /run/sshd
  sshd -t || refuse "sshd rejects its current configuration."
  check_ssh_access

  # read before the restart, while the ports are the ones in use
  SSH_PORTS=$(ssh_ports)
  if [[ -z "$SSH_PORTS" ]]; then
    refuse "could not tell which port SSH uses."
  fi

  lock_down_ssh

  for port in $SSH_PORTS; do
    ufw allow "$port/tcp"
  done
  ufw --force enable
}

# Say how to check the new login while there is still a session to fix it from.
remind_vps_login() {
  local port="${SSH_PORTS%%$'\n'*}" option=""

  if [[ "$port" != "22" ]]; then
    option="-p $port "
  fi
  print_header "Done. Keep this session open and check the new login"
  echo "In another terminal: ssh $option$VPS_USER@<this server>"
  echo "Root and password logins are off, so close this session only once that works."
}

# --- mac setup ---

# Install Homebrew unless it is already present.
install_homebrew() {
  print_header "Install Homebrew"

  if command -v brew &>/dev/null || [[ -x /opt/homebrew/bin/brew || -x /usr/local/bin/brew ]]; then
    echo "Homebrew already installed."
    return 0
  fi

  # fetch first: a failed download inside the argument would hand bash an
  # empty script, which succeeds
  local brew_installer
  brew_installer=$(fetch -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)
  # under `curl | bash` stdin is this script. The installer needs a terminal
  # there, or it gives up instead of asking for the sudo password
  if [[ ! -t 0 ]] && : 2>/dev/null < /dev/tty; then
    /bin/bash -c "$brew_installer" < /dev/tty
  else
    /bin/bash -c "$brew_installer"
  fi
}

# --- shared functions ---

# Clone this repo into ~/.dotfiles, or pull it when it is already there. A pull
# that fails, over a local edit, say, is not a reason to stop: dotup reports it
# again. A directory that is not a complete clone is moved aside.
clone_dotfiles() {
  local home_dir="$1"
  local run_cmd="$2"
  local checkout="$home_dir/.dotfiles" backup

  print_header "Clone dotfiles"

  if [[ -d "$checkout/.git" ]] && $run_cmd git -C "$checkout" rev-parse --verify --quiet HEAD > /dev/null; then
    echo "Dotfiles already cloned, pulling latest..."
    if ! $run_cmd git -C "$checkout" pull --no-rebase --ff-only; then
      echo "Could not pull; continuing with the existing checkout."
    fi
    return 0
  fi
  if [[ -e "$checkout" ]]; then
    backup="$checkout.backup.$(date +%Y%m%d%H%M%S)"
    echo "$checkout is not a complete clone; moving it to $backup"
    $run_cmd mv "$checkout" "$backup"
  fi
  $run_cmd git clone "$DOTFILES_REPO" "$checkout"
}

# written as the target user, so a later `dotup -p` can rewrite it
write_platform() {
  local home_dir="$1"
  local run_cmd="$2"

  echo "$PLATFORM" | $run_cmd tee "$home_dir/.dotfiles/.platform" > /dev/null
}

# update.sh installs and configures everything else: packages, tools, configs,
# and plugins. --skip-pull, since the clone above is already current. It exits
# 2 when optional steps failed, which should not stop the rest of setup.
run_update() {
  local home_dir="$1"
  local run_cmd="$2"
  local status=0

  print_header "Install environment (update.sh)"

  $run_cmd "$home_dir/.dotfiles/update.sh" --skip-pull || status=$?
  case "$status" in
    0) ;;
    2) echo "Some optional steps failed (listed above); run dotup later to retry them." ;;
    *) echo "Error: update.sh failed." >&2; exit "$status" ;;
  esac
}

# Remind the user to create ~/.gitconfig.local, which gitconfig includes for
# the git identity; without it, commits fail with "please tell me who you are".
remind_git_identity() {
  local home_dir="$1"

  if [[ ! -f "$home_dir/.gitconfig.local" ]]; then
    echo ""
    echo "Reminder: set your git identity in $home_dir/.gitconfig.local"
    echo "  [user]"
    echo "      name = Your Name"
    echo "      email = you@example.com"
  fi
}

# --- main ---

case "$PLATFORM" in
  mac)
    reset_shell "$HOME" ""
    install_homebrew
    clone_dotfiles "$HOME" ""
    write_platform "$HOME" ""
    run_update "$HOME" ""

    remind_git_identity "$HOME"
    print_header "Done. Restart your terminal."
    ;;

  vps)
    # -H so every script update.sh runs sees the user's home
    AS_USER="sudo -H -u $VPS_USER"

    check_vps
    confirm_existing_vps
    install_bootstrap_packages ""
    create_vps_user
    harden_vps
    # the user cannot read root's home, where this usually starts
    cd "$VPS_HOME"
    reset_shell "$VPS_HOME" "$AS_USER"
    clone_dotfiles "$VPS_HOME" "$AS_USER"
    write_platform "$VPS_HOME" "$AS_USER"
    run_update "$VPS_HOME" "$AS_USER"
    chsh -s "$(command -v zsh)" "$VPS_USER"

    remind_git_identity "$VPS_HOME"
    remind_vps_login
    ;;

  proxmox)
    install_bootstrap_packages ""
    reset_shell "/root" ""
    clone_dotfiles "/root" ""
    write_platform "/root" ""
    run_update "/root" ""
    chsh -s "$(command -v zsh)" root

    remind_git_identity "/root"
    print_header "Done. Restart your shell."
    ;;

  workstation)
    install_bootstrap_packages "sudo"
    reset_shell "$HOME" ""
    clone_dotfiles "$HOME" ""
    write_platform "$HOME" ""
    run_update "$HOME" ""
    sudo chsh -s "$(command -v zsh)" "$(id -un)"

    remind_git_identity "$HOME"
    print_header "Done. Restart your terminal."
    ;;
esac
