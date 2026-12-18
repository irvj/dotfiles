#!/bin/bash
set -eo pipefail

# Installs or updates vimode, the vi-style modes and key bindings for WeeChat's
# input line, from the official WeeChat scripts repository. It is placed where
# WeeChat's script manager puts scripts, so /script lists it as installed and
# can reload or remove it. A WeeChat already running picks up an update on
# `/script reload vimode` or its next start.

# give up on a stalled transfer rather than hang dotup (see fetch in
# lib/common.sh)
CURL_OPTS=(--connect-timeout 15 --speed-limit 1024 --speed-time 30)
SCRIPT_URL="https://raw.githubusercontent.com/weechat/scripts/main/python/vimode.py"

# WeeChat's own choice of data directory: WEECHAT_HOME (one directory, or
# config:data:cache:runtime), else an existing ~/.weechat, else XDG.
if [[ -n "${WEECHAT_HOME:-}" ]]; then
  IFS=: read -r first data _ <<< "$WEECHAT_HOME"
  DATA_DIR="${data:-$first}"
  DATA_DIR="${DATA_DIR/#\~/$HOME}"
elif [[ -d "$HOME/.weechat" ]]; then
  DATA_DIR="$HOME/.weechat"
else
  DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/weechat"
fi
PYTHON_DIR="$DATA_DIR/python"
DEST="$PYTHON_DIR/vimode.py"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

curl "${CURL_OPTS[@]}" -fsSL "$SCRIPT_URL" -o "$TMP_DIR/vimode.py"
# a real copy registers itself under this name; anything else (an error page,
# a truncated file) is refused rather than loaded into WeeChat
if ! grep -q '^SCRIPT_NAME = "vimode"' "$TMP_DIR/vimode.py"; then
  echo "downloaded vimode.py is not the vimode script" >&2
  exit 1
fi

if [[ -f "$DEST" && ! -L "$DEST" ]] && cmp -s "$TMP_DIR/vimode.py" "$DEST"; then
  echo "weechat vimode up to date"
  exit 0
fi

fresh=true
[[ -e "$DEST" ]] && fresh=false

mkdir -p "$PYTHON_DIR/autoload"
staged=$(mktemp "$PYTHON_DIR/.vimode.py.XXXXXX")
cp "$TMP_DIR/vimode.py" "$staged"
chmod 644 "$staged"
mv "$staged" "$DEST"

# Autoload is turned on only with the first install, the link the script
# manager itself makes, so turning it off with `/script autoload vimode`
# stays off.
if $fresh && [[ ! -e "$PYTHON_DIR/autoload/vimode.py" ]]; then
  ln -s ../vimode.py "$PYTHON_DIR/autoload/vimode.py"
  echo "weechat vimode installed"
else
  echo "weechat vimode updated"
fi
