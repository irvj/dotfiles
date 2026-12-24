-- Installs, updates, and cleans the Lazy plugins, blocking until they are
-- done. update.sh runs this in a headless Neovim, which on its own exits 0
-- whatever happened to the config or the plugins. Exits non-zero, naming what
-- failed, when the config does not load or a plugin has errors.

local ok, err = pcall(function()
  -- Neovim reports an init.lua that raised an error as E5113 and carries on
  local startup = vim.fn.execute("messages"):match("E5113:[^\n]*")
  if startup then
    error("the Neovim config failed to load: " .. startup, 0)
  end

  -- With process output streamed, the headless default, Lazy does not record a
  -- failed git command as an error of its task.
  local Config = require("lazy.core.config")
  Config.options.headless.process = false
  require("lazy").sync({ wait = true, show = false })

  local Plugin = require("lazy.core.plugin")
  local failed = {}
  for name, plugin in pairs(Config.plugins) do
    if Plugin.has_errors(plugin) then
      failed[#failed + 1] = name
    end
  end
  if #failed > 0 then
    table.sort(failed)
    error("plugins with errors: " .. table.concat(failed, ", "), 0)
  end
end)

if not ok then
  io.stderr:write("\n" .. tostring(err) .. "\n")
  vim.cmd("cquit 1")
end
