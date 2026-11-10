-- ~/.config/nvim/lua/plugins/lsp.lua
-- LSP client config. nvim-lspconfig provides the server defaults; our
-- capabilities and per-server overrides live in lua/lsp/.

return {
  {
    "neovim/nvim-lspconfig",
    dependencies = {
      "hrsh7th/cmp-nvim-lsp",
      "mason-org/mason-lspconfig.nvim",
    },
    config = function()
      require("lsp").setup()
    end,
  },
}
