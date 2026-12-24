#!/bin/bash
# Merging tracked settings into a JSON file its application also writes to.
# Sourced by the config scripts.

# Merge JSON files into a destination, later ones winning over it and over each
# other, so keys the application set survive, and a key removed from the repo
# stays where it already is. jq's `*` merges objects key by key at every depth;
# any other value, arrays included, is replaced whole. Sets MERGED to true when
# the destination changed. Returns non-zero, leaving it alone, when it is not
# valid JSON.
merge_json() {
  local dest="$1" merged staged
  shift

  MERGED=false
  if [[ -e "$dest" ]]; then
    if ! jq empty "$dest" 2>/dev/null; then
      echo "$dest is not valid JSON; left unchanged" >&2
      return 1
    fi
    set -- "$dest" "$@"
  fi
  merged=$(jq -s 'reduce .[] as $s ({}; . * $s)' "$@") || return 1

  # compared as data rather than text, so formatting alone never rewrites the
  # file; nothing is created while there is nothing to put in it
  if [[ -e "$dest" ]]; then
    if [[ "$(jq -S . "$dest")" == "$(jq -S . <<< "$merged")" ]]; then
      return 0
    fi
  elif [[ "$merged" == "{}" ]]; then
    return 0
  fi

  # the staged name does not end in .json and the rename is atomic, so an
  # application watching the file never reads a partial write
  staged=$(mktemp "$dest.XXXXXX")
  printf '%s\n' "$merged" > "$staged"
  chmod 644 "$staged"
  mv "$staged" "$dest"
  MERGED=true
}
