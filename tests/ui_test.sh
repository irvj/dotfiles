#!/bin/bash

# Run lib/ui.sh with steps read from stdin, plain or, with arguments, through
# terminal.py. Sets STATUS and OUTPUT.
run_steps() {
  {
    printf '%s\n' '#!/bin/bash' 'set -eo pipefail' "DOTFILES='$REPO'" \
      'source "$DOTFILES/lib/ui.sh"' 'trap ui_cleanup EXIT' \
      'trap interrupted INT TERM' 'STEP_GRACE=1' 'ui_init'
    cat
    printf '%s\n' 'run_plan' 'print_summary' 'if $ABORTED; then exit 1; fi'
  } > "$TEST_DIR/steps.sh"
  export XDG_STATE_HOME="$TEST_DIR/state"
  STATUS=0
  if [[ $# -gt 0 ]]; then
    command -v python3 > /dev/null || skip "python3 not installed"
    OUTPUT=$(python3 "$REPO/tests/terminal.py" "$@" bash "$TEST_DIR/steps.sh" 2>&1) || STATUS=$?
  else
    OUTPUT=$(bash "$TEST_DIR/steps.sh" 2>&1 < /dev/null) || STATUS=$?
  fi
}

test_ui_step_stops_at_first_error() {
  run_steps <<'STEPS'
crash() { false; success "carried on"; }
after() { success "next step ran"; }
plan "crash" 0 crash
plan "after" 0 after
STEPS
  assert_output "crash failed unexpectedly (exit 1)"
  refute_output "carried on"
  assert_output "next step ran"
}

test_ui_essential_failure_ends_run() {
  run_steps <<'STEPS'
first() { die "it broke"; }
plan "first" 0 first
plan "second" 0 true
plan "third" 0 true
STEPS
  assert_status 1
  assert_output "stopped at step 1 of 3: first"
  assert_output "it broke"
  assert_output "    second"
  assert_output "    third"
}

test_ui_stuck_step_is_stopped() {
  run_steps <<'STEPS'
# ignores the polite signal, so it has to be killed, children included
stuck() { trap '' TERM; bash -c 'trap "" TERM; sleep 25; sleep 25'; }
after() { success "next step ran"; }
plan "stuck" 1 stuck
plan "after" 0 after
STEPS
  assert_status 0
  assert_output "stuck stopped after"
  assert_output "next step ran"
  ! pgrep -f "sleep 25" > /dev/null || fail "left a process running"
}

test_ui_step_asking_for_input_is_stopped() {
  run_steps --interrupt "never appears" <<'STEPS'
asks() { read -r answer < /dev/tty; success "answered"; }
after() { success "next step ran"; }
plan "asks" 0 asks
plan "after" 0 after
STEPS
  assert_status 0
  assert_output "asks stopped: it asked for input"
  refute_output "answered"
  assert_output "2 steps finished"
}

test_ui_interrupt_stops_step_and_restores_terminal() {
  run_steps --interrupt "long step" <<'STEPS'
long() { sleep 26; }
plan "long step" 0 long
plan "after" 0 true
STEPS
  assert_status 130
  assert_output "stopped at step 1 of 2: long step"
  assert_output "cursor: shown"
  ! pgrep -f "sleep 26" > /dev/null || fail "left a process running"
}

test_ui_live_window_stays_five_lines() {
  run_steps --interrupt "never appears" <<'STEPS'
many() { success "result one"; success "result two"; changed "tool v1 → v2"; success "result four"; }
slow() { sleep 0.5; success "result five"; }
plan "many" 0 many
plan "slow" 0 slow
STEPS
  assert_status 0
  assert_output "window: 5 lines"
  assert_output "cursor: shown"
  # the window gives way to the summary, which repeats only the changes
  refute_output "result"
  assert_output "tool v1 → v2"
}

test_ui_keeps_an_earlier_sudo_login_alive() {
  setup_home workstation
  # the stub needs no password, as when one was given just before the run
  run_steps <<'STEPS'
PLATFORM=workstation
source "$DOTFILES/lib/common.sh"
source "$DOTFILES/lib/linux.sh"
init_linux
SUDO_REFRESHED=-60
slow() { command -p sleep 0.3; }
plan "slow" 0 slow
STEPS
  assert_status 0
  [[ "$(grep -c '^sudo -v' "$CALLS")" -eq 2 ]] || fail "the login was not refreshed during the step"
}

test_ui_problem_details_and_causes() {
  run_steps <<'STEPS'
offline() { echo "unrelated"; echo "fatal: Could not resolve host: x.org"; warn "download failed"; }
full() { echo "write: No space left on device"; warn "unpack failed"; }
odd() { echo "error: something else entirely"; warn "odd failed"; }
enterprise() { echo "E: Failed to fetch https://enterprise.proxmox.com/debian/pve 401"; warn "update failed"; }
plan "offline" 0 offline
plan "full" 0 full
plan "enterprise" 0 enterprise
plan "odd" 0 odd
STEPS
  assert_output "4 problems"
  assert_output "Could not resolve host: x.org"
  assert_output "likely cause: a network problem"
  assert_output "likely cause: the disk is full"
  assert_output "likely cause: the Proxmox enterprise repository"
  assert_output "error: something else entirely"
  refute_output "unrelated"
  [[ "$(grep -c 'likely cause' <<< "$OUTPUT")" -eq 3 ]] || fail "guessed at an unknown failure"
  assert_output "full log: $TEST_DIR/state/dotfiles/dotup.log"
  grep -q "unrelated" "$TEST_DIR/state/dotfiles/dotup.log" || fail "log is incomplete"
}
