-- ~/.config/nvim/lua/lsp/servers/lua_ls.lua
-- lua-language-server settings tuned for Neovim (plugin/config) development.

return {
  settings = {
    Lua = {
      runtime = { version = "LuaJIT" },
      diagnostics = { globals = { "vim" } },
      workspace = {
        checkThirdParty = false,
        -- Index the Neovim runtime so `vim.*` and friends resolve.
        library = vim.list_extend(
          { vim.env.VIMRUNTIME },
          vim.api.nvim_get_runtime_file("lua", true)
        ),
      },
      telemetry = { enable = false },
    },
  },
}
