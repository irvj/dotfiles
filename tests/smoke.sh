#!/bin/bash
set -eo pipefail

# Runs the real dotup twice on a disposable CI machine, from this checkout:
# usage: smoke.sh PLATFORM [ALLOWED]. Fails when a run aborts, or finishes with
# a warning that does not match the regular expression ALLOWED. It installs
# packages and replaces configuration, so it refuses to run outside CI.

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI" >&2; exit 1; }

PLATFORM="$1"
ALLOWED="${2:-}"
REPO=$(cd "$(dirname "$0")/.." && pwd -P)

cp -R "$REPO" "$HOME/.dotfiles"
echo "$PLATFORM" > "$HOME/.dotfiles/.platform"

for run in first second; do
  echo "=== $run run"
  status=0
  # --skip-pull: the checkout under test is what must run
  "$HOME/.dotfiles/update.sh" --skip-pull 2>&1 < /dev/null | tee "$HOME/dotup.log" || status=$?
  if [[ "$status" -eq 0 ]]; then
    continue
  fi
  [[ "$status" -eq 2 ]] || exit "$status"
  unexpected=$(sed '1,/update finished with/d' "$HOME/dotup.log" | grep -vE "${ALLOWED:-^$}" || true)
  if [[ -n "$unexpected" ]]; then
    printf 'unexpected warnings:\n%s\n' "$unexpected"
    exit 2
  fi
done

# what the machine is for: a shell and an editor that start
zsh -ic exit
nvim --headless +qa
