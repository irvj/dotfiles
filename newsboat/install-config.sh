#!/bin/bash
set -e

DOTFILES="${DOTFILES:-$HOME/.dotfiles}"
PRIVATE_DIR="${DOTFILES_PRIVATE_DIR:-$HOME/.local/share/opencode/private}"

# Where newsboat reads its configuration. The snap runs confined: its $HOME is
# ~/snap/newsboat/<revision>, and it cannot read hidden paths in the real home,
# so a link into a dotfiles checkout is refused and the files are copied
# instead. snapd carries the copy forward on refresh. `current` exists once the
# snap has run; before that, the revision comes from the link snapd keeps in
# /snap. `snap list` would retry for two minutes where snapd is not running.
DEST=""
MODE="link"
if [[ -d "$HOME/snap/newsboat/current" ]]; then
  DEST="$HOME/snap/newsboat/current/.newsboat"
  MODE="copy"
elif [[ -L /snap/newsboat/current ]]; then
  DEST="$HOME/snap/newsboat/$(readlink /snap/newsboat/current)/.newsboat"
  MODE="copy"
fi
[[ -n "$DEST" ]] || DEST="$HOME/.newsboat"

mkdir -p "$DEST"

# Tracked theme and settings first, then anything the optional private layer
# provides over the top, so a private file can override a tracked default.
# Only the files these directories provide are touched — never the destination
# as a whole, because newsboat keeps cache.db and history there too.
place() {
  local src="$1"
  [[ -d "$src" ]] || return 0

  local f
  for f in "$src"/*; do
    [[ -f "$f" ]] || continue
    case "$f" in *.sh) continue ;; esac

    if [[ "$MODE" == "copy" ]]; then
      cp -f "$f" "$DEST/"
    else
      ln -sf "$f" "$DEST/"
    fi
  done
}

place "$DOTFILES/newsboat"
place "$PRIVATE_DIR/newsboat"

if [[ "$MODE" == "copy" ]]; then
  echo "newsboat config copied"
else
  echo "newsboat config linked"
fi
