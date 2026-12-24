-- Installs the missing treesitter parsers and rebuilds the outdated ones,
-- blocking until they are done. update.sh runs this in a headless Neovim after
-- the plugin sync, because the build step Lazy runs is asynchronous and dies
-- with the Neovim that started it. Exits non-zero on failure.

local CLI_TIMEOUT = 2 * 60 * 1000
local BUILD_TIMEOUT = 10 * 60 * 1000

--- Wait for the tree-sitter CLI, which LazyVim installs through mason.
local function ensure_cli()
  local ready, err
  LazyVim.treesitter.ensure_treesitter_cli(function(ok, e)
    ready, err = ok, e
  end)
  vim.wait(CLI_TIMEOUT, function()
    return ready ~= nil
  end, 100)
  if not ready then
    error(err or "timed out waiting for the tree-sitter CLI", 0)
  end
end

local ok, err = pcall(function()
  require("lazy").load({ plugins = { "nvim-treesitter" } })
  ensure_cli()

  local TS = require("nvim-treesitter")
  local wanted = LazyVim.opts("nvim-treesitter").ensure_installed or {}
  local installed = TS.install(wanted, { summary = true }):wait(BUILD_TIMEOUT)
  local updated = TS.update(nil, { summary = true }):wait(BUILD_TIMEOUT)
  if not (installed and updated) then
    error("some treesitter parsers failed to build", 0)
  end
end)

if not ok then
  io.stderr:write("\n" .. tostring(err) .. "\n")
  vim.cmd("cquit 1")
end
