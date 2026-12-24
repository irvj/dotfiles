#!/bin/bash
set -e

# Installs the external frontend-design skill into each skills directory given
# as an argument, or into OpenCode's when there are none. Only the
# frontend-design folder in each is managed; other skills are left alone.

source "${DOTFILES:-$HOME/.dotfiles}/lib/common.sh"

if [[ $# -eq 0 ]]; then
  set -- "$HOME/.local/share/opencode/skills"
fi

RAW_BASE="https://raw.githubusercontent.com/anthropics/skills/main/skills/frontend-design"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/frontend-design"
fetch -fsSL "$RAW_BASE/SKILL.md" -o "$TMP_DIR/frontend-design/SKILL.md"
fetch -fsSL "$RAW_BASE/LICENSE.txt" -o "$TMP_DIR/frontend-design/LICENSE.txt"

changed=false
for skills_dir in "$@"; do
  skill_dir="$skills_dir/frontend-design"
  if cmp -s "$TMP_DIR/frontend-design/SKILL.md" "$skill_dir/SKILL.md" && \
    cmp -s "$TMP_DIR/frontend-design/LICENSE.txt" "$skill_dir/LICENSE.txt"; then
    continue
  fi
  mkdir -p "$skills_dir"
  rm -rf "$skill_dir"
  cp -R "$TMP_DIR/frontend-design" "$skill_dir"
  changed=true
done

if $changed; then
  echo "frontend-design skill updated"
else
  echo "frontend-design skill up to date"
fi
