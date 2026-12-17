local install_lock = vim.g.dotfiles_install_lock
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  -- Publish the checkout only after Git succeeds so setup can retry a failed clone.
  vim.fn.mkdir(vim.fs.dirname(lazypath), "p")
  local stage = assert(vim.uv.fs_mkdtemp(lazypath .. ".XXXXXX"))
  local ref = install_lock and vim.json.decode(table.concat(vim.fn.readfile(install_lock), "\n"))["lazy.nvim"].commit
    or "stable"
  local function git(args)
    local result = vim.system(args, { timeout = 300000 }):wait()
    if result.code ~= 0 then
      vim.fn.delete(stage, "rf")
      error("Failed to install lazy.nvim: " .. result.stderr)
    end
  end
  git({ "git", "clone", "--filter=blob:none", "--no-checkout", lazyrepo, stage })
  git({ "git", "-C", stage, "checkout", "--detach", ref })
  assert(vim.uv.fs_rename(stage, lazypath))
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  lockfile = install_lock,
  local_spec = not install_lock,
  -- Avoid starving individual checkouts on slower connections.
  concurrency = 4,
  git = { timeout = 300 },
  spec = {
    -- add LazyVim and import its plugins
    { "LazyVim/LazyVim", import = "lazyvim.plugins" },
    -- import/override with your plugins
    { import = "plugins" },
    -- install.lua waits for missing parsers itself. Skip the async update and setup hooks.
    install_lock and { "nvim-treesitter/nvim-treesitter", build = false, config = function() end } or nil,
  },
  defaults = {
    -- By default, only LazyVim plugins will be lazy-loaded. Your custom plugins will load during startup.
    -- If you know what you're doing, you can set this to `true` to have all your custom plugins lazy-loaded by default.
    lazy = false,
    -- It's recommended to leave version=false for now, since a lot the plugin that support versioning,
    -- have outdated releases, which may break your Neovim install.
    version = false, -- always use the latest git commit
    -- version = "*", -- try installing the latest stable version for plugins that support semver
  },
  install = { colorscheme = { "tokyonight", "habamax" } },
  checker = {
    enabled = not install_lock, -- check for updates only in the editor
    notify = false, -- notify on update
  }, -- automatically check for plugin updates
  performance = {
    rtp = {
      -- disable some rtp plugins
      disabled_plugins = {
        "gzip",
        -- "matchit",
        -- "matchparen",
        -- "netrwPlugin",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
