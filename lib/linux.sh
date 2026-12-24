#!/bin/bash
# System packages on the Linux routes: apt, the third-party apt repos, and
# newsboat's snap. Sourced by update.sh.

# --- apt ---

# Ask for the sudo password once, before the display starts, if one is needed.
# run_step keeps the credentials fresh from then on.
unlock_sudo() {
  if ! sudo -n true 2>/dev/null; then
    if [[ ! -t 0 ]]; then
      return 0
    fi
    # the pull has already drawn the window; the prompt takes its place
    clear_window
    show_cursor
    echo "sudo is needed for the system packages."
    sudo -v || abort "sudo is needed to update this machine"
    hide_cursor
  fi
  # also when no password was asked for: one given shortly before this run
  # would otherwise expire during it
  if sudo -n -v 2>/dev/null; then
    KEEP_SUDO=true
    SUDO_REFRESHED=$SECONDS
  fi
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

# Print the installed packages as "name version".
apt_versions() {
  dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n' 2>/dev/null |
    awk '$1 == "installed" { print $2, $3 }' || true
}

# Upgrade system packages and install the ones prepare_apt listed.
upgrade_apt() {
  local name before failure="" packages=()

  # includes any package added to the list since this machine was set up
  while IFS= read -r name; do
    packages+=("$name")
  done < "$RUN_DIR/packages"

  before=$(apt_versions)
  if ! run apt_get "$APT_UPGRADE" -y; then
    failure="system package upgrade failed"
  else
    # "Setting up" only appears for a package installed by this run; a bare
    # name match also hits the autoremove list of old kernels
    if grep -q "^Setting up \(linux-image\|pve-kernel\|proxmox-kernel\)" <<< "$OUTPUT"; then
      need_reboot
    fi
    if ! run apt_get install -y "${packages[@]}"; then
      failure="package install failed"
    fi
  fi
  if [[ -n "$failure" ]]; then
    report fatal "$failure"
  fi
  report_packages "system packages" "$failure" "$before" "$(apt_versions)" "${packages[@]}"
  [[ -z "$failure" ]] || exit 1

  if grep -qx "docker-ce" "$RUN_DIR/packages"; then
    ensure_docker_group
  fi
}

# --- snap ---

# Second column of `snap list` is the version; empty when the snap is absent.
snap_version() { snap list "$1" 2>/dev/null | awk 'NR==2 {print $2}' || true; }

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
