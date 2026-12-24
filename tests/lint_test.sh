#!/bin/bash

# Every tracked or new shell script, by name or shebang.
shell_scripts() {
  git -C "$REPO" ls-files -co --exclude-standard | while IFS= read -r f; do
    if [[ -f "$REPO/$f" ]] && { [[ "$f" == *.sh ]] || head -1 "$REPO/$f" | grep -aq '^#!/bin/bash'; }; then
      printf '%s\n' "$REPO/$f"
    fi
  done
}

test_scripts_parse() {
  local f
  shell_scripts | while IFS= read -r f; do bash -n "$f"; done
}

test_shellcheck() {
  command -v shellcheck > /dev/null || skip "shellcheck not installed"
  # SC2034, SC2154: variables shared between a script and the files it sources
  # SC1090, SC1091: files sourced from paths known only at run time
  shell_scripts | tr '\n' '\0' | xargs -0 shellcheck -S warning -e SC2034,SC2154,SC1090,SC1091
}
