#!/bin/bash
# The step runner and display for update.sh. Steps are queued with `plan` and
# run in order by `run_plan`, each in its own background process group with no
# input and its output sent to the log. Here in the foreground, a loop draws
# the progress and stops a step that runs past its limit or asks for input.
#
# On a terminal the display is a window that redraws in place: the last three
# results, the running step, and a bar counting steps. Anywhere else it is one
# plain line per result. Both end with a summary.
#
# A step runs in a subshell, so variables it sets are lost. It reports through
# success, changed, note, warn, die, and need_reboot.

LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
LOG="$LOG_DIR/dotup.log"

GREEN=$'\033[0;32m'
YELLOW=$'\033[0;33m'
RED=$'\033[0;31m'
DIM=$'\033[2m'
NC=$'\033[0m'

STEP_LABELS=()
STEP_LIMITS=()
STEP_COMMANDS=()

CHANGES=()
NOTES=()
PROBLEMS=()
PROBLEM_DETAILS=()
HISTORY=()
REBOOT_NEEDED=false
ABORTED=false

# index of the step that is running or next to run
CURRENT=0
STEP_PID=""
STEP_GRACE=10
LIVE=false
DRAWN=0

# --- reporting, from inside a step ---

# Append a result: its kind, the log position it was reported at, and its text.
report() { printf '%s\t%s\t%s\n' "$1" "$(log_size)" "$2" >> "$RESULTS"; }

# Done, or already up to date.
success() { report ok "$1"; }
# Something was updated or installed; repeated in the summary.
changed() { report changed "$1"; }
# Worth knowing, but neither a change nor a problem; repeated in the summary.
note() { report note "$1"; }
# An optional part failed. The run carries on and exits 2.
warn() { report warn "$1"; }
# An essential step failed. Ends the step and the run.
die() { report fatal "$1"; exit 1; }
# Recommend a reboot in the summary.
need_reboot() { report reboot ""; }

# How many packages the summary lists for each package manager.
PACKAGES_SHOWN=10

# Compare two lists of "name version" lines and print each package that was
# upgraded, and each declared one that was installed, with the declared ones
# first. The remaining arguments are the declared names.
list_package_changes() {
  local before="$1" after="$2"
  shift 2

  awk -v declared=" $* " '
    NR == FNR { old[$1] = $NF; next }
    NF < 2 || seen[$1]++ { next }
    {
      wanted = index(declared, " " $1 " ")
      if ($1 in old) {
        if (old[$1] == $NF) next
        line = $1 " " old[$1] " → " $NF
      } else if (wanted) {
        line = $1 " " $NF " installed"
      } else {
        next
      }
      if (wanted) print line
      else rest = rest line "\n"
    }
    END { printf "%s", rest }
  ' <(printf '%s\n' "$before") <(printf '%s\n' "$after")
}

# Report what a package manager changed: a count as the result, the first few
# packages in the summary, and all of them in the log. With a failure message,
# which the caller has already reported, says nothing when nothing changed.
# usage: report_packages LABEL FAILURE BEFORE AFTER [DECLARED...]
report_packages() {
  local label="$1" failure="$2" list count line
  shift 2

  list=$(list_package_changes "$@")
  if [[ -z "$list" ]]; then
    if [[ -z "$failure" ]]; then
      success "$label up to date"
    fi
    return 0
  fi
  count=$(grep -c . <<< "$list")
  printf '%s\n' "$label updated:" "$list" >> "$LOG"
  changed "$label: $count updated"
  while IFS= read -r line; do
    report detail "$line"
  done < <(head -n "$PACKAGES_SHOWN" <<< "$list")
  if ((count > PACKAGES_SHOWN)); then
    report detail "and $((count - PACKAGES_SHOWN)) more, listed in $LOG"
  fi
}

# Count a step that ran before this process started, and list the change it
# made without printing it again. usage: carry_over LABEL CHANGE
carry_over() {
  plan "$1" 0 :
  CURRENT=$((CURRENT + 1))
  CHANGES+=("$2")
  HISTORY+=("changed"$'\t'"$2")
}

# Run a command, logging it and its output. The output is also left in OUTPUT.
run() {
  local status=0 start

  printf '$ %s\n' "$*" >> "$LOG"
  start=$(log_size)
  "$@" >> "$LOG" 2>&1 || status=$?
  OUTPUT=$(tail -c "+$((start + 1))" "$LOG")
  return "$status"
}

# Run one of the config scripts, which print one line saying what they did, and
# report that line. The first argument is the message for a failure.
run_script() {
  local failure="$1" line
  shift

  if ! run "$@"; then
    warn "$failure"
    return 0
  fi
  line="${OUTPUT##*$'\n'}"
  case "$line" in
    *updated*) changed "$line" ;;
    *) success "$line" ;;
  esac
}

log_size() { wc -c < "$LOG" | tr -d ' '; }

# --- setup ---

# Start the log, keeping the previous run's beside it, and choose the display.
# With an argument, continue the current log instead.
ui_init() {
  local size

  mkdir -p "$LOG_DIR"
  if [[ -z "${1:-}" ]]; then
    if [[ -f "$LOG" ]]; then
      mv "$LOG" "$LOG.1"
    fi
    printf 'dotup %s\n' "$(date)" > "$LOG"
  fi
  RUN_DIR=$(mktemp -d)
  RESULTS="$RUN_DIR/results"

  FRAMES=("|" "/" "-" "\\")
  BAR_FULL="=" BAR_TIP=">" BAR_EMPTY="-"
  if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then
    FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    BAR_FULL="━" BAR_TIP="╸" BAR_EMPTY="─"
  fi

  if [[ -t 1 && "${TERM:-dumb}" != "dumb" ]]; then
    measure_terminal
    if [[ "$COLS" -ge 40 && "$ROWS" -ge 8 ]]; then
      LIVE=true
      hide_cursor
      trap measure_terminal WINCH
    fi
  fi
}

# Set COLS and ROWS. 0 0 comes from a terminal that does not know its size.
measure_terminal() {
  read -r ROWS COLS <<< "$(stty size 2>/dev/null < /dev/tty || echo "0 0")"
  if [[ "${COLS:-0}" -eq 0 ]]; then
    ROWS=24 COLS=80
  fi
}

# Remove the temporary files and give the terminal back as it was.
ui_cleanup() {
  show_cursor
  if [[ -n "${RUN_DIR:-}" ]]; then
    rm -rf "$RUN_DIR"
  fi
}

# --- display ---

# The cursor is hidden while the window is redrawn, and shown for a prompt.
hide_cursor() { if $LIVE; then printf '\033[?25l'; fi; }
show_cursor() { if $LIVE; then printf '\033[?25h'; fi; }

# Print a result as its display line.
result_line() {
  case "$1" in
    ok) printf '%s' "${GREEN}✓${NC} $2" ;;
    changed) printf '%s' "${YELLOW}→${NC} $2" ;;
    note) printf '%s' "${DIM}•${NC} $2" ;;
    *) printf '%s' "${RED}✗${NC} $2" ;;
  esac
}

# Redraw the window: up to three results, the oldest dimmed once there are
# three, then the running step and the bar. Built as one string and printed in
# one write, so a partly drawn frame is never visible.
draw() {
  local label="$1" elapsed="$2" tick="$3" done_count="$4"
  local total=${#STEP_LABELS[@]} count=${#HISTORY[@]}
  local frame="" kind text i shown=0 width fill bar="" clock

  if [[ "$DRAWN" -gt 0 ]]; then
    frame=$'\033['"${DRAWN}A"
  fi
  for ((i = count > 3 ? count - 3 : 0; i < count; i++)); do
    kind="${HISTORY[i]%%$'\t'*}"
    text="${HISTORY[i]#*$'\t'}"
    text="${text:0:COLS - 4}"
    if ((i == count - 3)); then
      frame+=$'\r\033[K'"$DIM$(result_line "$kind" "$text" | sed $'s/\033\\[[0-9;]*m//g')$NC"$'\n'
    else
      frame+=$'\r\033[K'"$(result_line "$kind" "$text")"$'\n'
    fi
    shown=$((shown + 1))
  done

  clock="$((elapsed / 60)):$(printf '%02d' $((elapsed % 60)))"
  frame+=$'\r\033[K'"${YELLOW}${FRAMES[tick % ${#FRAMES[@]}]}${NC} ${label:0:COLS - 12}  $DIM$clock$NC"$'\n'

  width=$((COLS - 12 < 40 ? COLS - 12 : 40))
  fill=$((done_count * width / total))
  for ((i = 0; i < width; i++)); do
    if ((i < fill)); then
      bar+="$BAR_FULL"
    elif ((i == fill)); then
      bar+="$BAR_TIP$NC$DIM"
    else
      bar+="$BAR_EMPTY"
    fi
  done
  frame+=$'\r\033[K'"$GREEN$bar$NC  $done_count/$total"$'\n'

  printf '%s' "$frame"
  DRAWN=$((shown + 2))
}

# Erase the window.
clear_window() {
  if [[ "$DRAWN" -gt 0 ]]; then
    printf '\033[%dA\r\033[J' "$DRAWN"
    DRAWN=0
  fi
}

# --- running steps ---

# Queue a step: its label, its time limit in seconds (0 for none), and the
# command to run.
plan() {
  STEP_LABELS+=("$1")
  STEP_LIMITS+=("$2")
  STEP_COMMANDS+=("$3")
}

# Signal the running step's whole process group. Processes started through sudo
# belong to root and need sudo to signal.
signal_step() { ${SUDO:-} kill "-$1" -- "-$STEP_PID" 2>/dev/null || true; }

# Stop the running step with a signal, then by force if it is still there after
# the grace period. Force is never used on a step without a limit: killing dpkg
# partway leaves packages half installed.
stop_step() {
  local signal="$1" limit="$2" deadline=$((SECONDS + STEP_GRACE))

  signal_step "$signal"
  signal_step CONT
  while kill -0 "$STEP_PID" 2>/dev/null; do
    if ((limit > 0 && SECONDS >= deadline)); then
      signal_step KILL
      break
    fi
    command -p sleep 0.1
  done
}

# Run the queued steps that have not run yet, stopping with ABORTED set when an essential one fails.
# Neither this nor run_step may be called in a condition: bash then ignores
# `set -e` inside the steps too, and a step would carry on past an error.
run_plan() {
  while ((CURRENT < ${#STEP_LABELS[@]})); do
    run_step "$CURRENT"
    if $ABORTED; then
      return 0
    fi
    CURRENT=$((CURRENT + 1))
  done
}

# Run one step to its end and collect what it reported.
run_step() {
  local index="$1" label="${STEP_LABELS[$1]}" limit="${STEP_LIMITS[$1]}"
  local command="${STEP_COMMANDS[$1]}"
  local began=$SECONDS tick=0 status=0 stopped="" log_start

  printf '\n=== %s\n' "$label" >> "$LOG"
  log_start=$(log_size)
  : > "$RESULTS"

  # monitor mode gives the step its own process group, so it can be stopped
  # whole. As a background group it is suspended, not left waiting, if it reads
  # from the terminal
  set -m
  (
    set -eo pipefail
    trap - EXIT INT TERM WINCH
    $command
  ) >> "$LOG" 2>&1 < /dev/null &
  STEP_PID=$!
  set +m

  while kill -0 "$STEP_PID" 2>/dev/null; do
    # bash's own job list misses the suspension with monitor mode off again
    if ((tick % 10 == 9)) && [[ "$(ps -o stat= -p "$STEP_PID")" == T* ]]; then
      stopped="input"
    elif ((limit > 0 && SECONDS - began >= limit)); then
      stopped="limit"
    fi
    if [[ -n "$stopped" ]]; then
      stop_step TERM "$limit"
      break
    fi
    if $LIVE; then
      draw "$label" $((SECONDS - began)) "$tick" "$index"
    fi
    keep_sudo
    # check often at first, so a quick step does not cost a whole tick
    if ((tick < 10)); then
      command -p sleep 0.02
    else
      command -p sleep 0.1
    fi
    tick=$((tick + 1))
  done
  wait "$STEP_PID" 2>/dev/null || status=$?
  STEP_PID=""

  case "$stopped" in
    input) report warn "$label stopped: it asked for input" ;;
    limit) report warn "$label stopped after $((limit / 60)) minutes" ;;
    *)
      if [[ "$status" -ne 0 ]] && ! grep -q '^fatal' "$RESULTS"; then
        report warn "$label failed unexpectedly (exit $status)"
      fi
      ;;
  esac
  collect_results "$log_start" "$stopped"
}

# File the finished step's results for the summary. A problem's details are
# whatever the step logged since its previous result.
collect_results() {
  local from="$1" stopped="$2" kind at text

  while IFS=$'\t' read -r kind at text; do
    case "$kind" in
      reboot) REBOOT_NEEDED=true; continue ;;
      # belongs to the change before it, in the summary only
      detail) CHANGES+=("  $text"); continue ;;
      changed) CHANGES+=("$text") ;;
      note) NOTES+=("$text") ;;
      warn|fatal)
        PROBLEMS+=("$text")
        PROBLEM_DETAILS+=("$(describe_problem "$from" "$at" "$stopped")")
        if [[ "$kind" == "fatal" ]]; then
          ABORTED=true
        fi
        ;;
    esac
    from=$at
    HISTORY+=("$kind"$'\t'"$text")
    if ! $LIVE; then
      printf '%s\n' "$(result_line "$kind" "$text")"
    fi
  done < "$RESULTS"
}

# Refresh sudo's credentials once a minute, when there are any to refresh.
keep_sudo() {
  if ${KEEP_SUDO:-false} && ((SECONDS - ${SUDO_REFRESHED:-0} >= 60)); then
    sudo -n -v 2>/dev/null || true
    SUDO_REFRESHED=$SECONDS
  fi
}

# --- problems ---

# Print the lines of a stretch of the log that matter, and the likely cause
# when it is a recognized one.
describe_problem() {
  local from="$1" to="$2" stopped="$3" text="" lines cause

  if ((to > from)); then
    text=$(tail -c "+$((from + 1))" "$LOG" | head -c "$((to - from))" |
      sed $'s/\033\\[[0-9;?]*[a-zA-Z]//g; s/.*\r\\(.\\)/\\1/; s/\r//g' | grep -v '^[[:space:]]*$' || true)
  fi
  lines=$(grep -iE '(^|[^a-z])(error|fatal|failed|cannot|could not|unable|denied|refused|no space)|^E: |boom' <<< "$text" |
    grep -v '^\$ ' | awk '!seen[$0]++' | tail -3 || true)
  if [[ -z "$lines" ]]; then
    lines=$(grep -v '^\$ ' <<< "$text" | tail -3 || true)
  fi
  if [[ -n "$lines" ]]; then
    cut -c1-200 <<< "$lines"
  fi

  cause=$(likely_cause "$text" "$stopped")
  if [[ -n "$cause" ]]; then
    printf 'likely cause: %s\n' "$cause"
  fi
}

# Print the cause of a failure, or nothing when its output is not one of these.
likely_cause() {
  local text="$1" stopped="$2"

  if [[ "$stopped" == "input" ]]; then
    echo "it needs an answer or a password; run the last command in the log yourself"
  elif [[ "$stopped" == "limit" ]]; then
    echo "a stalled download or a stuck process; run dotup again"
  elif grep -qiE 'no space left on device' <<< "$text"; then
    echo "the disk is full"
  elif grep -qiE 'could not get lock|already locked|another active homebrew' <<< "$text"; then
    echo "another package manager is running; run dotup again once it finishes"
  elif grep -q 'enterprise\.proxmox\.com' <<< "$text"; then
    echo "the Proxmox enterprise repository needs a subscription; without one, switch to the no-subscription repository"
  elif grep -qiE 'a (terminal|password) is required' <<< "$text"; then
    echo "it needs your password; run the last command in the log yourself"
  elif grep -qiE 'not possible to fast-forward|diverging branches' <<< "$text"; then
    echo "$DOTFILES has commits that are not on the remote; rebase or push them"
  elif grep -qiE 'would be overwritten by merge' <<< "$text"; then
    echo "an uncommitted edit in $DOTFILES touches an updated file; commit or stash it"
  elif grep -qiE "could not resolve host|temporary failure (in name resolution|resolving)|network is unreachable|failed to connect|couldn't connect|connection (timed out|refused|reset)|operation too slow" <<< "$text"; then
    echo "a network problem; run dotup again once you are online"
  fi
}

# --- summary ---

# Print a heading and its entries, indented.
print_section() {
  local entry
  printf '\n%s\n' "$1"
  shift
  for entry in "$@"; do
    printf '    %s\n' "$entry"
  done
}

# Replace the window with the outcome of the run.
print_summary() {
  local finished="$CURRENT" total=${#STEP_LABELS[@]} count=${#PROBLEMS[@]} i line

  clear_window
  echo ""
  if [[ "$finished" -eq "$total" ]]; then
    printf '%s\n' "${GREEN}✓${NC} $total steps finished in $((SECONDS / 60)):$(printf '%02d' $((SECONDS % 60)))"
  else
    printf '%s\n' "${RED}✗${NC} stopped at step $((finished + 1)) of $total: ${STEP_LABELS[finished]}"
  fi
  if [[ ${#CHANGES[@]} -gt 0 ]]; then
    print_section "${YELLOW}→${NC} updated" "${CHANGES[@]}"
  fi
  if [[ ${#NOTES[@]} -gt 0 ]]; then
    print_section "${DIM}•${NC} notes" "${NOTES[@]}"
  fi
  if [[ "$count" -gt 0 ]]; then
    printf '\n%s\n' "${RED}✗${NC} $count problem$([[ "$count" -eq 1 ]] || echo s)"
    for ((i = 0; i < count; i++)); do
      printf '    %s\n' "${PROBLEMS[i]}"
      while IFS= read -r line; do
        if [[ -n "$line" ]]; then
          printf '      %s\n' "$DIM$line$NC"
        fi
      done <<< "${PROBLEM_DETAILS[i]}"
    done
    printf '\n    %s\n' "full log: $LOG"
  fi
  if [[ $((finished + 1)) -lt "$total" ]]; then
    print_section "${DIM}•${NC} not run" "${STEP_LABELS[@]:finished + 1}"
  fi
  if $REBOOT_NEEDED; then
    printf '\n%s\n' "${YELLOW}→${NC} reboot recommended"
  fi
}

# On Ctrl-C or TERM: stop the running step, then say where the run ended.
interrupted() {
  trap '' INT TERM
  if [[ -n "$STEP_PID" ]]; then
    stop_step INT "${STEP_LIMITS[CURRENT]}"
    STEP_PID=""
  fi
  NOTES+=("interrupted")
  print_summary
  exit 130
}
