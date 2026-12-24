#!/bin/bash
set -eo pipefail

# Brings a machine to the state its platform declares: pulls this repo,
# upgrades system packages and installs any declared ones that are missing,
# installs or updates the release-built tools, relinks configs, and updates
# plugins. setup.sh bootstraps a machine and then hands off to this script, so
# every step must also work on a machine that has none of it yet.
#
# The work is a list of steps, queued at the bottom, defined by topic in lib/,
# and run by lib/ui.sh, which also draws the progress. Steps never wait for input. Steps the environment
# cannot work without abort the run; optional ones report a warning and carry
# on. Exit status: 0 clean, 1 aborted, 2 finished with warnings.

DOTFILES="$HOME/.dotfiles"
PLATFORM_FILE="$DOTFILES/.platform"
LOCK="$DOTFILES/.update.lock"
RESET_PLATFORM=false
SKIP_PULL=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--platform) RESET_PLATFORM=true; shift ;;
    --skip-pull) SKIP_PULL=true; shift ;;
    *) echo "Usage: $0 [-p|--platform]"; exit 1 ;;
  esac
done

# Under Ansible, or when setup.sh runs this before the first login, zshrc's
# PATH additions are absent. Add the user-level install locations the steps
# below rely on.
export PATH="$HOME/.cargo/bin:$HOME/.opencode/bin:$HOME/.local/bin:/usr/local/bin:$PATH"

# the display, and the functions steps report through
source "$DOTFILES/lib/ui.sh"

# Stop before any step has run.
abort() {
  clear_window
  echo "${RED}✗${NC} $1" >&2
  exit 1
}

# --- lock ---

# Allow one run at a time. The lock is a symlink whose target is the owner's
# PID, so taking it and recording the owner are one atomic step. A lock whose
# owner is gone, or whose PID now belongs to another program, is taken over.
acquire_lock() {
  local owner

  if ! ln -s "$$" "$LOCK" 2>/dev/null; then
    owner=$(readlink "$LOCK" || true)
    # the PID survives starting over after a pull, so the lock may be ours
    if [[ "$owner" != "$$" ]]; then
      if [[ -n "$owner" && "$(ps -p "$owner" -o command= 2>/dev/null)" == *update.sh* ]]; then
        abort "another dotup is already running (pid $owner)"
      fi
      rm -f "$LOCK"
      ln -s "$$" "$LOCK" 2>/dev/null || abort "could not lock $LOCK"
    fi
  fi
  trap 'ui_cleanup; rm -f "$LOCK"' EXIT
}

acquire_lock

# --- platform ---

if [[ ! -f "$PLATFORM_FILE" ]] || $RESET_PLATFORM; then
  echo ""
  echo "select your platform:"
  echo ""
  echo "  1) mac"
  echo "  2) vps"
  echo "  3) proxmox"
  echo "  4) workstation"
  echo ""
  while true; do
    read -rp "  choose [1-4]: " choice
    case "$choice" in
      1) PLATFORM="mac"; break ;;
      2) PLATFORM="vps"; break ;;
      3) PLATFORM="proxmox"; break ;;
      4) PLATFORM="workstation"; break ;;
      *) echo "  invalid choice"; echo "" ;;
    esac
  done
  echo "$PLATFORM" > "$PLATFORM_FILE"
fi

PLATFORM=$(cat "$PLATFORM_FILE")
case "$PLATFORM" in
  mac|vps|proxmox|workstation) ;;
  *) abort "unknown platform '$PLATFORM' in $PLATFORM_FILE" ;;
esac

# --- dotfiles ---

# Pull this repo and report how many files changed. Fast-forward only: a rebase
# or merge that stops on a conflict would leave half-merged files for the steps
# below to install. When the pull fails, the run continues with the checkout as
# it is.
pull_dotfiles() {
  local before after count

  before=$(git -C "$DOTFILES" rev-parse HEAD)
  if ! run git -C "$DOTFILES" pull --no-rebase --ff-only; then
    warn "dotfiles pull failed, continuing with the current checkout"
    return 0
  fi
  after=$(git -C "$DOTFILES" rev-parse HEAD)

  if [[ "$before" == "$after" ]]; then
    success "dotfiles up to date"
    return 0
  fi
  count=$(git -C "$DOTFILES" diff --name-only "$before" "$after" | wc -l | tr -d ' ')
  changed "dotfiles updated ($count files changed)"
}

# --- main ---

trap interrupted INT TERM

# git and ssh fail rather than ask for a password, a passphrase, or an unknown
# host key. A configured core.sshCommand is kept, since GIT_SSH_COMMAND would
# replace it.
export GIT_TERMINAL_PROMPT=0
GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-$(git config --get core.sshCommand || echo ssh)} -o BatchMode=yes"
export GIT_SSH_COMMAND

# The pull runs on its own, before the rest is read, so that this run uses the
# new version of everything. --skip-pull comes from setup.sh straight after
# cloning.
if $SKIP_PULL; then
  ui_init
elif [[ -z "${DOTUP_REVISION:-}" ]]; then
  revision=$(git -C "$DOTFILES" rev-parse HEAD)
  ui_init
  plan "dotfiles" 120 pull_dotfiles
  run_plan
  # Start over in the new version when it changed. The platform choice is
  # already saved, so -p is not passed on to ask again.
  if [[ "$(git -C "$DOTFILES" rev-parse HEAD)" != "$revision" ]]; then
    clear_window
    ui_cleanup
    DOTUP_REVISION="$revision" DOTUP_SECONDS="$SECONDS" exec "$DOTFILES/update.sh"
  fi
else
  # started over: carry on with the clock and the log, and list what the pull did
  SECONDS=${DOTUP_SECONDS:-$SECONDS}
  ui_init resume
  count=$(git -C "$DOTFILES" diff --name-only "$DOTUP_REVISION" HEAD | wc -l | tr -d ' ')
  unset DOTUP_REVISION DOTUP_SECONDS
  carry_over "dotfiles" "dotfiles updated ($count files changed)"
fi

# package lists and helpers, then the steps
source "$DOTFILES/lib/common.sh"
source "$DOTFILES/lib/tools.sh"
source "$DOTFILES/lib/configs.sh"
source "$DOTFILES/lib/plugins.sh"

# Queue every step with its time limit in seconds. The limits only catch a
# stuck step, so they are far above what a slow connection needs. upgrade_apt
# has none: stopping dpkg partway leaves packages half installed.

# system packages, then the tools released outside them
if [[ "$PLATFORM" == "mac" ]]; then
  source "$DOTFILES/lib/mac.sh"
  init_brew
  plan "homebrew definitions" 600 update_brew
  plan "homebrew packages" 3600 upgrade_formulae
  plan "homebrew casks" 3600 upgrade_casks
else
  source "$DOTFILES/lib/linux.sh"
  init_linux
  plan "package lists" 1200 prepare_apt
  plan "system packages" 0 upgrade_apt
  plan "newsboat" 900 update_newsboat_snap
  plan "neovim" 900 update_nvim
  plan "lazygit" 600 update_lazygit
  plan "starship" 600 update_starship
  if [[ "$PLATFORM" == "workstation" ]]; then
    plan "nerd font" 900 install_linux_font
  fi
fi
plan "opencode" 900 update_opencode
if claude_wanted; then
  plan "claude code" 900 update_claude
fi
plan "rust" 1800 update_rust

# configs
plan "config links" 300 link_configs
plan "newsboat config" 60 install_newsboat_config
plan "opencode config" 60 install_opencode_config
if claude_wanted; then
  plan "claude config" 60 install_claude_config
fi
plan "weechat config" 120 install_weechat_config
plan "agent skills" 180 update_skills

# plugins
plan "zsh plugins" 300 update_zsh_plugins
plan "lazyvim plugins" 900 sync_lazyvim
plan "treesitter parsers" 1500 update_treesitter_parsers

run_plan

# Debian and Ubuntu flag a pending reboot here for kernel and core library
# updates; Proxmox VE does not, so the kernel check in upgrade_apt covers it.
if [[ "$PLATFORM" != "mac" && -f /var/run/reboot-required ]]; then
  REBOOT_NEEDED=true
fi
print_summary
if $ABORTED; then
  exit 1
elif [[ ${#PROBLEMS[@]} -gt 0 ]]; then
  exit 2
fi
