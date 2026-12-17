-- Run with mise run dot:nvim-plugins. Neovim -l exits nonzero on Lua errors.
assert(vim.uv.fs_realpath(vim.fn.stdpath("config")) == vim.uv.cwd(), "Link the dotfiles Neovim config first")

-- Lazy installs missing plugins in rounds as new specs become available.
-- Each round rewrites its lockfile, potentially dropping pins for the next one.
local lock = vim.fn.readfile("lazy-lock.json")
local pins = vim.json.decode(table.concat(lock, "\n"))
vim.g.dotfiles_install_lock = vim.fn.tempname()
vim.api.nvim_create_autocmd("User", {
  pattern = "LazyInstallPre",
  callback = function()
    require("lazy.manage.lock").lock = vim.deepcopy(pins)
  end,
})
assert(vim.fn.writefile(lock, vim.g.dotfiles_install_lock) == 0)

-- -l skips normal startup. Run the same blocking install as the editor.
vim.o.loadplugins = true
require("config.lazy")
local plugins = require("lazy.core.config").plugins
for name, plugin in pairs(plugins) do
  assert(plugin._.installed and not require("lazy.core.plugin").has_errors(plugin), "Failed to install " .. name)
end

-- Lazy considers a checkout installed even if a previous make was interrupted.
local fzf = assert(plugins["telescope-fzf-native.nvim"], "Telescope requires make or cmake")
local library = fzf.dir .. "/build/libfzf.so"
if not vim.uv.fs_stat(library) then
  require("lazy").build({ plugins = { fzf }, wait = true, show = false })
  assert(vim.uv.fs_stat(library), "Telescope native build failed")
end

-- Take over the asynchronous install that LazyVim normally starts on first edit.
local languages = LazyVim.opts("nvim-treesitter").ensure_installed
local ts = require("nvim-treesitter")
assert(ts.install(languages, { max_jobs = 4 }):wait(600000), "Tree-sitter parser installation failed")
local installed = ts.get_installed("parsers")
for _, language in ipairs(languages) do
  assert(vim.list_contains(installed, language), "Missing Tree-sitter parser: " .. language)
end
io.stdout:write(("Neovim ready: %d plugins and %d requested parsers\n"):format(vim.tbl_count(plugins), #languages))
