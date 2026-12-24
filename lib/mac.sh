#!/bin/bash
# System packages on the mac route: Homebrew formulae and casks.
# Sourced by update.sh.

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
