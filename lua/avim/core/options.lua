local M = {}

---@param user_opts? { mouse?: boolean|string, clipboard?: boolean|string, clear_search_on_esc?: boolean }
function M.setup(user_opts)
  user_opts = user_opts or {}

  -- Leader keys (set before plugins and keymaps)
  if vim.g.mapleader == nil then
    vim.g.mapleader = " "
  end
  if vim.g.maplocalleader == nil then
    vim.g.maplocalleader = "\\"
  end

  local opt = vim.opt

  -- Native file reload (Neovim 0.13 filewatcher-driven autoread)
  opt.autoread = true

  -- Clean, restrained UI
  opt.termguicolors = true
  opt.laststatus = 3 -- global statusline
  opt.number = true
  opt.relativenumber = true
  opt.signcolumn = "yes"
  opt.cursorline = true
  opt.cmdheight = 1
  opt.scrolloff = 6
  opt.sidescrolloff = 4
  opt.wrap = false
  opt.splitright = true
  opt.splitbelow = true
  opt.shortmess:append("I") -- suppress default Neovim intro in favor of aVim dashboard

  -- Editing defaults (thin, native)
  opt.expandtab = true
  opt.shiftwidth = 2
  opt.tabstop = 2
  opt.smartindent = true
  opt.ignorecase = true
  opt.smartcase = true
  opt.undofile = true
  opt.updatetime = 250
  opt.timeoutlen = 400
  opt.confirm = true
  if user_opts.mouse == nil or user_opts.mouse == true then
    opt.mouse = "a"
  elseif user_opts.mouse == false then
    opt.mouse = ""
  elseif type(user_opts.mouse) == "string" and user_opts.mouse:match("^[nvichra]*$") then
    opt.mouse = user_opts.mouse
  else
    vim.notify("aVim: invalid options.mouse value (" .. vim.inspect(user_opts.mouse) .. "), falling back to 'a'", vim.log.levels.WARN)
    opt.mouse = "a"
  end
  if user_opts.clipboard == nil or user_opts.clipboard == true then
    opt.clipboard = "unnamedplus"
  elseif user_opts.clipboard == false then
    opt.clipboard = ""
  elseif type(user_opts.clipboard) == "string" then
    opt.clipboard = user_opts.clipboard
  end

  -- Keep terminal buffers hidden rather than killed when switching windows
  opt.hidden = true

  -- Enable Neovim built-in Treesitter highlighting automatically when a parser is installed
  local ts_group = vim.api.nvim_create_augroup("avim_native_treesitter", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = ts_group,
    callback = function(ev)
      if vim.bo[ev.buf].buftype == "" then
        pcall(vim.treesitter.start, ev.buf)
      end
    end,
    desc = "Start native Treesitter highlighting when available",
  })
end

return M
