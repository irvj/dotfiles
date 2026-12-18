#!/bin/bash
# Shared package lists and helpers, sourced by update.sh (dotup), which
# setup.sh also runs to finish provisioning. Single source of truth: add a
# package here and both a fresh setup and a `dotup` on existing machines pick
# it up.

# apt packages for the Linux routes (vps, proxmox, workstation).
# NOTE: glow, newsboat, and weechat are intentionally absent. glow comes from
# the Charm apt repo; newsboat comes from the snap store, because the apt build
# trails upstream by several releases and is missing entirely from some (24.04
# has no newsboat at all). weechat has its own list below. All three are
# handled separately in update.sh.
APT_PACKAGES=(
  git
  curl
  wget
  tmux
  zsh
  htop
  unzip
  ripgrep
  fd-find
  build-essential
  fontconfig
  fzf
  jq
  python3-venv
  python3-pip
  xsel
)

# apt packages newsboat's snap needs, installed everywhere APT_PACKAGES is
# except on a Proxmox VE host, which skips newsboat. squashfuse sits alongside
# snapd because an unprivileged LXC cannot attach loop devices, so snapd's
# self-check refuses to run until it can mount squashfs through FUSE instead.
# That also needs nesting and fuse granted to the container on the Proxmox host.
SNAP_APT_PACKAGES=(
  snapd
  squashfuse
)

# WeeChat, installed everywhere APT_PACKAGES is except on a Proxmox VE host.
# The packages come from weechat.org's own apt repo, which follows upstream
# releases; the distribution's build trails by several (24.04 ships 4.1). On a
# release weechat.org does not build for, the same package names install the
# distribution's build instead. The first four are the set weechat.org's own
# instructions install; weechat-python also runs the vimode script.
# weechat-headless lets update.sh apply the tracked settings without opening
# the UI.
WEECHAT_APT_PACKAGES=(
  weechat-curses
  weechat-plugins
  weechat-python
  weechat-perl
  weechat-headless
)

# Docker Engine, from Docker's own apt repo, on the vps and workstation routes
# only — never proxmox or mac.
DOCKER_APT_PACKAGES=(
  docker-ce
  docker-ce-cli
  containerd.io
  docker-buildx-plugin
  docker-compose-plugin
)

# Homebrew formulae for the mac route.
BREW_PACKAGES=(
  git
  curl
  wget
  tmux
  zsh
  htop
  ripgrep
  fd
  fzf
  jq
  neovim
  lazygit
  starship
  glow
  newsboat
  weechat
)

# zsh plugins, cloned into ~/.zsh/<repo name> and sourced by zshrc.
ZSH_PLUGINS=(
  https://github.com/zsh-users/zsh-autosuggestions
  https://github.com/zsh-users/zsh-syntax-highlighting
)

# curl that gives up on a stalled transfer instead of hanging: no connection
# within 15s, or under 1 KB/s for 30s. A fixed --max-time would cut off a large
# download on a slow link. setup.sh and opencode/update-skills.sh pass the same
# flags directly, since they do not source this file.
fetch() {
  curl --connect-timeout 15 --speed-limit 1024 --speed-time 30 "$@"
}

# Resolve a GitHub repo's latest release tag from the /releases/latest redirect,
# which has no rate limit, unlike api.github.com's 60 requests/hour per IP that
# a whole fleet behind one address shares. Prints the version with no leading
# "v". Returns non-zero when the tag does not resolve; callers must not build a
# download URL from an empty version, which 404s and hands tar an HTML page.
latest_tag() {
  local repo="$1" tag
  tag=$(fetch -sI "https://github.com/$repo/releases/latest" \
    | sed -n 's#^[Ll]ocation:.*/tag/v\{0,1\}\([^[:space:]]*\).*#\1#p')
  if [[ -z "$tag" ]]; then
    echo "Error: could not resolve latest release tag for $repo" >&2
    return 1
  fi
  printf '%s\n' "$tag"
}

# Map `uname -m` onto the release-asset arch strings used by the neovim and
# lazygit GitHub downloads. Sets NVIM_ARCH and LG_ARCH; returns non-zero on an
# unsupported architecture so callers can abort.
detect_arch() {
  local machine
  machine=$(uname -m)
  case "$machine" in
    x86_64|amd64)  NVIM_ARCH="x86_64"; LG_ARCH="x86_64" ;;
    aarch64|arm64) NVIM_ARCH="arm64";  LG_ARCH="arm64"  ;;
    *) echo "Error: unsupported architecture '$machine'" >&2; return 1 ;;
  esac
}
