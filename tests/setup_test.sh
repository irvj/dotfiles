#!/bin/bash
# setup.sh, run whole with its system paths moved into $FAKE_ROOT, system
# commands stubbed, and OpenSSH's own sshd reading the SSH configuration.

# Prepare a machine for a route. The login user's home is $HOME; it exists only
# once the test, or setup, creates the user.
setup_machine() {
  local platform="$1" tool

  setup_home "$platform"
  mv "$HOME/.dotfiles" "$TEST_DIR/checkout"
  export FAKE_EUID=1000
  case "$platform" in vps|proxmox) FAKE_EUID=0 ;; esac

  for tool in uname id getent adduser visudo chown install chsh ufw zsh sshd; do
    ln -s "$REPO/tests/stubs/tool" "$HOME/.local/bin/$tool"
  done
  stub uname <<< "[[ $platform == mac ]] && echo Darwin || echo Linux"
  stub id <<'STUB'
case "$1" in
  -un) echo tester ;;
  -Gn) echo "deploy sudo" ;;
  *) [[ -e "$TEST_DIR/user" ]] || exit 1 ;;
esac
STUB
  stub getent <<< 'echo "deploy:x:1000:1000::$HOME:/bin/bash"'
  stub adduser <<< ': > "$TEST_DIR/user"'
  stub install <<< 'cp "${@: -2:1}" "${@: -1}"'
  # drops "-H -u USER", so the command runs as the tester
  stub sudo <<< 'if [[ "$1" == "-H" ]]; then shift 3; fi'
  stub sshd <<< '/usr/sbin/sshd -f "$FAKE_ROOT/etc/ssh/sshd_config" "$@"'

  sed -e "s#/root#$FAKE_ROOT/root#g" -e "s#/etc/#$FAKE_ROOT/etc/#g" \
    -e "s#/run/sshd#$FAKE_ROOT/run/sshd#g" -e "s#/opt/homebrew#$FAKE_ROOT/opt/homebrew#g" \
    -e "s#/usr/local/bin/brew#$FAKE_ROOT/usr/local/bin/brew#g" -e 's/\$EUID/$FAKE_EUID/g' \
    "$REPO/setup.sh" > "$TEST_DIR/setup.sh"

  # setup only has to hand over to update.sh; its own tests cover the rest
  git clone -q "$TEST_DIR/github.com/irvj/dotfiles.git" "$TEST_DIR/upstream"
  printf '#!/bin/bash\necho "update.sh $*" >> "$CALLS"\n' > "$TEST_DIR/upstream/update.sh"
  commit_all "$TEST_DIR/upstream"
  git -C "$TEST_DIR/upstream" push -q origin HEAD
  mkdir -p "$FAKE_ROOT/root"
}

# A server with an SSH key for root and passwords on, as cloud-init leaves it.
setup_server() {
  [[ -x /usr/sbin/sshd ]] || skip "sshd not installed"
  setup_machine vps
  SSH_DIR="$FAKE_ROOT/etc/ssh"
  ROOT_KEYS="$FAKE_ROOT/root/.ssh/authorized_keys"
  mkdir -p "$SSH_DIR/sshd_config.d" "$FAKE_ROOT/etc/sudoers.d" "$FAKE_ROOT/root/.ssh"
  ssh-keygen -q -t ed25519 -N '' -C me -f "$TEST_DIR/key"
  KEY=$(cat "$TEST_DIR/key.pub")
  echo "$KEY" > "$ROOT_KEYS"
  printf '%s\n' "HostKey $TEST_DIR/key" "Include $SSH_DIR/sshd_config.d/*.conf" \
    "KbdInteractiveAuthentication yes" > "$SSH_DIR/sshd_config"
  echo "PasswordAuthentication yes" > "$SSH_DIR/sshd_config.d/50-cloud-init.conf"
  cp -R "$SSH_DIR" "$TEST_DIR/ssh-before"
  unset SSH_CONNECTION
}

# Run setup.sh with no terminal to answer from. Sets STATUS and OUTPUT.
run_setup() {
  STATUS=0
  OUTPUT=$(perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' \
    bash "$TEST_DIR/setup.sh" "$@" 2>&1 < /dev/null) || STATUS=$?
}

# Print what sshd would do with a setting now.
effective() {
  /usr/sbin/sshd -T -f "$SSH_DIR/sshd_config" -C user=deploy,host=x,addr=192.0.2.1 |
    awk -v name="$1" 'tolower($1) == name { print $2 }'
}

assert_locked_down() {
  local name
  for name in permitrootlogin passwordauthentication kbdinteractiveauthentication; do
    [[ "$(effective "$name")" == no ]] || fail "$name is still on"
  done
}

assert_ssh_untouched() {
  diff -r "$TEST_DIR/ssh-before" "$SSH_DIR" || fail "the SSH configuration changed"
  refute_called "ufw --force enable"
}

# --- vps ---

test_setup_vps_hardens_and_installs() {
  setup_server
  run_setup vps
  assert_status 0
  assert_locked_down
  [[ "$(cat "$HOME/.ssh/authorized_keys")" == "$KEY" ]] || fail "key not copied"
  assert_called "ufw allow 22/tcp"
  assert_called "ufw --force enable"
  assert_called "update.sh --skip-pull"
  assert_output "Keep this session open"
  [[ "$(cat "$HOME/.dotfiles/.platform")" == vps ]] || fail "platform not recorded"
}

test_setup_vps_rerun_keeps_keys_and_needs_yes() {
  setup_server
  run_setup vps
  printf '%s' "ssh-ed25519 AAAAother other" >> "$HOME/.ssh/authorized_keys"
  : > "$CALLS"
  run_setup vps
  [[ "$STATUS" -ne 0 ]] || fail "re-run was not refused without -y"
  refute_called "ufw"
  run_setup vps -y
  assert_status 0
  assert_locked_down
  [[ "$(grep -c . "$HOME/.ssh/authorized_keys")" -eq 2 ]] || fail "keys lost or repeated"
}

test_setup_vps_refuses_without_a_usable_key() {
  setup_server
  : > "$ROOT_KEYS"
  run_setup vps
  assert_status 1
  assert_output "no usable SSH key"
  assert_ssh_untouched
  refute_called "apt-get"

  echo "ssh-ed25519 not-a-key" > "$ROOT_KEYS"
  run_setup vps
  assert_status 1
  assert_ssh_untouched

  # a key tied to a command gives no login
  echo "command=\"/usr/bin/backup\" $KEY" > "$ROOT_KEYS"
  run_setup vps
  assert_status 1
  assert_ssh_untouched
}

test_setup_vps_lifts_cloud_image_key_restriction() {
  setup_server
  echo "no-port-forwarding,command=\"echo 'Please login as the user \\\"ubuntu\\\" rather than root.';sleep 10;exit 142\" $KEY" > "$ROOT_KEYS"
  run_setup vps
  assert_status 0
  [[ "$(cat "$HOME/.ssh/authorized_keys")" == "$KEY" ]] || fail "restriction was copied"
}

test_setup_vps_opens_every_ssh_port() {
  setup_server
  printf 'Port 2222\nPort 2200\n' >> "$SSH_DIR/sshd_config"
  stub systemctl <<< '[[ "$1" != show ]] || echo "Listen=[::]:2022 (Stream)"'
  export SSH_CONNECTION="192.0.2.1 50000 192.0.2.2 2022"
  run_setup vps
  assert_status 0
  assert_called "ufw allow 2222/tcp"
  assert_called "ufw allow 2200/tcp"
  assert_called "ufw allow 2022/tcp"
}

test_setup_vps_refuses_when_sshd_bars_the_user() {
  local setting
  for setting in "AllowUsers admin" "AllowGroups admins" "DenyUsers dep*" "DenyGroups sudo" \
    "PubkeyAuthentication no" "AuthorizedKeysFile /etc/keys/%u"; do
    (
      TEST_DIR="$TEST_DIR/${setting%% *}"
      mkdir "$TEST_DIR"
      git config --file "$GIT_CONFIG_GLOBAL" --remove-section "url.${TEST_DIR%/*}/github.com/" 2> /dev/null || true
      git config --file "$GIT_CONFIG_GLOBAL" "url.$TEST_DIR/github.com/.insteadOf" "https://github.com/"
      setup_server
      echo "$setting" >> "$SSH_DIR/sshd_config"
      rm -rf "$TEST_DIR/ssh-before"
      cp -R "$SSH_DIR" "$TEST_DIR/ssh-before"
      run_setup vps
      assert_status 1
      assert_output "SSH was not changed."
      assert_ssh_untouched
      git config --file "$GIT_CONFIG_GLOBAL" --remove-section "url.$TEST_DIR/github.com/"
    )
  done
}

test_setup_vps_accepts_a_user_sshd_allows() {
  setup_server
  printf 'AllowUsers admin deploy@192.0.2.*\nAllowGroups sudo\n' >> "$SSH_DIR/sshd_config"
  run_setup vps
  assert_status 0
  assert_locked_down
}

test_setup_vps_hardens_config_without_include() {
  setup_server
  sed -i.bak '/^Include/d' "$SSH_DIR/sshd_config"
  echo "PermitRootLogin yes" >> "$SSH_DIR/sshd_config"
  run_setup vps
  assert_status 0
  assert_locked_down
}

test_setup_vps_restores_ssh_when_settings_do_not_hold() {
  setup_server
  # a Match block wins over the global settings
  printf 'Match User root\n  PermitRootLogin yes\n' >> "$SSH_DIR/sshd_config"
  rm -rf "$TEST_DIR/ssh-before"
  cp -R "$SSH_DIR" "$TEST_DIR/ssh-before"
  run_setup vps
  assert_status 1
  assert_output "previous ones were restored"
  assert_ssh_untouched
}

test_setup_vps_restores_ssh_when_restart_fails() {
  setup_server
  stub systemctl <<< '[[ "$1" != restart ]]'
  run_setup vps
  assert_status 1
  assert_output "previous ones were restored"
  assert_ssh_untouched
}

# --- machine checks ---

test_setup_refuses_the_wrong_machine() {
  setup_machine mac
  stub uname <<< 'echo Linux'
  run_setup mac
  assert_status 1
  assert_output "only runs on macOS"

  export FAKE_EUID=0
  ln -s "$REPO/tests/stubs/tool" "$HOME/.local/bin/pveversion"
  run_setup vps
  assert_status 1
  assert_output "use the proxmox route"

  # a system without apt-get
  if [[ ! -x /usr/bin/apt-get ]]; then
    rm "$HOME/.local/bin/apt-get"
    run_setup proxmox
    assert_status 1
    assert_output "Debian or Ubuntu"
  fi
  [[ ! -e "$HOME/.dotfiles" ]] || fail "setup went ahead"
}

# --- packages ---

test_setup_waits_for_apt_lists_lock() {
  setup_machine workstation
  stub apt-get <<'STUB'
if [[ "$*" == *update* && ! -e "$TEST_DIR/tried" ]]; then
  : > "$TEST_DIR/tried"
  echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 1 (apt-get)"
  exit 100
fi
STUB
  run_setup workstation
  assert_status 0
  assert_output "Waiting for another package manager"
  assert_called "DPkg::Lock::Timeout=600 install -y git"
  assert_called "update.sh --skip-pull"
  assert_called "chsh -s"
}

test_setup_explains_proxmox_enterprise_repository() {
  setup_machine proxmox
  stub apt-get <<< 'echo "E: Failed to fetch https://enterprise.proxmox.com/debian/pve 401 Unauthorized"; exit 100'
  run_setup proxmox
  [[ "$STATUS" -ne 0 ]] || fail "setup carried on"
  assert_output "no-subscription"
  refute_called "update.sh"
}

test_setup_homebrew_installer_gets_the_terminal() {
  local python
  python=$(command -v python3) || skip "python3 not installed"
  setup_machine mac
  rm "$HOME/.local/bin/brew"
  # leaves out the directory of a Homebrew the machine itself has
  PATH="$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  stub curl <<< 'echo "[[ -t 0 ]] && echo installer has a terminal"'
  OUTPUT=$("$python" "$REPO/tests/terminal.py" bash -c 'cat "$TEST_DIR/setup.sh" | bash -s mac' 2>&1) || true
  assert_output "installer has a terminal"
}

# --- existing files ---

test_setup_reset_moves_files_to_a_backup() {
  setup_machine mac
  mkdir -p "$HOME/.config/nvim"
  echo mine > "$HOME/.zshrc"
  echo mine > "$HOME/.config/nvim/init.lua"

  run_setup mac
  assert_status 0
  [[ "$(cat "$HOME/.zshrc")" == mine ]] || fail "reset without being asked to"

  run_setup mac -y
  assert_status 0
  [[ ! -e "$HOME/.zshrc" && ! -e "$HOME/.config/nvim" ]] || fail "not reset"
  [[ "$(cat "$HOME"/.setup-backup.*/.zshrc)" == mine ]] || fail ".zshrc was lost"
  [[ "$(cat "$HOME"/.setup-backup.*/.config/nvim/init.lua)" == mine ]] || fail "nvim config was lost"
}

test_setup_rerun_continues_over_a_local_edit() {
  setup_machine mac
  git clone -q https://github.com/irvj/dotfiles.git "$HOME/.dotfiles"
  push_upstream README.md "changed upstream"
  echo "local edit" >> "$HOME/.dotfiles/README.md"
  run_setup mac
  assert_status 0
  assert_output "continuing with the existing checkout"
  assert_called "update.sh --skip-pull"
  grep -q "local edit" "$HOME/.dotfiles/README.md" || fail "the edit was lost"
}

test_setup_replaces_an_incomplete_clone() {
  setup_machine mac
  mkdir "$HOME/.dotfiles"
  echo mine > "$HOME/.dotfiles/notes"
  run_setup mac
  assert_status 0
  [[ "$(cat "$HOME"/.dotfiles.backup.*/notes)" == mine ]] || fail "old directory was lost"
  assert_called "update.sh --skip-pull"
}
