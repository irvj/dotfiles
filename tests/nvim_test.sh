#!/bin/bash
# The nvim scripts run in the real Neovim; the update.sh side uses the stub.

# Run a tracked script in the real Neovim with init.lua read from stdin. Sets
# STATUS and OUTPUT.
run_nvim() {
  [[ -n "$REAL_NVIM" ]] || skip "nvim not installed"
  mkdir -p "$TEST_DIR/config/nvim"
  cat > "$TEST_DIR/config/nvim/init.lua"
  STATUS=0
  OUTPUT=$(XDG_CONFIG_HOME="$TEST_DIR/config" XDG_DATA_HOME="$TEST_DIR/data" \
    XDG_STATE_HOME="$TEST_DIR/state" XDG_CACHE_HOME="$TEST_DIR/cache" \
    "$REAL_NVIM" --headless "+luafile $REPO/nvim/$1" +qa 2>&1 < /dev/null) || STATUS=$?
}

# Print an init.lua that loads a copy of the real lazy.nvim with one plugin
# cloned from the given path. lazy.nvim also updates itself, here from a local
# repository.
lazy_init() {
  [[ -d "$LAZY_DIR" ]] || skip "lazy.nvim not installed"
  local remote="$TEST_DIR/github.com/folke/lazy.nvim.git"
  mkdir -p "$remote" "$TEST_DIR/data/nvim/lazy"
  cp -R "$LAZY_DIR/lua" "$LAZY_DIR/doc" "$remote/"
  commit_all "$remote"
  git clone -q "$remote" "$TEST_DIR/data/nvim/lazy/lazy.nvim"
  cat <<LUA
vim.opt.rtp:prepend("$TEST_DIR/data/nvim/lazy/lazy.nvim")
require("lazy").setup({ { url = "file://$1", name = "example" } }, {
  install = { missing = false },
  rocks = { enabled = false },
})
LUA
}

test_plugin_sync_succeeds() {
  local init
  mkdir "$TEST_DIR/plugin"
  echo x > "$TEST_DIR/plugin/README.md"
  commit_all "$TEST_DIR/plugin"
  init=$(lazy_init "$TEST_DIR/plugin") || skip "$init"
  run_nvim sync-plugins.lua <<< "$init"
  assert_status 0
  [[ -f "$TEST_DIR/data/nvim/lazy/example/README.md" ]] || fail "plugin not installed"
}

test_plugin_sync_reports_failed_plugin() {
  local init
  init=$(lazy_init "$TEST_DIR/missing") || skip "$init"
  run_nvim sync-plugins.lua <<< "$init"
  assert_status 1
  assert_output "plugins with errors: example"
}

test_plugin_sync_reports_broken_config() {
  run_nvim sync-plugins.lua <<< 'error("boom")'
  assert_status 1
  assert_output "config failed to load"
}

# Print an init.lua whose fake nvim-treesitter finishes updating after 300ms
# with the given result, creating $TEST_DIR/built.
treesitter_init() {
  cat <<LUA
package.preload["lazy"] = function() return { load = function() end } end
package.preload["nvim-treesitter"] = function()
  local function task(delay, result)
    local done = false
    vim.defer_fn(function()
      if delay > 0 then vim.fn.writefile({}, "$TEST_DIR/built") end
      done = true
    end, delay)
    return { wait = function(_, timeout)
      vim.wait(timeout, function() return done end, 10)
      return result
    end }
  end
  return {
    install = function() return task(0, true) end,
    update = function() return task(300, $1) end,
  }
end
_G.LazyVim = {
  opts = function() return {} end,
  treesitter = { ensure_treesitter_cli = function(cb) vim.schedule(function() cb(true) end) end },
}
LUA
}

test_parser_update_waits_for_build() {
  run_nvim update-parsers.lua <<< "$(treesitter_init true)"
  assert_status 0
  [[ -f "$TEST_DIR/built" ]] || fail "exited before the build finished"
}

test_parser_update_reports_failed_build() {
  run_nvim update-parsers.lua <<< "$(treesitter_init false)"
  assert_status 1
  assert_output "failed to build"
}

test_dotup_warns_when_nvim_steps_fail() {
  setup_home mac
  stub nvim <<< '[[ "$1" != --headless ]] || { echo "plugins with errors: x"; exit 1; }; echo "NVIM v1.0.0"'
  dotup
  assert_status 2
  assert_output "lazyvim plugin sync failed"
  assert_output "treesitter parser update failed"
  refute_output "plugins synced"
}
