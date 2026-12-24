#!/bin/bash

# Merge the given JSON into $TEST_DIR/dest.json, whose content, unless empty,
# is the first argument.
merge() {
  source "$REPO/lib/json.sh"
  if [[ -n "$1" ]]; then
    printf '%s' "$1" > "$TEST_DIR/dest.json"
  fi
  printf '%s' "$2" > "$TEST_DIR/source.json"
  merge_json "$TEST_DIR/dest.json" "$TEST_DIR/source.json"
}

test_json_merge_keeps_local_keys() {
  merge '{"mine":1,"both":{"a":1,"b":1}}' '{"both":{"b":2},"new":3}'
  $MERGED || fail "change not reported"
  [[ "$(jq -cS . "$TEST_DIR/dest.json")" == '{"both":{"a":1,"b":2},"mine":1,"new":3}' ]] ||
    fail "$(cat "$TEST_DIR/dest.json")"
  [[ "$(find "$TEST_DIR" -name 'dest.json*' | wc -l)" -eq 1 ]] || fail "staged file left behind"
}

test_json_merge_leaves_equal_data_untouched() {
  merge '{ "b":2,   "a":1 }' '{"a":1}'
  ! $MERGED || fail "reported a change"
  [[ "$(cat "$TEST_DIR/dest.json")" == '{ "b":2,   "a":1 }' ]] || fail "rewrote the file"
}

test_json_merge_refuses_invalid_file() {
  if merge '{broken' '{"a":1}'; then
    fail "accepted invalid JSON"
  fi
  [[ "$(cat "$TEST_DIR/dest.json")" == '{broken' ]] || fail "changed the file"
}

test_json_merge_creates_missing_file() {
  merge '' '{"a":1}'
  $MERGED || fail "change not reported"
  [[ "$(jq -c . "$TEST_DIR/dest.json")" == '{"a":1}' ]] || fail "not created"
}

test_newsboat_config_replaces_links_and_backs_up_files() {
  setup_home mac
  mkdir "$HOME/.newsboat"
  ln -s /nonexistent/urls "$HOME/.newsboat/urls"
  echo mine > "$HOME/.newsboat/config"
  # not the newsboat snap of the machine running the test
  sed -i.bak "s#/snap/newsboat/current#$FAKE_ROOT&#g" "$HOME/.dotfiles/newsboat/install-config.sh"
  "$HOME/.dotfiles/newsboat/install-config.sh"
  assert_link "$HOME/.newsboat/urls" "$HOME/.dotfiles/newsboat/urls"
  assert_link "$HOME/.newsboat/config" "$HOME/.dotfiles/newsboat/config"
  [[ "$(cat "$HOME/.newsboat/config".backup.*)" == mine ]] || fail "config was not backed up"
}

test_newsboat_feeds_hold_no_credentials() {
  ! grep -vE '^#' "$REPO/newsboat/urls" | grep -E '://[^/]*@|[?&](token|key|auth|secret|password)=' ||
    fail "a feed URL embeds a credential"
}
