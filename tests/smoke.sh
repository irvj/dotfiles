#!/bin/bash
set -eo pipefail

# Runs the real dotup twice on a disposable CI machine, from this checkout:
# usage: smoke.sh PLATFORM. Fails when a run aborts or finishes with warnings.
# It installs packages and replaces configuration, so it refuses to run outside
# CI.

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI" >&2; exit 1; }

PLATFORM="$1"
REPO=$(cd "$(dirname "$0")/.." && pwd -P)

cp -R "$REPO" "$HOME/.dotfiles"
echo "$PLATFORM" > "$HOME/.dotfiles/.platform"

for run in first second; do
  echo "=== $run run"
  # --skip-pull: the checkout under test is what must run
  "$HOME/.dotfiles/update.sh" --skip-pull 2>&1 < /dev/null
done

# what the machine is for: a shell and an editor that start
zsh -ic exit
nvim --headless +qa
