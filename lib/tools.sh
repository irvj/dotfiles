#!/bin/bash
# Tools installed from their own releases rather than a package manager.
# Sourced by update.sh.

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

# --- release tools: linux ---

# Install a tool, or update it when its GitHub repo has a newer release.
# install_<tool> does the work, given the version and a scratch directory, and
# is called in a condition, so it must return non-zero itself when it fails.
update_release_tool() {
  local tool="$1" repo="$2" current="$3" latest scratch

  if ! latest=$(latest_tag "$repo"); then
    warn "$tool: could not resolve the latest release"
    return 0
  fi
  if [[ "$current" == "$latest" ]]; then
    success "$tool v$current"
    return 0
  fi

  scratch=$(mktemp -d)
  if "install_$tool" "$latest" "$scratch"; then
    changed "$tool v$current → v$latest"
  else
    warn "$tool install failed"
  fi
  rm -rf "$scratch"
}

update_nvim()     { update_release_tool neovim neovim/neovim "$(nvim_version)"; }
update_lazygit()  { update_release_tool lazygit jesseduffield/lazygit "$(lazygit_version)"; }
update_starship() { update_release_tool starship starship/starship "$(starship_version)"; }

# Install neovim into /opt/nvim.
install_neovim() {
  local version="$1" scratch="$2" release="nvim-linux-$NVIM_ARCH"

  fetch -fsSLo "$scratch/nvim.tar.gz" "https://github.com/neovim/neovim/releases/download/v$version/$release.tar.gz" &&
    tar xzf "$scratch/nvim.tar.gz" -C "$scratch" &&
    swap_nvim "$scratch/$release"
}

# Swap an unpacked neovim release into /opt/nvim. The release is moved onto
# the same filesystem first and the old one kept until the new one is in place,
# so a failure at any point leaves a working neovim.
swap_nvim() {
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

# Install lazygit into /usr/local/bin.
install_lazygit() {
  local version="$1" scratch="$2"

  fetch -fsSLo "$scratch/lazygit.tar.gz" "https://github.com/jesseduffield/lazygit/releases/download/v$version/lazygit_${version}_Linux_$LG_ARCH.tar.gz" &&
    tar xf "$scratch/lazygit.tar.gz" -C "$scratch" lazygit &&
    $SUDO install "$scratch/lazygit" /usr/local/bin
}

# Install starship with its official installer.
install_starship() {
  fetch -fsSL https://starship.rs/install.sh | $SUDO sh -s -- -y > /dev/null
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
