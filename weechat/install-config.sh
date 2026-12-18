#!/bin/bash
set -eo pipefail

DOTFILES="${DOTFILES:-$HOME/.dotfiles}"
PRIVATE_DIR="${DOTFILES_PRIVATE_DIR:-$HOME/.local/share/opencode/private}"

# Applies the tracked WeeChat settings. WeeChat owns its .conf files: it
# rewrites them whole on /save and on exit, which would replace a link or
# discard lines it did not write. So rather than placing files, this runs the
# tracked commands in a headless WeeChat, which checks each value and saves the
# files itself. Tracked settings win on every dotup; anything else set in
# WeeChat (servers, /secure data, other options) survives.
#
# The headless WeeChat reads and writes the real config directory but keeps
# its data, cache, and runtime directories in a scratch one: WeeChat locks
# weechat.log in its data directory, so sharing it would fail whenever WeeChat
# is open in another terminal, and its own log lines stay out of the real logs.
# -a keeps servers from connecting, and -P loads only the plugins whose options
# settings.txt sets, so no scripts, relay, or fifo start. Plugins not loaded
# keep their config files untouched. stdin is closed, so nothing can wait on a
# prompt.

command -v weechat-headless > /dev/null 2>&1 || {
  echo "weechat-headless not found" >&2
  exit 1
}

# WeeChat's own choice of config directory: WEECHAT_HOME (one directory, or
# config:data:cache:runtime), else an existing ~/.weechat, else XDG.
if [[ -n "${WEECHAT_HOME:-}" ]]; then
  IFS=: read -r CONFIG_DIR _ <<< "$WEECHAT_HOME"
  CONFIG_DIR="${CONFIG_DIR/#\~/$HOME}"
elif [[ -d "$HOME/.weechat" ]]; then
  CONFIG_DIR="$HOME/.weechat"
else
  CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/weechat"
fi

# Under a locale that is not UTF-8 (cron, Ansible, a bare root shell), WeeChat
# saves every non-ASCII character in its config, such as the │ separators, as
# "?", replacing what was there. Run it under a UTF-8 locale, and refuse when
# the machine has none rather than damage the config.
if [[ "$(locale charmap 2>/dev/null)" != "UTF-8" ]]; then
  utf8=$(grep -m1 -ixE '(C|en_US)\.utf-?8' <<< "$(locale -a 2>/dev/null)" || true)
  if [[ -z "$utf8" ]]; then
    echo "no UTF-8 locale available; weechat settings not applied" >&2
    exit 1
  fi
  export LC_ALL="$utf8"
fi

# Tracked settings first, then anything the optional private layer provides,
# so a private line can override a tracked one.
files=("$DOTFILES/weechat/settings.txt")
if [[ -f "$PRIVATE_DIR/weechat/settings.txt" ]]; then
  files+=("$PRIVATE_DIR/weechat/settings.txt")
fi

# WeeChat evaluates each -r argument, expanding ${...}, then splits it into
# commands at ";". Both are escaped so every line reaches WeeChat as written:
# buflist formats keep their ${...} for buflist to evaluate, and values such as
# irc.color.nick_prefixes keep their semicolons.
args=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line#"${line%%[![:space:]]*}"}"
  [[ -z "$line" || "$line" == \#* ]] && continue
  line="${line//\$\{/\\\$\{}"
  line="${line//;/\\;}"
  args+=(-r "$line")
done < <(cat "${files[@]}")

SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
mkdir -p "$CONFIG_DIR"

# /save before /quit, since weechat.look.save_config_on_exit may be off. irc
# is not first in the -P list: the irc plugin takes any argument starting with
# "irc" for a server URL.
if ! output=$(weechat-headless -d "$CONFIG_DIR:$SCRATCH/data:$SCRATCH/cache:$SCRATCH/runtime" \
  -a -P buflist,fset,irc,logger,script "${args[@]}" -r "/save" -r "/quit" \
  < /dev/null 2>&1); then
  echo "$output" >&2
  exit 1
fi

# A WeeChat left open keeps the settings it started with, and writes them back
# when it quits; /reload in it reads the new ones from disk.
if pgrep -u "$(id -u)" -x 'weechat(-curses)?' > /dev/null 2>&1; then
  echo "weechat config applied (run /reload in the open WeeChat)"
else
  echo "weechat config applied"
fi
