#!/bin/bash
set -eo pipefail

# Brings a machine to the state its platform declares: pulls this repo,
# upgrades system packages and installs any declared ones that are missing,
# installs or updates the release-built tools, relinks configs, and updates
# plugins. setup.sh bootstraps a machine and then hands off to this script, so
# every step must also work on a machine that has none of it yet.
#
# The work is a list of steps, queued at the bottom and run by lib/ui.sh, which
# also draws the progress. Steps never wait for input. Steps the environment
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
  echo "${RED}✗${NC} $1" >&2
  exit 1
}

# Second column of `snap list` is the version; empty when the snap is absent.
snap_version() { snap list "$1" 2>/dev/null | awk 'NR==2 {print $2}' || true; }

# Installed tool versions without a leading "v", or "none" when absent. sed
# reads all of its input, so the tool is never cut off by SIGPIPE under
# pipefail.
nvim_version()     { nvim --version 2>/dev/null | sed -n '1s/^NVIM v//p' | grep . || echo "none"; }
lazygit_version()  { lazygit --version 2>/dev/null | sed -n 's/.*, version=\([^,]*\).*/\1/p' | grep . || echo "none"; }
starship_version() { starship --version 2>/dev/null | sed -n '1s/^starship //p' | grep . || echo "none"; }
claude_version()   { claude --version 2>/dev/null | sed -n '1s/ .*//p' | grep . || echo "none"; }
opencode_version() { opencode --version 2>/dev/null | sed -n '1s/^[^0-9]*//p' | grep . || echo "none"; }

# Claude Code, and its config, go on the routes you work from directly: mac,
# workstation, and vps. Never proxmox.
claude_wanted() {
  case "$PLATFORM" in
    mac|vps|workstation) return 0 ;;
    *) return 1 ;;
  esac
}

# --- lock ---

# Allow one run at a time. The lock is a symlink whose target is the owner's
# PID, so taking it and recording the owner are one atomic step. A lock whose
# owner is gone, or whose PID now belongs to another program, is taken over.
acquire_lock() {
  local owner

  if ! ln -s "$$" "$LOCK" 2>/dev/null; then
    owner=$(readlink "$LOCK" || true)
    # the PID survives the re-exec in pull_dotfiles, so the lock may be ours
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

# --- system packages: mac ---

# Settings shared by every brew step.
init_brew() {
  local brew_bin

  # brew is on PATH in an interactive shell through zshrc, but not under
  # setup.sh straight after installing it
  if ! command -v brew &>/dev/null; then
    for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      if [[ -x "$brew_bin" ]]; then
        eval "$("$brew_bin" shellenv)"
        break
      fi
    done
  fi
  command -v brew &>/dev/null || abort "homebrew not found"

  # `brew update` is a step of its own, so suppress the implicit one before
  # every install and upgrade; also drop the post-command env hints
  export HOMEBREW_NO_AUTO_UPDATE=1
  export HOMEBREW_NO_ENV_HINTS=1
  export HOMEBREW_NO_ASK=1
  # brew passes this to sudo, so a cask that needs a password fails at once
  # rather than waiting for one
  export SUDO_ASKPASS=/usr/bin/false
}

# Fetch the latest formula and cask definitions.
update_brew() {
  run brew update || die "brew update failed"
  success "homebrew definitions updated"
}

# Install any missing declared formulae, upgrade every formula, and report
# version changes for neovim, lazygit, and starship.
upgrade_formulae() {
  local nvim_before lazygit_before starship_before tool before after

  nvim_before=$(nvim_version)
  lazygit_before=$(lazygit_version)
  starship_before=$(starship_version)

  # installs any formula added to the list since this machine was set up
  run brew install "${BREW_PACKAGES[@]}" || die "formula install failed"
  run brew upgrade --formula || die "homebrew upgrade failed"
  if [[ -z "$OUTPUT" ]]; then
    success "homebrew packages up to date"
  else
    success "homebrew packages upgraded"
  fi

  for tool in neovim lazygit starship; do
    case "$tool" in
      neovim)   before="$nvim_before";     after=$(nvim_version) ;;
      lazygit)  before="$lazygit_before";  after=$(lazygit_version) ;;
      starship) before="$starship_before"; after=$(starship_version) ;;
    esac
    if [[ "$before" != "$after" ]]; then
      changed "$tool v$before → v$after"
    else
      success "$tool v$after"
    fi
  done
}

# Install the JetBrains Mono Nerd Font cask if it is missing, and upgrade every
# cask. Apart from the formulae, since a cask that fails, because it needs a
# password, say, should not stop the run.
upgrade_casks() {
  if ! brew list --cask font-jetbrains-mono-nerd-font &>/dev/null; then
    if run brew install --cask font-jetbrains-mono-nerd-font; then
      changed "jetbrains mono nerd font installed"
    else
      warn "jetbrains mono nerd font install failed"
    fi
  fi
  if run brew upgrade --cask; then
    success "homebrew casks up to date"
  else
    warn "cask upgrade failed"
  fi
}

# --- system packages: linux ---

# Ask for the sudo password once, before the display starts, if one is needed.
# run_step keeps the credentials fresh from then on.
unlock_sudo() {
  if sudo -n true 2>/dev/null || [[ ! -t 0 ]]; then
    return 0
  fi
  echo "sudo is needed for the system packages."
  sudo -v || abort "sudo is needed to update this machine"
  SUDO_PASSWORD_GIVEN=true
  SUDO_REFRESHED=$SECONDS
}

# Settings shared by every apt and privileged step on the Linux routes.
init_linux() {
  SUDO=""
  if [[ "$PLATFORM" == "vps" || "$PLATFORM" == "workstation" ]]; then
    # -n: a step cannot answer a password prompt, so it fails instead
    SUDO="sudo -n"
    unlock_sudo
  fi

  detect_arch || abort "unsupported architecture"

  # A Proxmox VE host needs full-upgrade: plain upgrade holds back packages
  # that pull in new dependencies (a new kernel series, pve-manager), leaving
  # the host partially upgraded. Containers on the proxmox platform are not
  # PVE hosts and use upgrade. The host also skips newsboat and its snapd, and
  # weechat.
  PVE_HOST=false
  APT_UPGRADE="upgrade"
  if command -v pveversion &>/dev/null; then
    PVE_HOST=true
    APT_UPGRADE="full-upgrade"
  fi

  # apt never asks: every prompt takes its default, and locally modified
  # config files are kept. Another process holding the dpkg lock, such as
  # unattended-upgrades, is waited for. LC_ALL=C keeps apt's output in English
  # for the greps.
  APT_ENV=(LC_ALL=C DEBIAN_FRONTEND=noninteractive)
  APT_OPTS=(
    -o Dpkg::Options::=--force-confdef
    -o Dpkg::Options::=--force-confold
    -o DPkg::Lock::Timeout="$APT_LOCK_TIMEOUT"
  )
}

# Seconds to wait for another process to release apt's locks.
APT_LOCK_TIMEOUT=600

# Run apt-get with the settings from init_linux, its stderr joined to stdout so
# a captured failure keeps its reason.
apt_get() {
  $SUDO env "${APT_ENV[@]}" apt-get "${APT_OPTS[@]}" "$@" 2>&1 < /dev/null
}

# Run `apt-get update`, retrying while another process holds the package list
# lock, which DPkg::Lock::Timeout does not cover.
apt_update() {
  local output deadline=$((SECONDS + APT_LOCK_TIMEOUT))

  while ! output=$(apt_get update); do
    if [[ "$output" != *"Could not get lock"* ]] || ((SECONDS >= deadline)); then
      printf '%s\n' "$output"
      return 1
    fi
    sleep 5
  done
}

# Add the Charm apt repo for glow before the one `apt-get update` below.
# Returns non-zero when the repo is unavailable, so glow is left out rather
# than failing the whole package step.
ensure_charm_repo() {
  if [[ -f /etc/apt/sources.list.d/charm.list ]]; then
    return 0
  fi

  $SUDO mkdir -p /etc/apt/keyrings
  if ! fetch -fsSL https://repo.charm.sh/apt/gpg.key | $SUDO gpg --batch --yes --dearmor -o /etc/apt/keyrings/charm.gpg; then
    warn "charm apt repo unavailable, skipping glow"
    return 1
  fi
  if ! echo "deb [signed-by=/etc/apt/keyrings/charm.gpg] https://repo.charm.sh/apt/ * *" | \
    $SUDO tee /etc/apt/sources.list.d/charm.list > /dev/null; then
    warn "could not add the charm apt repo, skipping glow"
    return 1
  fi
}

# Docker Engine goes on the vps and workstation routes only, never proxmox or
# mac. It is also left out when docker is already provided some other way —
# Docker Desktop's WSL integration, or the distro's docker.io — since
# docker-ce conflicts with both.
docker_wanted() {
  case "$PLATFORM" in
    vps|workstation) ;;
    *) return 1 ;;
  esac
  if command -v docker &>/dev/null &&
    [[ "$(dpkg-query -W -f='${db:Status-Status}' docker-ce 2>/dev/null)" != "installed" ]]; then
    return 1
  fi
}

# Prints "<distro> <codename>" for the third-party apt repos published per
# distribution (Docker's and weechat.org's). Derivatives (Mint, Pop!_OS, LMDE)
# name the Ubuntu or Debian release they are built on; anything else prints
# nothing.
distro_release() {
  [[ -r /etc/os-release ]] || return 0
  (
    . /etc/os-release
    case "$ID" in
      ubuntu) echo "ubuntu ${UBUNTU_CODENAME:-$VERSION_CODENAME}" ;;
      debian) echo "debian $VERSION_CODENAME" ;;
      *)
        if [[ -n "${UBUNTU_CODENAME:-}" ]]; then
          echo "ubuntu $UBUNTU_CODENAME"
        elif [[ -n "${DEBIAN_CODENAME:-}" ]]; then
          echo "debian $DEBIAN_CODENAME"
        fi
        ;;
    esac
  )
}

# Add Docker's apt repo before the one `apt-get update`. Servers set up earlier
# already have these files at these paths, and apt rejects one repo listed
# twice with different keys, so the paths must not change. Returns non-zero
# when the repo is unavailable, so docker is left out rather than failing the
# whole package step.
ensure_docker_repo() {
  local distro codename

  if [[ -f /etc/apt/sources.list.d/docker.list ]]; then
    return 0
  fi

  read -r distro codename <<< "$(distro_release)"
  if [[ -z "$codename" ]]; then
    warn "no Docker apt repo for this distribution, skipping docker"
    return 1
  fi

  $SUDO install -m 0755 -d /etc/apt/keyrings
  if ! fetch -fsSL "https://download.docker.com/linux/$distro/gpg" | $SUDO tee /etc/apt/keyrings/docker.asc > /dev/null; then
    warn "docker apt repo unavailable, skipping docker"
    return 1
  fi
  $SUDO chmod a+r /etc/apt/keyrings/docker.asc
  if ! echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$distro $codename stable" | \
    $SUDO tee /etc/apt/sources.list.d/docker.list > /dev/null; then
    warn "could not add the docker apt repo, skipping docker"
    return 1
  fi
}

# Membership lets the user run docker without sudo. It takes effect at the
# next login, so the notice appears only on the run that adds it.
ensure_docker_group() {
  local user

  user=$(id -un)
  if [[ "$user" == "root" ]] || grep -qw docker <<< "$(id -nG "$user")"; then
    return 0
  fi
  if ! $SUDO usermod -aG docker "$user"; then
    warn "could not add $user to the docker group"
    return 0
  fi
  note "added $user to the docker group; log in again to use docker without sudo"
}

# Add weechat.org's apt repo before the one `apt-get update`, so weechat
# follows upstream releases rather than the distribution's build. The repo is
# added only once it publishes this release and architecture, which its Release
# file shows by indexing main/binary-<arch>/Packages (it has no Architectures
# field). Until then the same package names install the distribution's build,
# and a later run adds the repo when weechat.org publishes one; apt then
# upgrades to it.
# Returns non-zero when the repo is not in place.
ensure_weechat_repo() {
  local distro codename arch release key rc=0
  local base="https://weechat.org"

  if [[ -f /etc/apt/sources.list.d/weechat.sources ]]; then
    return 0
  fi

  read -r distro codename <<< "$(distro_release)"
  if [[ -z "$codename" ]]; then
    note "no weechat.org repo for this distribution, using its own weechat"
    return 1
  fi
  arch=$(dpkg --print-architecture)

  # curl exits 22 on an HTTP error: weechat.org has no such release. Anything
  # else is a network failure, which is worth a warning.
  release=$(fetch -fsSL "$base/$distro/dists/$codename/Release") || rc=$?
  if [[ $rc -eq 22 ]] || { [[ $rc -eq 0 ]] && ! grep -q " main/binary-$arch/Packages$" <<< "$release"; }; then
    note "weechat.org has no $codename $arch build, using the distribution's weechat"
    return 1
  fi
  if [[ $rc -ne 0 ]]; then
    warn "weechat.org repo unavailable, using the distribution's weechat"
    return 1
  fi

  if ! key=$(fetch -fsSL "$base/dev/info/debian_repository_signing_key_asc/") ||
    ! grep -q -- "-----BEGIN PGP PUBLIC KEY BLOCK-----" <<< "$key"; then
    warn "weechat.org signing key unavailable, using the distribution's weechat"
    return 1
  fi
  $SUDO install -m 0755 -d /etc/apt/keyrings
  printf '%s\n' "$key" | $SUDO tee /etc/apt/keyrings/weechat.asc > /dev/null
  $SUDO chmod a+r /etc/apt/keyrings/weechat.asc
  if ! printf '%s\n' \
    "Types: deb" \
    "URIs: $base/$distro" \
    "Suites: $codename" \
    "Components: main" \
    "Architectures: $arch" \
    "Signed-By: /etc/apt/keyrings/weechat.asc" | \
    $SUDO tee /etc/apt/sources.list.d/weechat.sources > /dev/null; then
    warn "could not add the weechat.org apt repo, using the distribution's weechat"
    return 1
  fi
  changed "added the weechat.org apt repo"
}

# Add the third-party apt repos and work out the packages this machine should
# have: the declared set, glow and Docker when their repos are available, and
# weechat from its own repo when it has one for this release. The list goes to
# a file for upgrade_apt, since a step cannot set variables for a later one.
prepare_apt() {
  local packages nr_conf nr_want

  packages=("${APT_PACKAGES[@]}")
  if ! $PVE_HOST; then
    packages+=("${SNAP_APT_PACKAGES[@]}")
    # without the repo, the distribution's weechat installs instead
    ensure_weechat_repo || true
    packages+=("${WEECHAT_APT_PACKAGES[@]}")
  fi
  if ensure_charm_repo; then
    packages+=(glow)
  fi
  if docker_wanted && ensure_docker_repo; then
    packages+=("${DOCKER_APT_PACKAGES[@]}")
  fi
  printf '%s\n' "${packages[@]}" > "$RUN_DIR/packages"

  # needrestart runs after every apt transaction and prints its scan progress,
  # which would clutter the output shown on a failure. Keep it quiet. Restart
  # mode is left alone: Ubuntu's apt hook already restarts services
  # automatically, and setting $nrconf{restart} would switch that Ubuntu mode
  # off.
  if [[ -d /etc/needrestart ]]; then
    nr_conf="/etc/needrestart/conf.d/dotfiles.conf"
    nr_want=$'# managed by dotfiles update.sh\n$nrconf{verbosity} = 0;'
    if [[ "$(cat "$nr_conf" 2>/dev/null)" != "$nr_want" ]]; then
      $SUDO mkdir -p /etc/needrestart/conf.d
      printf '%s\n' "$nr_want" | $SUDO tee "$nr_conf" > /dev/null
    fi
  fi

  run apt_update || die "package list update failed"
  success "package lists updated"
}

# Upgrade system packages and install the ones prepare_apt listed.
upgrade_apt() {
  local name packages=()

  run apt_get "$APT_UPGRADE" -y || die "system package upgrade failed"
  if grep -q "^0 upgraded" <<< "$OUTPUT"; then
    success "system packages up to date"
  else
    success "system packages upgraded"
  fi
  # "Setting up" only appears for a package installed by this run; a bare
  # name match also hits the autoremove list of old kernels
  if grep -q "^Setting up \(linux-image\|pve-kernel\|proxmox-kernel\)" <<< "$OUTPUT"; then
    need_reboot
  fi

  # installs any package added to the list since this machine was set up
  while IFS= read -r name; do
    packages+=("$name")
  done < "$RUN_DIR/packages"
  run apt_get install -y "${packages[@]}" || die "package install failed"
  if grep -q "0 newly installed" <<< "$OUTPUT"; then
    success "declared packages present"
  else
    changed "installed missing packages"
  fi

  if grep -qx "docker-ce" "$RUN_DIR/packages"; then
    ensure_docker_group
  fi
}

# newsboat comes from the snap store (see lib/common.sh). snapd refreshes
# snaps on its own schedule; refreshing here only pulls that forward so a
# dotup run leaves nothing pending. Snap is unavailable in some containers
# (notably LXC), so a failure must not abort the update.
update_newsboat_snap() {
  local before after

  if $PVE_HOST; then
    return 0
  fi

  if ! command -v snap &>/dev/null; then
    warn "snap unavailable, skipping newsboat"
    return 0
  fi

  # snapd may have been installed by the apt step just above, so its socket may
  # not be up yet. Without systemd (some containers, WSL) it never will be;
  # there `snap wait` waits forever and other snap commands for two minutes.
  if ! $SUDO test -e /run/snapd.socket; then
    $SUDO systemctl enable --now snapd.socket > /dev/null 2>&1 || true
    if ! $SUDO test -e /run/snapd.socket; then
      note "snapd is not running here, skipping newsboat"
      return 0
    fi
  fi

  if [[ -z "$(snap_version newsboat)" ]]; then
    # a new snapd seeds itself first; wait for that rather than racing it
    $SUDO timeout 300 snap wait system seed.loaded > /dev/null 2>&1 || true
    if run $SUDO snap install newsboat; then
      changed "newsboat installed"
    elif grep -q "does not fully support snapd" <<< "$OUTPUT"; then
      # A property of the container rather than a fault in this run: an
      # unprivileged LXC cannot attach loop devices for squashfs. Report it
      # as a skip so it does not read as a broken update on every run.
      note "snapd unsupported here, skipping newsboat"
    else
      warn "newsboat install failed"
    fi
    return 0
  fi

  before=$(snap_version newsboat)
  if ! run $SUDO snap refresh newsboat; then
    warn "newsboat refresh failed"
    return 0
  fi
  after=$(snap_version newsboat)
  if [[ "$before" != "$after" ]]; then
    changed "newsboat $before → $after"
  else
    success "newsboat $after"
  fi
}

# --- release tools: linux ---

# Swap an unpacked neovim release into /opt/nvim. The release is moved onto
# the same filesystem first and the old one kept until the new one is in place,
# so a failure at any point leaves a working neovim.
install_nvim_release() {
  local src="$1"

  # a build that cannot run here (too old a glibc, say) must not replace one
  # that does
  "$src/bin/nvim" --version > /dev/null || return 1

  $SUDO rm -rf /opt/nvim.new /opt/nvim.old || return 1
  if ! $SUDO mv "$src" /opt/nvim.new; then
    $SUDO rm -rf /opt/nvim.new
    return 1
  fi
  if $SUDO test -e /opt/nvim; then
    $SUDO mv /opt/nvim /opt/nvim.old || return 1
  fi
  if ! $SUDO mv /opt/nvim.new /opt/nvim; then
    if $SUDO test -e /opt/nvim.old; then
      $SUDO mv /opt/nvim.old /opt/nvim
    fi
    return 1
  fi
  $SUDO rm -rf /opt/nvim.old
  $SUDO ln -sf /opt/nvim/bin/nvim /usr/local/bin/nvim
}

# Install or update neovim from its GitHub release into /opt/nvim.
update_nvim() {
  local latest current dl

  if ! latest=$(latest_tag neovim/neovim); then
    warn "neovim: could not resolve the latest release"
    return 0
  fi
  current=$(nvim_version)
  if [[ "$current" == "$latest" ]]; then
    success "neovim v$current"
    return 0
  fi

  dl=$(mktemp -d)
  if ! { fetch -fsSLo "$dl/nvim.tar.gz" "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${NVIM_ARCH}.tar.gz" &&
    tar xzf "$dl/nvim.tar.gz" -C "$dl" &&
    install_nvim_release "$dl/nvim-linux-${NVIM_ARCH}"; }; then
    warn "neovim install failed"
  else
    changed "neovim v$current → v$latest"
  fi
  rm -rf "$dl"
}

# Install or update lazygit from its GitHub release.
update_lazygit() {
  local latest current dl

  if ! latest=$(latest_tag jesseduffield/lazygit); then
    warn "lazygit: could not resolve the latest release"
    return 0
  fi
  current=$(lazygit_version)
  if [[ "$current" == "$latest" ]]; then
    success "lazygit v$current"
    return 0
  fi

  dl=$(mktemp -d)
  if ! { fetch -fsSLo "$dl/lazygit.tar.gz" "https://github.com/jesseduffield/lazygit/releases/latest/download/lazygit_${latest}_Linux_${LG_ARCH}.tar.gz" &&
    tar xf "$dl/lazygit.tar.gz" -C "$dl" lazygit &&
    $SUDO install "$dl/lazygit" /usr/local/bin; }; then
    warn "lazygit install failed"
  else
    changed "lazygit v$current → v$latest"
  fi
  rm -rf "$dl"
}

# Install or update starship with its official installer.
update_starship() {
  local latest current

  if ! latest=$(latest_tag starship/starship); then
    warn "starship: could not resolve the latest release"
    return 0
  fi
  current=$(starship_version)
  if [[ "$current" == "$latest" ]]; then
    success "starship v$current"
    return 0
  fi

  if ! fetch -fsSL https://starship.rs/install.sh | $SUDO sh -s -- -y > /dev/null; then
    warn "starship install failed"
  else
    changed "starship v$current → v$latest"
  fi
}

# Only the workstation route draws glyphs locally; servers render them through
# the client terminal's font. Unpacked outside the fonts directory and moved in
# whole, so an interrupted download never looks installed.
install_linux_font() {
  local staged fonts="$HOME/.local/share/fonts"

  if ls "$fonts"/JetBrainsMonoNerd* &>/dev/null; then
    success "jetbrains mono nerd font"
    return 0
  fi

  mkdir -p "$fonts"
  staged=$(mktemp -d "$HOME/.local/share/.jetbrains-mono.XXXXXX")
  if ! fetch -fsSL "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz" | \
    tar xJf - -C "$staged" || ! mv "$staged" "$fonts/JetBrainsMonoNerdFont"; then
    rm -rf "$staged"
    warn "jetbrains mono nerd font install failed"
    return 0
  fi
  chmod 755 "$fonts/JetBrainsMonoNerdFont"
  if command -v fc-cache &>/dev/null; then
    fc-cache -f > /dev/null 2>&1 || true
  fi
  changed "jetbrains mono nerd font installed"
}

# --- release tools: all platforms ---

# Download an installer script and run it with a shell and arguments.
run_installer() {
  local shell="$1" url="$2"
  shift 2
  fetch --proto '=https' --tlsv1.2 -fsSL "$url" | "$shell" -s -- "$@"
}

# Install OpenCode 2.x, replacing a 1.x install, or upgrade it when a newer
# release exists. 2.x is its own channel: GitHub releases, the `opencode`
# formula, and `opencode upgrade` from 1.x all stay on 1.x.
update_opencode() {
  local before after latest

  before=$(opencode_version)

  if [[ "$PLATFORM" == "mac" ]]; then
    # update_brew has already upgraded an installed opencode-v2
    if brew list --formula opencode-v2 &>/dev/null; then
      success "opencode v$before"
      return 0
    fi
    # the 1.x formula installs the same binary, so brew refuses both at once
    if brew list --formula opencode &>/dev/null; then
      if ! run brew uninstall opencode; then
        warn "opencode 1.x removal failed"
        return 0
      fi
    fi
    if ! run brew install anomalyco/tap/opencode-v2; then
      warn "opencode install failed"
      return 0
    fi
  else
    # The v2 installer's own latest-version lookup is unreliable, so it is
    # always given an explicit version from the npm package it downloads.
    latest=$(fetch -fsSL https://registry.npmjs.org/-/package/@opencode/cli/dist-tags \
      | sed -n 's/.*"latest":"\([^"]*\)".*/\1/p' || true)
    if [[ -z "$latest" ]]; then
      warn "could not resolve the latest opencode version"
      return 0
    fi
    if [[ "$before" == "$latest" ]]; then
      success "opencode v$before"
      return 0
    fi
    if ! run run_installer bash https://opencode.ai/v2/install --no-modify-path --version "$latest"; then
      warn "opencode install failed"
      return 0
    fi
  fi

  after=$(opencode_version)
  if [[ "$before" == "none" ]]; then
    changed "opencode v$after installed"
  else
    changed "opencode v$before → v$after"
  fi
}

# Claude Code from Anthropic's native installer on every route that gets it,
# mac included: a per-user install into ~/.local/bin that needs no sudo and
# updates itself in the background between runs. `claude update` only pulls
# that forward, so a dotup run leaves nothing pending.
update_claude() {
  local before after


  if ! command -v claude &>/dev/null; then
    if ! run run_installer bash https://claude.ai/install.sh || ! command -v claude &>/dev/null; then
      warn "claude code install failed"
      return 0
    fi
    changed "claude v$(claude_version) installed"
    return 0
  fi

  before=$(claude_version)
  if ! run claude update; then
    warn "claude code update failed"
    return 0
  fi
  after=$(claude_version)
  if [[ "$before" != "$after" ]]; then
    changed "claude v$before → v$after"
  else
    success "claude v$after"
  fi
}

# Install or update the rust toolchain and rust-analyzer with rustup.rs, on mac
# too: Homebrew's rustup disables self-update, so it is not in BREW_PACKAGES.
# The proxmox route keeps an existing toolchain current but does not install
# one.
update_rust() {
  if ! command -v rustup &>/dev/null; then
    if [[ "$PLATFORM" == "proxmox" ]]; then
      return 0
    fi
    # --no-modify-path: zshrc already sources ~/.cargo/env
    if ! run run_installer sh https://sh.rustup.rs -y --no-modify-path; then
      warn "rustup install failed"
      return 0
    fi
    changed "rustup installed"
  else
    if ! run rustup update; then
      warn "rust toolchain update failed"
    elif grep -q "updated" <<< "$OUTPUT"; then
      changed "rust toolchains updated"
    else
      success "rust toolchains up to date"
    fi
  fi

  # LazyVim's Rust extra needs the rust-analyzer component; the cargo shim at
  # ~/.cargo/bin/rust-analyzer errors without it
  if ! grep -q "^rust-analyzer" <<< "$(rustup component list --installed 2>/dev/null)"; then
    if ! run rustup component add rust-analyzer; then
      warn "rust-analyzer install failed"
      return 0
    fi
    changed "rust-analyzer installed"
  fi
}

# --- configs ---

# Link the tracked configs into place with install.sh, passing on its notices
# of files it moved aside.
link_configs() {
  local line

  run "$DOTFILES/install.sh" || die "config install failed"
  while IFS= read -r line; do
    note "$line"
  done < <(grep '^moved existing' <<< "$OUTPUT" || true)
  success "configs symlinked"
}

# The extension is optional, so a failure is reported and the update carries
# on with the public configuration.
sync_private() {
  run_script "private dotfiles sync failed, continuing without it" "$DOTFILES/sync-private.sh"
}

# Place the newsboat config. Runs after the private sync, so a private urls file
# reflects this run's pull, and after the snap install, so the snap's config
# location exists.
install_newsboat_config() {
  run_script "newsboat config install failed" "$DOTFILES/newsboat/install-config.sh"
}

# Merge the tracked OpenCode terminal client settings into its cli.json.
install_opencode_config() {
  run_script "opencode config install failed" "$DOTFILES/opencode/install-config.sh"
}

# Place the Claude Code config. Runs after the private sync, so a private
# settings overlay reflects this run's pull.
install_claude_config() {
  run_script "claude config install failed" "$DOTFILES/claude/install-config.sh"
}

# Apply the tracked WeeChat settings wherever WeeChat is installed (every
# route but a Proxmox VE host). Runs after the private sync, so a private
# overlay reflects this run's pull.
install_weechat_config() {
  if ! command -v weechat-headless &>/dev/null; then
    return 0
  fi
  run_script "weechat config install failed" "$DOTFILES/weechat/install-config.sh"
}

# Fetch the external skills for OpenCode, and for Claude Code on the routes
# that get it.
update_skills() {
  local skills_dirs=("$HOME/.local/share/opencode/skills")

  if claude_wanted; then
    skills_dirs+=("$HOME/.claude/skills")
  fi
  run_script "skill update failed" "$DOTFILES/opencode/update-skills.sh" "${skills_dirs[@]}"
}

# --- plugins ---

# Clone any missing declared zsh plugin, then pull every plugin checkout.
update_zsh_plugins() {
  local url dir name before updated=false

  mkdir -p "$HOME/.zsh"

  for url in "${ZSH_PLUGINS[@]}"; do
    dir="$HOME/.zsh/$(basename "$url" .git)"
    if [[ ! -d "$dir" ]]; then
      if ! run git clone --quiet "$url" "$dir"; then
        warn "$(basename "$dir") install failed"
        continue
      fi
      updated=true
      changed "$(basename "$dir") installed"
    fi
  done

  # every checkout, including plugins added by hand
  for dir in "$HOME/.zsh"/*/; do
    dir="${dir%/}"
    [[ -d "$dir/.git" ]] || continue
    name=$(basename "$dir")
    before=$(git -C "$dir" rev-parse HEAD)
    if ! run git -C "$dir" pull; then
      warn "$name update failed"
    elif [[ "$(git -C "$dir" rev-parse HEAD)" != "$before" ]]; then
      updated=true
      changed "$name updated"
    fi
  done

  if ! $updated; then
    success "zsh plugins up to date"
  fi
}

# Sync LazyVim plugins. Runs after install.sh sets up the LazyVim config and
# after neovim is upgraded, so plugins sync against the binary they run on.
sync_lazyvim() {
  if ! run nvim --headless "+luafile $DOTFILES/nvim/sync-plugins.lua" +qa; then
    warn "lazyvim plugin sync failed"
    return 0
  fi
  success "lazyvim plugins synced"
}

# Bring the treesitter parsers in line with the queries of the nvim-treesitter
# just synced; a mismatch breaks highlighting. Checked on every run, so an
# interrupted or failed build is repaired by the next one.
update_treesitter_parsers() {
  if ! run nvim --headless "+luafile $DOTFILES/nvim/update-parsers.lua" +qa; then
    warn "treesitter parser update failed"
    return 0
  fi
  success "treesitter parsers up to date"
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
    DOTUP_REVISION="$revision" exec "$DOTFILES/update.sh"
  fi
else
  # started over: carry on with the log, and list what the pull did
  ui_init resume
  count=$(git -C "$DOTFILES" diff --name-only "$DOTUP_REVISION" HEAD | wc -l | tr -d ' ')
  unset DOTUP_REVISION
  CHANGES+=("dotfiles updated ($count files changed)")
fi

# shared package lists and helpers
source "$DOTFILES/lib/common.sh"

# Queue every step with its time limit in seconds. The limits only catch a
# stuck step, so they are far above what a slow connection needs. upgrade_apt
# has none: stopping dpkg partway leaves packages half installed.

# system packages, then the tools released outside them
if [[ "$PLATFORM" == "mac" ]]; then
  init_brew
  plan "homebrew definitions" 600 update_brew
  plan "homebrew packages" 3600 upgrade_formulae
  plan "homebrew casks" 3600 upgrade_casks
else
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
plan "private extension" 300 sync_private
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
