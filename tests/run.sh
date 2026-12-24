#!/bin/bash
set -eo pipefail

# Runs the test suite: every test_* function in tests/*_test.sh, in parallel,
# each in its own process and temporary home. Pass part of a test's name to run
# only the tests matching it. TEST_JOBS sets how many run at once.

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
export REPO
source "$REPO/tests/lib.sh"

# Run one test and record its result as a file named after its status.
run_one() {
  local file="${1%%:*}" name="${1#*:}" status=0

  export TEST_DIR="$WORK/$name"
  export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$TEST_DIR"
  cp "$FIXTURES/gitconfig" "$GIT_CONFIG_GLOBAL"
  # git may only use local files, so a test that misses a stub fails instead of
  # reaching the network
  export GIT_ALLOW_PROTOCOL=file
  git config --file "$GIT_CONFIG_GLOBAL" "url.$TEST_DIR/github.com/.insteadOf" "https://github.com/"
  (
    set -e
    source "$file"
    "$name"
  ) > "$TEST_DIR/log" 2>&1 || status=$?

  case "$status" in
    0) echo "ok    $name"; : > "$WORK/$name.ok" ;;
    77) echo "skip  $name ($(tail -1 "$TEST_DIR/log"))"; : > "$WORK/$name.skip" ;;
    *) printf 'FAIL  %s\n%s\n' "$name" "$(sed 's/^/      /' "$TEST_DIR/log")"; : > "$WORK/$name.fail" ;;
  esac
}

if [[ "${1:-}" == "--one" ]]; then
  run_one "$2"
  exit 0
fi

WORK=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$WORK"' EXIT
export WORK FIXTURES="$WORK/fixtures"
# the real tools some tests need, found before the stubs shadow them
REAL_NVIM=$(command -v nvim || true)
export REAL_NVIM LAZY_DIR="${LAZY_DIR:-$HOME/.local/share/nvim/lazy/lazy.nvim}"

mkdir -p "$FIXTURES"
export GIT_CONFIG_GLOBAL="$FIXTURES/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$GIT_CONFIG_GLOBAL" user.name test
git config --file "$GIT_CONFIG_GLOBAL" user.email test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
build_fixtures "$FIXTURES"

tests=$(grep -oE '^test_[a-z0-9_]+' "$REPO"/tests/*_test.sh | grep -F -- "${1:-test_}" || true)
if [[ -z "$tests" ]]; then
  echo "no tests match '${1:-}'"
  exit 1
fi
tr '\n' '\0' <<< "$tests" | xargs -0 -n1 -P "${TEST_JOBS:-$(getconf _NPROCESSORS_ONLN)}" "$REPO/tests/run.sh" --one

count() { find "$WORK" -maxdepth 1 -name "*.$1" | wc -l | tr -d ' '; }
total=$(grep -c . <<< "$tests")
echo ""
echo "$(count ok) passed, $(count fail) failed, $(count skip) skipped"
# counts passes and skips, so a test that dies without a result is a failure
[[ $(($(count ok) + $(count skip))) -eq "$total" ]]
