-- ~/.config/nvim/lua/lsp/init.lua
-- Centralized LSP configuration: server list, capabilities, and enablement.
--
-- nvim-lspconfig now ships its configs in its `lsp/` directory, so
-- `vim.lsp.config()` / `vim.lsp.enable()` auto-resolve the defaults (cmd,
-- filetypes, root detection) for every server. We only add overrides here.

local M = {}

-- Single source of truth for LSP servers. Mason installs these
-- (see lua/plugins/mason.lua) and we enable them below. To add a server:
--   1. append its name here,
--   2. optionally add an override file at lua/lsp/servers/<name>.lua.
M.servers = { "lua_ls", "pyright", "ts_ls", "bashls" } -- clangd: disabled for now (not writing C/C++)

local overrides = require("lsp.servers")

function M.setup()
  -- Default capabilities, merged into every server via the "*" config.
  local capabilities = require("cmp_nvim_lsp").default_capabilities()
  vim.lsp.config("*", { capabilities = capabilities })

  for _, name in ipairs(M.servers) do
    if overrides[name] then
      vim.lsp.config(name, overrides[name])
    end
    vim.lsp.enable(name)
  end
end

return M
