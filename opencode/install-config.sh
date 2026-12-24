#!/bin/bash
set -eo pipefail

DOTFILES="${DOTFILES:-$HOME/.dotfiles}"
CLI_CONFIG="$HOME/.config/opencode/cli.json"
source "$DOTFILES/lib/json.sh"

# Merges the tracked terminal client settings into OpenCode's cli.json, a real
# file OpenCode also writes its own preferences to. Where ~/.config/opencode
# links to the repo, cli.json lands in the checkout, which ignores it.

mkdir -p "$(dirname "$CLI_CONFIG")"
merge_json "$CLI_CONFIG" "$DOTFILES/opencode/cli-settings.json"

if $MERGED; then
  echo "opencode config updated (cli.json)"
else
  echo "opencode config up to date"
fi
