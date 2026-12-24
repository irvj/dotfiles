#!/bin/bash
set -e

DOTFILES="${DOTFILES:-$HOME/.dotfiles}"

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

# Only these files are touched, never the destination as a whole, because
# newsboat keeps cache.db and history there too. A real file where a link
# belongs is the user's own, so it is moved aside first.
for f in config urls; do
  if [[ "$MODE" == "copy" ]]; then
    cp -f "$DOTFILES/newsboat/$f" "$DEST/"
    continue
  fi
  if [[ -e "$DEST/$f" && ! -L "$DEST/$f" ]]; then
    mv "$DEST/$f" "$DEST/$f.backup.$(date +%Y%m%d%H%M%S)"
  fi
  ln -sf "$DOTFILES/newsboat/$f" "$DEST/$f"
done

if [[ "$MODE" == "copy" ]]; then
  echo "newsboat config copied"
else
  echo "newsboat config linked"
fi
