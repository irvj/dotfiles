#!/bin/bash

test_install_survives_foreign_broken_link() {
  setup_home mac
  mkdir -p "$HOME/.config/nvim/lua/plugins" "$HOME/.config/nvim/colors"
  ln -s /nonexistent/zz.lua "$HOME/.config/nvim/lua/plugins/zz.lua"
  ln -s /nonexistent/zz.lua "$HOME/.config/nvim/colors/zz.lua"
  "$HOME/.dotfiles/install.sh"
  assert_link "$HOME/.config/nvim/lua/plugins/zz.lua" /nonexistent/zz.lua
  assert_link "$HOME/.config/nvim/lua/plugins/snacks.lua" "$HOME/.dotfiles/nvim/lua/plugins/snacks.lua"
}

test_install_prunes_own_broken_links() {
  setup_home mac
  mkdir -p "$HOME/.config/nvim/colors"
  ln -s "$HOME/.dotfiles/nvim/colors/gone.lua" "$HOME/.config/nvim/colors/gone.lua"
  "$HOME/.dotfiles/install.sh"
  [[ ! -L "$HOME/.config/nvim/colors/gone.lua" ]] || fail "stale link kept"
}

test_install_backs_up_real_files() {
  local f backup
  setup_home mac
  echo mine > "$HOME/.zshrc"
  echo mine > "$HOME/.gitconfig"
  "$HOME/.dotfiles/install.sh"
  for f in zshrc gitconfig; do
    assert_link "$HOME/.$f" "$HOME/.dotfiles/$f"
    backup=$(echo "$HOME/.$f".backup.*)
    [[ "$(cat "$backup")" == mine ]] || fail "$f was not backed up"
  done
  # a second run has nothing left to move
  "$HOME/.dotfiles/install.sh"
  [[ "$(find "$HOME" -maxdepth 1 -name '*.backup.*' | wc -l)" -eq 2 ]] || fail "backed up again"
}
