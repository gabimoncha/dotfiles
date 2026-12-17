return {
  { "nvim-mini/mini.ai", enabled = false },
  { "folke/todo-comments.nvim", enabled = false },

  -- LazyVim and its Markdown extra also enable these by default.
  { "neovim/nvim-lspconfig", enabled = false },
  { "mason-org/mason.nvim", enabled = false },
  { "folke/lazydev.nvim", enabled = false },
  { "saghen/blink.cmp", enabled = false },
  { "stevearc/conform.nvim", enabled = false },
  { "mfussenegger/nvim-lint", enabled = false },

  -- Keep JSON5 highlighting without the JSON language server and schemas.
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "json5" } } },
}
