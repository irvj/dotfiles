#!/bin/bash
# Steps that install and update zsh and Neovim plugins. Sourced by update.sh.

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
