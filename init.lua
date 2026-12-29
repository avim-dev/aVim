-- aVim entry point (Neovim 0.13+)

-- Enable Neovim's built-in Lua bytecode cache before loading any modules (big win on Windows NTFS).
pcall(vim.loader.enable)

-- Disable stock netrw and Neovim 0.13's built-in dir plugin before runtime plugins load
-- so directory launches (`avim .`) enter the Dashboard cleanly in a single frame with zero flash.
if vim.g.loaded_netrw == nil then
  vim.g.loaded_netrw = 1
end
if vim.g.loaded_netrwPlugin == nil then
  vim.g.loaded_netrwPlugin = 1
end
if vim.g.loaded_nvim_dir_plugin == nil then
  vim.g.loaded_nvim_dir_plugin = 1
end

if vim.fn.has("nvim-0.13") == 0 then
  vim.notify(
    "aVim requires Neovim 0.13+ (native filewatcher autoread and built-in LSP APIs will be degraded). Current: "
      .. tostring(vim.version()),
    vim.log.levels.ERROR
  )
end

require("avim").setup()
