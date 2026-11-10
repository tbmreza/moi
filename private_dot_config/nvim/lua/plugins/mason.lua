-- ~/.config/nvim/lua/plugins/mason.lua
-- Mason: installs LSP servers, linters, and formatters.

return {
  {
    "mason-org/mason.nvim",
    cmd = "Mason",
    config = function()
      require("mason").setup()
    end,
  },

  {
    "mason-org/mason-lspconfig.nvim",
    dependencies = { "mason-org/mason.nvim" },
    config = function()
      require("mason-lspconfig").setup({
        -- Keep in sync with lua/lsp/init.lua (the single source of truth).
        ensure_installed = require("lsp").servers,
      })
    end,
  },
}
