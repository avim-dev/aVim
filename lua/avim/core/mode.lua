-- Self-contained input ergonomics switcher (:AVimMode) between Vim and Mouse modes.
-- Decoupled from `avim.core.keymaps` so core mapping primitives stay stateless and zero-I/O.

local fs = require("avim.core.fs")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")

local M = {}

-- Track only keymaps created by this module so switching modes never overwrites or deletes user maps.
local owned_maps = {}
local explicit_relativenumber = false
local active_mode = "vim"
local MOUSE_AUGROUP = "avim_mouse_mode"

local function is_editable_file_buf(win, buf)
  if not (win and vim.api.nvim_win_is_valid(win) and buf and vim.api.nvim_buf_is_valid(buf)) then
    return false
  end
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return false
  end
  if vim.wo[win].diff then
    return false
  end
  if vim.bo[buf].buftype ~= "" or not vim.bo[buf].modifiable or vim.bo[buf].readonly then
    return false
  end
  local ft = vim.bo[buf].filetype
  if ft == "netrw" or ft == "avim-dashboard" or ft == "avim-help" then
    return false
  end
  return true
end

local function maybe_enter_insert(win, buf)
  if active_mode ~= "mouse" then
    return
  end
  win = win or vim.api.nvim_get_current_win()
  buf = buf or (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) or nil)
  if not is_editable_file_buf(win, buf) then
    return
  end
  if vim.api.nvim_get_mode().mode == "n" then
    pcall(vim.cmd, "startinsert")
  end
end

local function open_right_click_menu(source_mode)
  local mp = vim.fn.getmousepos()
  local opts = {
    mode = source_mode,
    row = type(mp) == "table" and mp.screenrow or 0,
    col = type(mp) == "table" and mp.screencol or 0,
  }
  if source_mode == "v" then
    local vmode = vim.fn.mode()
    local p1 = vim.fn.getpos("v")
    local p2 = vim.fn.getpos(".")
    local ok_reg, region = pcall(vim.fn.getregion, p1, p2, { type = vmode })
    if ok_reg and type(region) == "table" and #region > 0 then
      opts.selection = table.concat(region, "\n")
      opts.l1 = math.min(p1[2], p2[2])
      opts.l2 = math.max(p1[2], p2[2])
    end
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(esc, "nx", false)
  elseif source_mode == "i" then
    pcall(vim.cmd, "stopinsert")
  end
  vim.schedule(function()
    require("avim.ui.context_menu").open(opts)
  end)
end

local MOUSE_MAPS = {
  { mode = "n", lhs = "<C-s>", rhs = "<cmd>write<cr>", desc = "Save buffer (Mouse mode)" },
  { mode = "i", lhs = "<C-s>", rhs = "<cmd>write<cr>", desc = "Save buffer (Mouse mode)" },
  { mode = "v", lhs = "<C-s>", rhs = "<cmd>write<cr><esc>", desc = "Save buffer (Mouse mode)" },
  { mode = "n", lhs = "<C-z>", rhs = "u", desc = "Undo (Mouse mode)" },
  { mode = "i", lhs = "<C-z>", rhs = "<C-o>u", desc = "Undo (Mouse mode)" },
  { mode = "n", lhs = "<C-y>", rhs = "<C-r>", desc = "Redo (Mouse mode)" },
  { mode = "i", lhs = "<C-y>", rhs = "<C-o><C-r>", desc = "Redo (Mouse mode)" },
  { mode = "n", lhs = "<C-a>", rhs = "ggVG", desc = "Select all (Mouse mode)" },
  { mode = "i", lhs = "<C-a>", rhs = "<Esc>ggVG", desc = "Select all (Mouse mode)" },
  { mode = "v", lhs = "<C-c>", rhs = '"+y', desc = "Copy selection (Mouse mode)" },
  { mode = "v", lhs = "<C-x>", rhs = '"+d', desc = "Cut selection (Mouse mode)" },
  { mode = "i", lhs = "<C-v>", rhs = "<C-r><C-o>+", desc = "Paste from clipboard (Mouse mode)" },
  { mode = "v", lhs = "<BS>", rhs = '"_c', desc = "Delete selection and type (Mouse mode)" },
  { mode = "v", lhs = "<Del>", rhs = '"_c', desc = "Delete selection and type (Mouse mode)" },
  {
    mode = "n",
    lhs = "<RightMouse>",
    rhs = function() open_right_click_menu("n") end,
    desc = "Open clickable Leader Menu (Mouse mode)",
  },
  {
    mode = "i",
    lhs = "<RightMouse>",
    rhs = function() open_right_click_menu("i") end,
    desc = "Open clickable Leader Menu (Mouse mode)",
  },
  {
    mode = "v",
    lhs = "<RightMouse>",
    rhs = function() open_right_click_menu("v") end,
    desc = "Open clickable Leader Menu with selection actions (Mouse mode)",
  },
  {
    mode = "n",
    lhs = "<LeftRelease>",
    rhs = function()
      vim.schedule(function()
        maybe_enter_insert()
      end)
      return "<LeftRelease>"
    end,
    expr = true,
    desc = "Click editable file to type (Mouse mode)",
  },
}

local function map_key(m, lhs)
  return m .. ":" .. lhs
end

local function bind_owned(spec)
  local k = map_key(spec.mode, spec.lhs)
  if owned_maps[k] or not keymaps.has_keymap(spec.mode, spec.lhs) then
    vim.keymap.set(spec.mode, spec.lhs, spec.rhs, {
      desc = spec.desc,
      expr = spec.expr == true,
    })
    owned_maps[k] = true
  end
end

local function del_owned(spec)
  local k = map_key(spec.mode, spec.lhs)
  if owned_maps[k] then
    pcall(vim.keymap.del, spec.mode, spec.lhs)
    owned_maps[k] = nil
  end
end

local function set_mouse_autocmds(enabled)
  local group = vim.api.nvim_create_augroup(MOUSE_AUGROUP, { clear = true })
  if not enabled then
    return
  end
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      vim.schedule(function()
        maybe_enter_insert()
      end)
    end,
    desc = "Auto-enter Insert mode on editable file buffers in Mouse mode",
  })
end

---Return current active interaction mode ("vim" | "mouse").
---@return "vim"|"mouse"
function M.current()
  return active_mode
end

---Return whether the given (or current) window/buffer should auto-enter Insert mode in Mouse mode.
---@param win? integer
---@param buf? integer
---@return boolean
function M.should_auto_insert(win, buf)
  if active_mode ~= "mouse" then
    return false
  end
  win = win or vim.api.nvim_get_current_win()
  buf = buf or (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) or nil)
  return is_editable_file_buf(win, buf)
end

local function normalize_mode(val)
  if val == "vim" then
    return "vim"
  end
  if val == "mouse" or val == "assisted" then
    return "mouse"
  end
  return nil
end

local function mode_state_file()
  return platform.state_dir() .. "/mode.json"
end

local function mode_state_file_readonly()
  return platform.state_dir_path() .. "/mode.json"
end

---Read persisted interaction mode ("vim" | "mouse"), or nil if unset.
---@return "vim"|"mouse"|nil
function M.saved_mode()
  local file = mode_state_file_readonly()
  if vim.fn.filereadable(file) == 0 then
    return nil
  end
  local ok_r, lines = pcall(vim.fn.readfile, file)
  if not ok_r or not lines or #lines == 0 then
    return nil
  end
  local ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok_j and type(data) == "table" then
    return normalize_mode(data.mode)
  end
  return nil
end

---Apply and optionally persist interaction mode ("vim" | "mouse"; accepts "assisted" alias).
---@param mode "vim"|"mouse"|"assisted"
local function apply_relativenumber(enabled)
  vim.go.relativenumber = enabled
  local board = package.loaded["avim.ui.board"]
  local is_sb = type(board) == "table" and type(board.is_sidebar_ft) == "function" and board.is_sidebar_ft or nil
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == "" then
        local ft = vim.bo[b].filetype or ""
        if ft ~= "avim-dashboard" and not (is_sb and is_sb(ft)) then
          pcall(vim.api.nvim_set_option_value, "relativenumber", enabled, { scope = "local", win = w })
        end
      end
    end
  end
end

---@param opts? { persist?: boolean, silent?: boolean }
---@return boolean
function M.apply(mode, opts)
  opts = opts or {}
  local canonical = normalize_mode(mode)
  if not canonical then
    vim.notify("aVim mode: expected 'vim' or 'mouse'", vim.log.levels.WARN)
    return false
  end
  active_mode = canonical
  if canonical == "mouse" then
    if not explicit_relativenumber then
      apply_relativenumber(false)
    end
    for _, spec in ipairs(MOUSE_MAPS) do
      bind_owned(spec)
    end
    set_mouse_autocmds(true)
    vim.schedule(function()
      maybe_enter_insert()
    end)
  else
    set_mouse_autocmds(false)
    if not explicit_relativenumber then
      apply_relativenumber(true)
    end
    for _, spec in ipairs(MOUSE_MAPS) do
      del_owned(spec)
    end
  end
  if opts.persist ~= false then
    local ok_enc, enc = pcall(vim.json.encode, { mode = canonical, updated_at = os.time() })
    if ok_enc then
      fs.write_file_atomic(mode_state_file(), { enc })
    end
  end
  if not opts.silent then
    local label = canonical == "mouse"
        and "Mouse Mode (auto-Insert, Right-Click Leader Menu, Ctrl+S/Z/Y/C/V/A)"
      or "Vim Mode (modal editing, relative lines)"
    vim.notify("aVim mode: switched to " .. label, vim.log.levels.INFO)
  end
  return true
end

---Interactive picker to switch between Vim and Mouse modes (:AVimMode).
function M.pick()
  local cur = active_mode or M.saved_mode() or "vim"
  vim.ui.select({
    {
      id = "vim",
      label = "Vim Mode" .. (cur == "vim" and "  (active)" or "") .. " — Standard modal Vim, relative line numbers",
    },
    {
      id = "mouse",
      label = "Mouse Mode" .. (cur == "mouse" and "  (active)" or "") .. " — Direct typing, Right-Click Leader Menu, Ctrl+S/Z/C/V",
    },
  }, {
    prompt = "Select aVim Input Mode:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice then
      M.apply(choice.id, { persist = true })
    end
  end)
end

---Reset module tracking state (intended for tests).
function M._reset_for_test()
  active_mode = "vim"
  set_mouse_autocmds(false)
  for _, spec in ipairs(MOUSE_MAPS) do
    del_owned(spec)
  end
  owned_maps = {}
  explicit_relativenumber = false
end

---@param user_opts? { relativenumber?: boolean }
function M.setup(user_opts)
  user_opts = type(user_opts) == "table" and user_opts or {}
  explicit_relativenumber = user_opts.relativenumber ~= nil

  vim.api.nvim_create_user_command("AVimMode", function(cmd_opts)
    local arg = normalize_mode(vim.trim(cmd_opts.args or ""):lower())
    if arg then
      M.apply(arg, { persist = true })
    else
      M.pick()
    end
  end, {
    nargs = "?",
    complete = function() return { "vim", "mouse" } end,
    desc = "Switch between Vim and Mouse input mode",
  })

  local actions = require("avim.core.actions")
  actions.register({
    group = "Settings",
    key = ":AVimMode",
    desc = "Input mode",
    label = "Switch input mode (:AVimMode)",
    cmd = "AVimMode",
  })

  local saved = M.saved_mode()
  if saved == "mouse" then
    M.apply("mouse", { persist = false, silent = true })
  end
end

return M
