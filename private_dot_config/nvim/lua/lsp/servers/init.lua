-- ~/.config/nvim/lua/lsp/servers/init.lua
-- Registry of per-server LSP configs, keyed by server name.

return {
  lua_ls = require("lsp.servers.lua_ls"),
}
