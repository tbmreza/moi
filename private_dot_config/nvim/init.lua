-- ~/.config/nvim/init.lua

-- Set <space> as leader key
vim.g.mapleader = " "
vim.g.maplocalleader = " "
local map = vim.api.nvim_set_keymap

-- General options
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.wildignorecase = true
vim.opt.completeopt = { "menu", "menuone", "noselect" }
vim.o.autoread = true

-- Trigger checktime to refresh buffers when focus is gained, entering a buffer, or idling
vim.api.nvim_create_autocmd({ "BufEnter", "CursorHold", "CursorHoldI", "FocusGained" }, {
  callback = function()
    if vim.fn.mode() ~= 'c' then
      vim.cmd("checktime")
    end
  end,
})


-- Yank/copy to system clipboard
vim.opt.clipboard = "unnamedplus"

-- Cycle through tabs
vim.keymap.set("n", "<Tab>", "gt", { desc = "Next tab" })
vim.keymap.set("n", "<S-Tab>", "gT", { desc = "Previous tab" })

map("n", "mm", "yygccp", { noremap = false })


-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.loop.fs_stat(lazypath) then
  vim.fn.system({
    "git",
    "clone",
    "--filter=blob:none",
    "https://github.com/folke/lazy.nvim.git",
    "--branch=stable",
    lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

-- Configure Plugins
require("lazy").setup({ { import = "plugins" } })

-- Always-on Git widget (local module)
vim.keymap.set("n", "<leader>gw", function()
  require("git-widget").focus()
end, { desc = "Git widget: stage/commit/undo" })
vim.keymap.set("n", "<leader>gW", function()
  require("git-widget").toggle()
end, { desc = "Toggle Git widget" })
require("git-widget").setup()
