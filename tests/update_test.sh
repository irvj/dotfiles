#!/bin/bash

test_mac_clean_run_twice() {
  setup_home mac
  dotup; assert_status 0; assert_output "steps finished in"
  [[ -f "$HOME/.claude/CLAUDE.md" ]] || fail "Claude config was not installed"
  [[ -f "$HOME/.claude/skills/frontend-design/SKILL.md" ]] || fail "Claude skill was not installed"
  refute_called "claude "
  dotup; assert_status 0; assert_output "steps finished in"
  refute_called "claude "
  refute_called "sudo "
}

test_mac_cask_failure_does_not_stop_the_run() {
  setup_home mac
  stub brew <<< '[[ "$*" != "upgrade --cask" ]] || { echo "sudo: a password is required"; exit 1; }'
  dotup
  assert_status 2
  assert_output "cask upgrade failed"
  assert_output "likely cause: it needs your password"
  assert_called "opencode --version"
}

test_log_keeps_the_previous_run() {
  setup_home mac
  dotup
  dotup
  grep -q '^\$ brew update' "$HOME/.local/state/dotfiles/dotup.log" || fail "command not logged"
  [[ -f "$HOME/.local/state/dotfiles/dotup.log.1" ]] || fail "previous log lost"
}

test_linux_clean_run_twice() {
  setup_home workstation
  mkdir -p "$HOME/.local/share/fonts/JetBrainsMonoNerdFont"
  dotup; assert_status 0; assert_output "steps finished in"
  refute_called "claude "
  dotup; assert_status 0; assert_output "steps finished in"
  refute_called "claude "
  refute_called "brew "
}

test_claude_code_is_not_installed_when_missing() {
  setup_home mac
  rm "$HOME/.local/bin/claude"
  dotup
  assert_status 0
  refute_called "claude.ai/install.sh"
  refute_called "claude "
  [[ ! -e "$HOME/.claude/CLAUDE.md" ]] || fail "Claude config was installed without Claude Code"
  [[ ! -e "$HOME/.claude/skills/frontend-design" ]] || fail "Claude skill was installed without Claude Code"
  [[ -f "$HOME/.local/share/opencode/skills/frontend-design/SKILL.md" ]] ||
    fail "OpenCode skill was not installed"
}

# --- pull ---

test_age_is_declared_for_mac_and_linux() {
  source "$REPO/lib/common.sh"
  [[ " ${APT_PACKAGES[*]} " == *" age "* ]] || fail "age is missing from APT_PACKAGES"
  [[ " ${BREW_PACKAGES[*]} " == *" age "* ]] || fail "age is missing from BREW_PACKAGES"
}

test_pull_failure_continues() {
  setup_home mac
  git -C "$HOME/.dotfiles" remote set-url origin "$TEST_DIR/gone.git"
  dotup
  assert_status 2
  assert_output "dotfiles pull failed, continuing"
  assert_called "brew upgrade"
}

test_pull_with_uncommitted_edit() {
  setup_home mac
  git config --file "$GIT_CONFIG_GLOBAL" pull.rebase true
  push_upstream README.md "upstream"
  echo "# local" >> "$HOME/.dotfiles/zshrc"
  dotup
  assert_status 0
  assert_output "dotfiles updated (1 files changed)"
  grep -q "^# local$" "$HOME/.dotfiles/zshrc" || fail "local edit lost"
}

test_pull_conflict_leaves_checkout_intact() {
  setup_home mac
  git config --file "$GIT_CONFIG_GLOBAL" pull.rebase true
  push_upstream zshrc "# upstream"
  echo "# local" >> "$HOME/.dotfiles/zshrc"
  git -C "$HOME/.dotfiles" commit -qam local
  dotup
  assert_status 2
  assert_output "dotfiles pull failed, continuing"
  ! grep -q '^<<<<<<<' "$HOME/.dotfiles/zshrc" || fail "conflict markers left behind"
}

test_starts_over_in_the_pulled_version() {
  setup_home mac
  push_upstream lib/common.sh "BREW_PACKAGES+=(newly-declared)"
  dotup
  assert_status 0
  assert_output "dotfiles updated (1 files changed)"
  assert_called "newly-declared"
  [[ "$(grep -c '^brew update' "$CALLS")" -eq 1 ]] || fail "steps did not run exactly once"
  [[ ! -L "$HOME/.dotfiles/.update.lock" ]] || fail "lock left behind"
}

test_step_count_includes_the_pull_after_starting_over() {
  local restarted
  setup_home mac
  push_upstream README.md "changed"
  dotup
  assert_output "dotfiles updated"
  restarted=$(grep -oE '[0-9]+ steps finished' <<< "$OUTPUT")
  dotup
  assert_output "dotfiles up to date"
  assert_output "$restarted"
}

test_finish_time_includes_the_pull_after_starting_over() {
  local git time
  setup_home mac
  push_upstream README.md "changed"
  git=$(command -v git)
  # a slow pull; every other git command runs as usual
  printf '#!/bin/bash\n[[ "$*" != *" pull "*--ff-only* ]] || /bin/sleep 4\nexec "%s" "$@"\n' "$git" > "$HOME/.local/bin/git"
  chmod +x "$HOME/.local/bin/git"
  dotup
  assert_output "dotfiles updated"
  time=$(sed -n 's/.*steps finished in 0:0*\([0-9][0-9]*\)$/\1/p' <<< "$OUTPUT")
  [[ "$time" -ge 4 ]] || fail "the finish time leaves out the pull"
}

test_live_window_lists_the_pull_after_starting_over() {
  local window
  command -v python3 > /dev/null || skip "python3 not installed"
  setup_home mac
  push_upstream README.md "changed"
  # long enough for the window to be drawn
  stub brew <<< '[[ "$1" != update ]] || /bin/sleep 2'
  OUTPUT=$(python3 "$REPO/tests/terminal.py" --interrupt "homebrew definitions" "$HOME/.dotfiles/update.sh" 2>&1) || true
  window=$(sed -n '/^--- interrupted at/,/^--- end/p' <<< "$OUTPUT")
  [[ "$(grep -c "dotfiles updated (1 files changed)" <<< "$window")" -eq 1 ]] ||
    fail "the window does not list the pull once"
}

# A sudo that asks for a password, and accepts only "right".
stub_sudo_password() {
  rm "$HOME/.local/bin/sudo"
  cat > "$HOME/.local/bin/sudo" <<'STUB'
#!/bin/bash
if [[ "$1" == "-v" ]]; then
  read -rsp "[sudo] password: " password < /dev/tty
  echo
  [[ "$password" == right ]] || exit 1
  : > "$TEST_DIR/unlocked"
elif [[ -e "$TEST_DIR/unlocked" ]]; then
  exec "$REPO/tests/stubs/sudo" "$@"
else
  exit 1
fi
STUB
  chmod +x "$HOME/.local/bin/sudo"
}

test_sudo_prompt_replaces_the_live_window() {
  local password
  command -v python3 > /dev/null || skip "python3 not installed"
  setup_home workstation
  stub_sudo_password
  for password in wrong right; do
    OUTPUT=$(TERMINAL_ANSWER=$password python3 "$REPO/tests/terminal.py" \
      --answer "[sudo] password:" "$HOME/.dotfiles/update.sh" 2>&1) || true
    assert_output "answered: 1"
    # the pull's window, drawn before the prompt, must not stay behind
    refute_output "0/1"
    assert_output "sudo is needed for the system packages."
    if [[ "$password" == wrong ]]; then
      assert_output "sudo is needed to update this machine"
    else
      assert_output "steps finished"
    fi
  done
}

# --- upgraded packages ---

test_mac_summary_lists_upgraded_packages() {
  setup_home mac
  stub brew <<'STUB'
case "$*" in
  "upgrade --formula") : > "$TEST_DIR/upgraded" ;;
  "list --formula --versions")
    if [[ -e "$TEST_DIR/upgraded" ]]; then
      printf '%s\n' "abseil 1.0 2.0" "git 2.0" "glow 3.0" "ripgrep 14.1.1" "zlib 1.0"
    else
      printf '%s\n' "abseil 1.0" "git 2.0" "ripgrep 14.1.0" "zlib 1.0"
    fi ;;
esac
STUB
  dotup
  assert_status 0
  # declared packages come first; unchanged ones are left out
  assert_output "    homebrew packages: 3 updated
      glow 3.0 installed
      ripgrep 14.1.0 → 14.1.1
      abseil 1.0 → 2.0
"
  refute_output "zlib"
  assert_output "homebrew casks up to date"
}

test_mac_failed_upgrade_lists_what_changed() {
  setup_home mac
  stub brew <<'STUB'
case "$*" in
  "upgrade --formula") : > "$TEST_DIR/upgraded"; echo "Error: zlib: no bottle"; exit 1 ;;
  "list --formula --versions")
    if [[ -e "$TEST_DIR/upgraded" ]]; then echo "git 2.1"; else echo "git 2.0"; fi ;;
esac
STUB
  dotup
  assert_status 1
  assert_output "homebrew upgrade failed"
  assert_output "Error: zlib: no bottle"
  assert_output "git 2.0 → 2.1"
}

test_linux_summary_caps_upgraded_packages() {
  setup_home workstation
  stub apt-get <<< '[[ "$*" != *" upgrade "* ]] || : > "$TEST_DIR/upgraded"'
  stub dpkg-query <<'STUB'
[[ "$*" == *Status-Status* ]] || exit 1
version=1.0
if [[ -e "$TEST_DIR/upgraded" ]]; then version=2.0; fi
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do echo "installed lib$i $version"; done
echo "installed tmux $version"
echo "config-files removed $version"
STUB
  dotup
  assert_output "system packages: 13 updated
      tmux 1.0 → 2.0
      lib01 1.0 → 2.0"
  assert_output "and 3 more, listed in $HOME/.local/state/dotfiles/dotup.log"
  refute_output "lib10"
  refute_output "removed"
  grep -q "lib12 1.0 → 2.0" "$HOME/.local/state/dotfiles/dotup.log" || fail "the log lacks the full list"
}

# --- lock ---

test_second_run_is_refused() {
  local pid tries=0
  setup_home mac
  # holds the first run at `brew update` until the test creates $TEST_DIR/go,
  # for 20 seconds at most
  stub brew <<'STUB'
tries=0
while [[ $1 == update && ! -e "$TEST_DIR/go" ]] && ((tries++ < 200)); do /bin/sleep 0.1; done
STUB
  "$HOME/.dotfiles/update.sh" > "$TEST_DIR/first" 2>&1 < /dev/null &
  pid=$!
  while ! grep -q '^brew update' "$CALLS"; do
    ((tries++ < 200)) || fail "first run never started"
    /bin/sleep 0.1
  done
  dotup
  touch "$TEST_DIR/go"
  assert_status 1
  assert_output "already running (pid $pid)"
  wait "$pid" || fail "first run failed: $(cat "$TEST_DIR/first")"
  dotup
  assert_status 0
}

test_stale_lock_is_taken_over() {
  setup_home mac
  # this test's own PID: alive, but not a dotup
  ln -s "$$" "$HOME/.dotfiles/.update.lock"
  dotup
  assert_status 0
  [[ ! -L "$HOME/.dotfiles/.update.lock" ]] || fail "lock left behind"
}

# --- apt ---

test_apt_never_prompts() {
  setup_home workstation
  dotup
  assert_called "DEBIAN_FRONTEND=noninteractive apt-get"
  assert_called "--force-confold"
  assert_called "DPkg::Lock::Timeout=600"
}

test_apt_update_waits_for_list_lock() {
  setup_home workstation
  mkdir -p "$HOME/.local/share/fonts/JetBrainsMonoNerdFont"
  stub apt-get <<'STUB'
if [[ "${!#}" == update && "$(grep -c '^apt-get .*update$' "$CALLS")" -lt 3 ]]; then
  echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 1" >&2
  exit 100
fi
echo "0 upgraded, 0 newly installed"
STUB
  dotup
  assert_status 0
  [[ "$(grep -c '^apt-get .*update$' "$CALLS")" -eq 3 ]] || fail "did not retry"
}

test_apt_update_failure_aborts_with_reason() {
  setup_home workstation
  stub apt-get <<< 'echo "E: The repository is not signed" >&2; exit 100'
  dotup
  assert_status 1
  assert_output "The repository is not signed"
  refute_called "sleep"
}

# --- snap ---

test_newsboat_skipped_without_snapd() {
  setup_home workstation
  mkdir -p "$HOME/.local/share/fonts/JetBrainsMonoNerdFont"
  rm "$FAKE_ROOT/run/snapd.socket"
  stub snap <<< 'exit 1'
  dotup
  assert_status 0
  assert_output "snapd is not running here, skipping newsboat"
  assert_called "systemctl enable --now snapd.socket"
  # every snap command stalls without snapd
  ! grep -q '^snap ' "$CALLS" || fail "ran a snap command"
}

test_newsboat_install_bounds_the_seed_wait() {
  setup_home workstation
  stub snap <<< '[[ "$1" != wait ]]'
  dotup
  assert_called "timeout 300 snap wait system seed.loaded"
  assert_output "newsboat installed"
}

# --- release tools ---

# Serve a neovim 2.0.0 release whose binary runs the given script line.
serve_nvim_release() {
  local arch=x86_64 dir
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; esac
  dir="$TEST_DIR/release/nvim-linux-$arch"
  mkdir -p "$dir/bin"
  printf '#!/bin/bash\n%s\n' "$1" > "$dir/bin/nvim"
  chmod +x "$dir/bin/nvim"
  tar czf "$TEST_DIR/nvim.tar.gz" -C "$TEST_DIR/release" "nvim-linux-$arch"
  stub curl <<'STUB'
case "$*" in
  *neovim/neovim/releases/latest) echo "location: https://github.com/x/x/releases/tag/v2.0.0" ;;
  *nvim-linux*) cp "$TEST_DIR/nvim.tar.gz" "$(sed 's/.*-fsSLo \([^ ]*\).*/\1/' <<< "$*")" ;;
  *) exit 22 ;;
esac
STUB
  mkdir -p "$FAKE_ROOT/opt/nvim/bin"
  echo old > "$FAKE_ROOT/opt/nvim/bin/nvim"
}

test_nvim_release_replaces_old() {
  setup_home workstation
  serve_nvim_release 'echo "NVIM v2.0.0"'
  dotup
  refute_output "neovim install failed"
  grep -q "v2.0.0" "$FAKE_ROOT/opt/nvim/bin/nvim" || fail "new release not installed"
  [[ "$(ls "$FAKE_ROOT/opt")" == nvim ]] || fail "staging directories left behind"
}

test_nvim_kept_when_swap_fails() {
  setup_home workstation
  serve_nvim_release 'echo "NVIM v2.0.0"'
  stub sudo <<< '[[ "$*" != "mv /opt/nvim.new /opt/nvim" ]] || exit 1'
  dotup
  assert_output "neovim install failed"
  assert_called "sudo mv /opt/nvim.new /opt/nvim"
  [[ "$(cat "$FAKE_ROOT/opt/nvim/bin/nvim")" == old ]] || fail "old neovim lost"
}

test_nvim_kept_when_release_cannot_run() {
  setup_home workstation
  serve_nvim_release 'exit 1'
  dotup
  assert_output "neovim install failed"
  refute_called "sudo mv"
  [[ "$(cat "$FAKE_ROOT/opt/nvim/bin/nvim")" == old ]] || fail "old neovim lost"
}

test_interrupted_font_is_retried() {
  local fonts
  setup_home workstation
  fonts="$HOME/.local/share/fonts"
  mkdir "$TEST_DIR/font"
  head -c 200000 /dev/urandom > "$TEST_DIR/font/JetBrainsMonoNerdFont-Bold.ttf"
  head -c 200000 /dev/urandom > "$TEST_DIR/font/JetBrainsMonoNerdFont-Regular.ttf"
  tar cJf "$TEST_DIR/font.tar.xz" -C "$TEST_DIR/font" .

  stub curl <<< '[[ "$*" == *nerd-fonts* ]] || exit 22; head -c 300000 "$TEST_DIR/font.tar.xz"; exit 18'
  dotup
  assert_output "nerd font install failed"
  [[ -z "$(ls -A "$fonts")" ]] || fail "partial font left behind"

  stub curl <<< '[[ "$*" == *nerd-fonts* ]] || exit 22; cat "$TEST_DIR/font.tar.xz"'
  dotup
  assert_output "nerd font installed"
  [[ "$(ls "$fonts/JetBrainsMonoNerdFont" | wc -l)" -eq 2 ]] || fail "font incomplete"
}
