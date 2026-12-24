#!/bin/bash
# Test helpers: an isolated home per test, stub tools, and assertions.

STUBBED_TOOLS=(brew nvim lazygit starship claude opencode rustup curl snap
  weechat-headless apt-get dpkg dpkg-query docker systemctl usermod gpg sleep timeout)

# Create the fixtures every test copies: this working tree as a git remote, and
# local stand-ins for the GitHub repositories the scripts clone.
build_fixtures() {
  local dir="$1" repo src

  src="$dir/src"
  mkdir -p "$src"
  (cd "$REPO" && git ls-files -co --exclude-standard | while IFS= read -r f; do
    [[ -f "$f" ]] && printf '%s\n' "$f"
  done | tar cf - -T -) | tar xf - -C "$src"
  commit_all "$src"
  git clone -q --bare "$src" "$dir/github.com/irvj/dotfiles.git"

  for repo in LazyVim/starter zsh-users/zsh-autosuggestions zsh-users/zsh-syntax-highlighting; do
    mkdir -p "$dir/github.com/$repo"
    echo "$repo" > "$dir/github.com/$repo/README.md"
    commit_all "$dir/github.com/$repo"
  done
}

# Commit everything in a directory, making it a repository if it is not one.
commit_all() {
  git -C "$1" init -q
  git -C "$1" add -A
  git -C "$1" commit -qm "change"
}

# Give the test its own home on a platform, with the dotfiles cloned and every
# external tool stubbed.
setup_home() {
  local platform="$1" tool

  cp -R "$FIXTURES/github.com" "$TEST_DIR/github.com"
  export HOME="$TEST_DIR/home" CALLS="$TEST_DIR/calls"
  export OVERRIDES="$TEST_DIR/overrides" FAKE_ROOT="$TEST_DIR/root"
  export TMPDIR="$TEST_DIR/tmp"
  export DOTFILES_PRIVATE_REPO="$TEST_DIR/no-private-repo"
  unset DOTFILES DOTFILES_PRIVATE_DIR WEECHAT_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME

  mkdir -p "$HOME/.local/bin" "$OVERRIDES" "$TMPDIR" "$FAKE_ROOT/opt" \
    "$FAKE_ROOT/usr/local/bin" "$FAKE_ROOT/etc/apt/sources.list.d" "$FAKE_ROOT/run"
  : > "$FAKE_ROOT/run/snapd.socket"
  : > "$CALLS"
  for tool in "${STUBBED_TOOLS[@]}"; do
    ln -s "$REPO/tests/stubs/tool" "$HOME/.local/bin/$tool"
  done
  ln -s "$REPO/tests/stubs/sudo" "$HOME/.local/bin/sudo"
  ln -s "$REPO/tests/stubs/mktemp" "$HOME/.local/bin/mktemp"
  export PATH="$HOME/.local/bin:$PATH"

  git clone -q https://github.com/irvj/dotfiles.git "$HOME/.dotfiles"
  echo "$platform" > "$HOME/.dotfiles/.platform"
}

# Replace a stub's behavior with a script read from stdin.
stub() { cat > "$OVERRIDES/$1"; }

# Run dotup without a terminal. Sets STATUS and OUTPUT.
dotup() {
  STATUS=0
  OUTPUT=$("$HOME/.dotfiles/update.sh" "$@" 2>&1 < /dev/null) || STATUS=$?
}

# Push a commit to the dotfiles remote that appends a line to a file.
push_upstream() {
  local file="$1" line="$2" work="$TEST_DIR/upstream"

  [[ -d "$work" ]] || git clone -q "$TEST_DIR/github.com/irvj/dotfiles.git" "$work"
  echo "$line" >> "$work/$file"
  commit_all "$work"
  git -C "$work" push -q origin HEAD
}

# --- assertions ---

fail() {
  echo "FAIL: $1"
  if [[ -n "${OUTPUT:-}" ]]; then
    printf '%s\n' "--- output" "$OUTPUT"
  fi
  exit 1
}

# End the test as skipped rather than passed.
skip() {
  echo "SKIP: $1"
  exit 77
}

assert_status() { [[ "$STATUS" -eq "$1" ]] || fail "expected exit $1, got $STATUS"; }
assert_output() { [[ "$OUTPUT" == *"$1"* ]] || fail "output lacks: $1"; }
refute_output() { [[ "$OUTPUT" != *"$1"* ]] || fail "output has: $1"; }
assert_called() { grep -qF -- "$1" "$CALLS" || fail "never called: $1"; }
refute_called() { ! grep -qF -- "$1" "$CALLS" || fail "called: $1"; }
assert_link() { [[ "$(readlink "$1")" == "$2" ]] || fail "$1 does not link to $2"; }
