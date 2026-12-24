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

# Print the installed formulae, or with --cask the casks, as "name version".
brew_versions() { brew list "${1:---formula}" --versions 2>/dev/null || true; }

# Install any missing declared formulae and upgrade every formula.
upgrade_formulae() {
  local before failure=""

  before=$(brew_versions)
  # installs any formula added to the list since this machine was set up
  if ! run brew install "${BREW_PACKAGES[@]}"; then
    failure="formula install failed"
  elif ! run brew upgrade --formula; then
    failure="homebrew upgrade failed"
  fi
  if [[ -n "$failure" ]]; then
    report fatal "$failure"
  fi
  report_packages "homebrew packages" "$failure" "$before" "$(brew_versions)" "${BREW_PACKAGES[@]}"
  [[ -z "$failure" ]] || exit 1
}

# Install the JetBrains Mono Nerd Font cask if it is missing, and upgrade every
# cask. Apart from the formulae, since a cask that fails, because it needs a
# password, say, should not stop the run.
upgrade_casks() {
  local before failure=""

  if ! brew list --cask font-jetbrains-mono-nerd-font &>/dev/null; then
    if run brew install --cask font-jetbrains-mono-nerd-font; then
      changed "jetbrains mono nerd font installed"
    else
      warn "jetbrains mono nerd font install failed"
    fi
  fi
  before=$(brew_versions --cask)
  if ! run brew upgrade --cask; then
    failure="cask upgrade failed"
    warn "$failure"
  fi
  report_packages "homebrew casks" "$failure" "$before" "$(brew_versions --cask)"
}
