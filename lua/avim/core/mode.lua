-- Self-contained input ergonomics switcher (:AVimMode) between Vim and Mouse modes.
-- Decoupled from `avim.core.keymaps` so core mapping primitives stay stateless and zero-I/O.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")

local M = {}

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
---@param opts? { persist?: boolean, silent?: boolean }
---@return boolean
function M.apply(mode, opts)
  opts = opts or {}
  local canonical = normalize_mode(mode)
  if not canonical then
    vim.notify("aVim mode: expected 'vim' or 'mouse'", vim.log.levels.WARN)
    return false
  end
  if canonical == "mouse" then
    vim.opt.relativenumber = false
    vim.keymap.set({ "n", "i", "v" }, "<C-s>", "<cmd>write<cr><esc>", { desc = "Save buffer (Mouse mode)" })
    vim.keymap.set("n", "<C-z>", "u", { desc = "Undo (Mouse mode)" })
    vim.keymap.set("i", "<C-z>", "<C-o>u", { desc = "Undo (Mouse mode)" })
  else
    vim.opt.relativenumber = true
    for _, m in ipairs({ "n", "i", "v" }) do
      pcall(vim.keymap.del, m, "<C-s>")
    end
    pcall(vim.keymap.del, "n", "<C-z>")
    pcall(vim.keymap.del, "i", "<C-z>")
  end
  if opts.persist ~= false then
    local ok_enc, enc = pcall(vim.json.encode, { mode = canonical, updated_at = os.time() })
    if ok_enc then
      fs.write_file_atomic(mode_state_file(), { enc })
    end
  end
  if not opts.silent then
    local label = canonical == "mouse"
        and "Mouse Mode (Ctrl+S save, Ctrl+Z undo, absolute lines)"
      or "Vim Mode (modal editing, relative lines)"
    vim.notify("aVim mode: switched to " .. label, vim.log.levels.INFO)
  end
  return true
end

---Interactive picker to switch between Vim and Mouse modes (:AVimMode).
function M.pick()
  local cur = M.saved_mode() or "vim"
  vim.ui.select({
    {
      id = "vim",
      label = "Vim Mode" .. (cur == "vim" and "  (active)" or "") .. " — Standard modal Vim, relative line numbers",
    },
    {
      id = "mouse",
      label = "Mouse Mode" .. (cur == "mouse" and "  (active)" or "") .. " — Absolute lines, Ctrl+S save, Ctrl+Z undo",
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

---@param user_opts? { relativenumber?: boolean }
function M.setup(user_opts)
  user_opts = type(user_opts) == "table" and user_opts or {}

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
  actions.map("n", "<leader>um", "<cmd>AVimMode<cr>", {
    group = "Settings",
    desc = "Input mode (Vim / Mouse)",
    label = "Switch input mode (:AVimMode)",
    cmd = "AVimMode",
  })

  local saved = M.saved_mode()
  if saved == "mouse" and user_opts.relativenumber == nil then
    M.apply("mouse", { persist = false, silent = true })
  end
end

return M
