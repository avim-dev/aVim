-- aVim entry point (Neovim 0.13+)

if vim.fn.has("nvim-0.13") == 0 then
  vim.notify(
    "aVim requires Neovim 0.13+ (native filewatcher autoread and built-in LSP APIs will be degraded). Current: "
      .. tostring(vim.version()),
    vim.log.levels.ERROR
  )
end

require("avim").setup()
