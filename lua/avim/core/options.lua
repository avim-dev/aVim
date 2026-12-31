local M = {}

local SPECIAL_KEYS = {
  mapleader = true,
  maplocalleader = true,
  mouse = true,
  clipboard = true,
  clear_search_on_esc = true,
  colorscheme = true,
  treesitter = true,
}
M.SPECIAL_KEYS = SPECIAL_KEYS

---Set a Neovim option default only when the user has not already explicitly configured it.
---@param name string
---@param value any
local function set_default(name, value)
  local ok_info, info = pcall(vim.api.nvim_get_option_info2, name, {})
  if ok_info and type(info) == "table" and info.was_set then
    return
  end
  vim.opt[name] = value
end

---@param user_opts? { mouse?: boolean|string, clipboard?: boolean|string, clear_search_on_esc?: boolean, treesitter?: boolean, [string]: any }
function M.setup(user_opts)
  user_opts = user_opts or {}

  -- Leader keys (set before plugins and keymaps; declarative options.mapleader / maplocalleader take effect first)
  if type(user_opts.mapleader) == "string" and user_opts.mapleader ~= "" then
    vim.g.mapleader = user_opts.mapleader
  elseif user_opts.mapleader ~= nil then
    vim.notify("aVim: invalid options.mapleader value (" .. vim.inspect(user_opts.mapleader) .. "); expected non-empty string", vim.log.levels.WARN)
  end
  if type(user_opts.maplocalleader) == "string" and user_opts.maplocalleader ~= "" then
    vim.g.maplocalleader = user_opts.maplocalleader
  elseif user_opts.maplocalleader ~= nil then
    vim.notify("aVim: invalid options.maplocalleader value (" .. vim.inspect(user_opts.maplocalleader) .. "); expected non-empty string", vim.log.levels.WARN)
  end
  if vim.g.mapleader == nil then
    vim.g.mapleader = " "
  end
  if vim.g.maplocalleader == nil then
    vim.g.maplocalleader = "\\"
  end

  local opt = vim.opt

  -- Native file reload (Neovim 0.13 filewatcher-driven autoread)
  set_default("autoread", true)

  -- Clean, restrained UI foundation (surface chrome & highlights live strictly inside lua/avim/ui/)
  set_default("termguicolors", true)
  set_default("laststatus", 3) -- global statusline flush with window bottom
  set_default("number", true)
  set_default("relativenumber", true)
  set_default("numberwidth", 4)
  set_default("signcolumn", "yes")
  set_default("cursorline", true)
  set_default("cmdheight", 0) -- hide empty bottom command bar until typing : or /
  set_default("scrolloff", 6)
  set_default("sidescrolloff", 4)
  set_default("wrap", false)
  set_default("splitright", true)
  set_default("splitbelow", true)
  set_default("showcmdloc", "statusline")
  local ok_sm, sm_info = pcall(vim.api.nvim_get_option_info2, "shortmess", {})
  if not (ok_sm and type(sm_info) == "table" and sm_info.was_set) then
    opt.shortmess:append("I") -- suppress default Neovim intro in favor of aVim dashboard
  end

  -- Suppress line-number gutter strictly on the initial empty/directory startup window (scope = "local"
  -- so global vim.go.number / relativenumber / signcolumn / cursorline defaults are never mutated).
  if vim.v.vim_did_enter == 0 and #vim.api.nvim_list_uis() > 0 then
    local argc = vim.fn.argc()
    local is_dash_launch = (argc == 0)
      or (argc == 1 and vim.fn.isdirectory(tostring(vim.fn.argv(0) or "")) == 1)
    if is_dash_launch then
      local win0 = vim.api.nvim_get_current_win()
      vim.api.nvim_set_option_value("number", false, { scope = "local", win = win0 })
      vim.api.nvim_set_option_value("relativenumber", false, { scope = "local", win = win0 })
      vim.api.nvim_set_option_value("signcolumn", "no", { scope = "local", win = win0 })
      vim.api.nvim_set_option_value("cursorline", false, { scope = "local", win = win0 })
    end
  end

  -- Editing defaults (thin, native)
  set_default("expandtab", true)
  set_default("shiftwidth", 2)
  set_default("tabstop", 2)
  set_default("ignorecase", true)
  set_default("smartcase", true)
  set_default("undofile", true)
  set_default("updatetime", 250)
  set_default("timeoutlen", 400)
  set_default("confirm", true)
  if user_opts.mouse == nil then
    set_default("mouse", "a")
  elseif user_opts.mouse == true then
    opt.mouse = "a"
  elseif user_opts.mouse == false then
    opt.mouse = ""
  elseif type(user_opts.mouse) == "string" and user_opts.mouse:match("^[nvichra]*$") then
    opt.mouse = user_opts.mouse
  else
    vim.notify("aVim: invalid options.mouse value (" .. vim.inspect(user_opts.mouse) .. "), falling back to 'a'", vim.log.levels.WARN)
    opt.mouse = "a"
  end
  if user_opts.clipboard == nil then
    set_default("clipboard", "unnamedplus")
  elseif user_opts.clipboard == true then
    opt.clipboard = "unnamedplus"
  elseif user_opts.clipboard == false then
    opt.clipboard = ""
  elseif type(user_opts.clipboard) == "string" then
    local ok_cb = pcall(function()
      opt.clipboard = user_opts.clipboard
    end)
    if not ok_cb then
      vim.notify(
        "aVim: invalid options.clipboard value (" .. vim.inspect(user_opts.clipboard) .. "), falling back to 'unnamedplus'",
        vim.log.levels.WARN
      )
      opt.clipboard = "unnamedplus"
    end
  else
    vim.notify(
      "aVim: invalid options.clipboard value (" .. vim.inspect(user_opts.clipboard) .. "), falling back to 'unnamedplus'",
      vim.log.levels.WARN
    )
    opt.clipboard = "unnamedplus"
  end

  -- Keep terminal buffers hidden rather than killed when switching windows
  set_default("hidden", true)

  -- Apply any additional explicit Neovim option overrides from lua/user/config.lua `options = { ... }`
  for k, v in pairs(user_opts) do
    if not SPECIAL_KEYS[k] and type(k) == "string" then
      local ok_set = pcall(function()
        vim.opt[k] = v
      end)
      if not ok_set then
        vim.notify(("aVim: invalid options.%s value (%s); skipped"):format(k, vim.inspect(v)), vim.log.levels.WARN)
      end
    end
  end

  -- Subtle highlight flash on yank (LazyVim / Neovim 0.13 native polish)
  local yank_group = vim.api.nvim_create_augroup("avim_highlight_yank", { clear = true })
  vim.api.nvim_create_autocmd("TextYankPost", {
    group = yank_group,
    callback = function()
      pcall(vim.hl.on_yank)
    end,
    desc = "Highlight yanked text briefly",
  })

  -- Enable Neovim built-in Treesitter highlighting automatically when a parser is installed
  local ts_group = vim.api.nvim_create_augroup("avim_native_treesitter", { clear = true })
  if user_opts.treesitter ~= false then
    vim.api.nvim_create_autocmd("FileType", {
      group = ts_group,
      callback = function(ev)
        local ft = ev.match or ""
        if vim.bo[ev.buf].buftype == "" and ft ~= "" and ft ~= "directory" and ft ~= "netrw" and not ft:match("^avim%-") then
          pcall(vim.treesitter.start, ev.buf)
        end
      end,
      desc = "Start native Treesitter highlighting when available",
    })
  end
end

return M
