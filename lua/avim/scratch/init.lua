-- Dedicated persistent Scratchpad for aVim (`<leader>.` / `<M-n>` / `:AVimScratch`).
-- Capture sudden ideas, bugs, or follow-up prompts while an Agent is working without
-- interrupting the Agent or leaving aVim:
--   - Backed by a single persistent Neovim buffer (decoupled from Agents & Workflows)
--   - Opens as a floating card or switches seamlessly into a normal split window (`<C-w>m`)
--   - Closing only hides the window; content persists for the entire aVim session
--   - On exiting aVim with non-empty notes, asks: 1. Discard  2. Save as file  3. Send to workflow (wiki/sdd/audit)

local fs = require("avim.core.fs")
local icons = require("avim.ui.icons")
local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local scratch_buf = nil
local scratch_win = nil
local prev_win = nil
local preferred_mode = "float" -- "float" | "vsplit" | "split"
local exit_resolved = false
local wired = false
local config = {
  destinations = {
    { id = "wiki", label = "Wiki  — Knowledge vault (/wiki)" },
    { id = "sdd", label = "SDD   — Spec-Driven Collaborative Engineering (/sdd)" },
    { id = "audit", label = "Audit — Fresh-Context Blind Audit (/audit)" },
  },
  on_send = nil, -- fun(dest_id: string, text: string): boolean
  confirm = nil, -- fun(opts: table, cb: fun(choice: table|nil))
}

local function win_valid(w)
  return type(w) == "number" and vim.api.nvim_win_is_valid(w)
end

local function buf_valid(b)
  return type(b) == "number" and vim.api.nvim_buf_is_valid(b)
end

local function is_float_win(w)
  return win_valid(w) and vim.api.nvim_win_get_config(w).relative ~= ""
end

local function find_visible_win()
  if not buf_valid(scratch_buf) then
    return nil
  end
  if win_valid(scratch_win) and vim.api.nvim_win_get_buf(scratch_win) == scratch_buf then
    return scratch_win
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win_valid(w) and vim.api.nvim_win_get_buf(w) == scratch_buf then
      scratch_win = w
      return w
    end
  end
  return nil
end

---Get (or lazily create) the dedicated persistent Scratchpad buffer.
---@return integer bufnr
function M.get_buf()
  if buf_valid(scratch_buf) then
    return scratch_buf
  end
  local b = vim.api.nvim_create_buf(false, true)
  vim.bo[b].buftype = "nofile"
  vim.bo[b].bufhidden = "hide"
  vim.bo[b].buflisted = false
  vim.bo[b].swapfile = false
  vim.bo[b].modifiable = true
  vim.bo[b].filetype = "markdown"
  vim.b[b].avim_scratch = true
  pcall(vim.api.nvim_buf_set_name, b, "avim://scratchpad")

  local bopts = { buffer = b, silent = true, nowait = true }
  vim.keymap.set("n", "q", function() M.hide() end, vim.tbl_extend("force", bopts, { desc = "Hide Scratchpad (keep content)" }))
  vim.keymap.set("n", "<C-w>m", function() M.toggle_window_mode() end, vim.tbl_extend("force", bopts, { desc = "Toggle Scratchpad float / split window" }))
  vim.keymap.set("n", "<localleader>m", function() M.toggle_window_mode() end, vim.tbl_extend("force", bopts, { desc = "Toggle Scratchpad float / split window" }))
  vim.keymap.set("n", "<localleader>s", function() M.save_as_file() end, vim.tbl_extend("force", bopts, { desc = "Save Scratchpad as file" }))
  vim.keymap.set("n", "<localleader>w", function() M.send_to_workflow() end, vim.tbl_extend("force", bopts, { desc = "Send Scratchpad to workflow (wiki/sdd/audit)" }))
  vim.keymap.set("n", "<localleader>c", function() M.clear({ confirm = true }) end, vim.tbl_extend("force", bopts, { desc = "Clear Scratchpad" }))

  scratch_buf = b
  exit_resolved = false
  return b
end

---Return the raw text of the Scratchpad buffer.
---@return string
function M.content()
  if not buf_valid(scratch_buf) then
    return ""
  end
  local lines = vim.api.nvim_buf_get_lines(scratch_buf, 0, -1, false)
  return table.concat(lines, "\n")
end

---Return whether the Scratchpad currently holds any non-whitespace content.
---@return boolean
function M.has_content()
  if not buf_valid(scratch_buf) then
    return false
  end
  return vim.trim(M.content()) ~= ""
end

---Clear the Scratchpad buffer content.
---@param opts? { confirm?: boolean }
function M.clear(opts)
  opts = opts or {}
  if not buf_valid(scratch_buf) then
    return
  end
  local function do_clear()
    if buf_valid(scratch_buf) then
      vim.api.nvim_buf_set_lines(scratch_buf, 0, -1, false, { "" })
    end
  end
  if opts.confirm and M.has_content() and #vim.api.nvim_list_uis() > 0 then
    require("avim.ui.dialogs").confirm({
      title = "Clear Scratchpad",
      message = "Discard all notes currently in the Scratchpad?",
      choices = {
        { id = "clear", label = "Clear Scratchpad", key = "y", hl = "AVimBadgeError" },
        { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" },
      },
    }, function(choice)
      if choice and choice.id == "clear" then
        do_clear()
      end
    end)
    return
  end
  do_clear()
end

local function configure_win(win, is_float)
  local function lwo(k, v)
    pcall(vim.api.nvim_set_option_value, k, v, { scope = "local", win = win })
  end
  lwo("wrap", true)
  lwo("linebreak", true)
  lwo("breakindent", true)
  lwo("number", not is_float)
  lwo("relativenumber", false)
  lwo("signcolumn", "no")
  lwo("cursorline", true)
  if is_float then
    lwo("winhighlight", "Normal:NormalFloat,FloatBorder:AVimFloatBorderActive,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter")
  else
    lwo("winhighlight", "Normal:AVimDockNormal,NormalNC:AVimDockNormalNC,EndOfBuffer:AVimDockEndOfBuffer")
  end
end

---Hide the Scratchpad window without clearing its content.
---@return boolean closed
function M.hide()
  local w = find_visible_win()
  if not w then
    return false
  end
  pcall(vim.cmd, "stopinsert")
  if is_float_win(w) or #vim.api.nvim_tabpage_list_wins(0) > 1 then
    pcall(vim.api.nvim_win_close, w, true)
  else
    local dash = package.loaded["avim.ui.dashboard"]
    if type(dash) == "table" and type(dash.open) == "function" then
      dash.open()
    else
      pcall(vim.cmd, "enew")
    end
  end
  scratch_win = nil
  if win_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
  return true
end

---Open the Scratchpad in either `"float"` (default), `"vsplit"`, or `"split"` window mode.
---@param opts? { mode?: "float"|"vsplit"|"split" }
---@return integer win, integer buf
function M.open(opts)
  opts = opts or {}
  local mode = opts.mode or preferred_mode or "float"
  if mode ~= "float" and mode ~= "vsplit" and mode ~= "split" then
    mode = "float"
  end
  preferred_mode = mode

  local buf = M.get_buf()
  local existing = find_visible_win()
  local saved_cursor = nil
  if existing then
    local ok_c, cur = pcall(vim.api.nvim_win_get_cursor, existing)
    if ok_c then
      saved_cursor = cur
    end
    local cur_is_float = is_float_win(existing)
    if (mode == "float" and cur_is_float) or (mode ~= "float" and not cur_is_float) then
      vim.api.nvim_set_current_win(existing)
      return existing, buf
    end
    pcall(vim.api.nvim_win_close, existing, true)
    scratch_win = nil
  else
    local cur_w = vim.api.nvim_get_current_win()
    if win_valid(cur_w) and vim.api.nvim_win_get_buf(cur_w) ~= buf then
      prev_win = cur_w
    end
  end

  local win
  if mode == "float" then
    local cols = vim.o.columns
    local rows = vim.o.lines
    local width = math.max(48, math.min(92, math.floor(cols * 0.64)))
    local height = math.max(12, math.min(32, math.floor(rows * 0.62)))
    local row = math.max(1, math.floor((rows - height) / 2) - 1)
    local col = math.max(1, math.floor((cols - width) / 2))
    local glyph = icons.use_nerd() and "󱓧" or "✎"
    win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      row = row,
      col = col,
      width = width,
      height = height,
      style = "minimal",
      border = "solid",
      title = { { (" %s Scratchpad "):format(glyph), "AVimFloatTitle" } },
      title_pos = "center",
      footer = { { " ^Wm dock/float · \\s save · \\w workflow · q hide ", "AVimFloatFooter" } },
      footer_pos = "center",
      zindex = 82,
    })
    configure_win(win, true)
  elseif mode == "split" then
    local h = math.max(10, math.floor(vim.o.lines * 0.34))
    vim.cmd(("botright %dsplit"):format(h))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    configure_win(win, false)
  else
    local w = math.max(38, math.min(64, math.floor(vim.o.columns * 0.36)))
    vim.cmd(("botright vertical %dsplit"):format(w))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    configure_win(win, false)
  end

  scratch_win = win
  if saved_cursor then
    local max_l = vim.api.nvim_buf_line_count(buf)
    pcall(vim.api.nvim_win_set_cursor, win, { math.min(saved_cursor[1], max_l), saved_cursor[2] })
  end
  return win, buf
end

---Toggle Scratchpad visibility (works cleanly from Normal, Insert, or Terminal mode).
function M.toggle()
  local cur_mode = vim.api.nvim_get_mode().mode
  if cur_mode == "t" or cur_mode == "i" then
    pcall(vim.cmd, "stopinsert")
    vim.schedule(function()
      if find_visible_win() then
        M.hide()
      else
        M.open()
      end
    end)
    return
  end
  if find_visible_win() then
    M.hide()
  else
    M.open()
  end
end

---Switch an open Scratchpad between floating card and normal split window (preserving cursor & content).
function M.toggle_window_mode()
  local w = find_visible_win()
  if not w then
    M.open({ mode = preferred_mode })
    return
  end
  local next_mode = is_float_win(w) and "vsplit" or "float"
  M.open({ mode = next_mode })
end

---Default filename suggestion when saving Scratchpad notes to disk.
---@return string
function M.default_save_path()
  local root = project.root()
  local stamp = os.date("%Y%m%d-%H%M%S")
  return platform.normalize(root .. "/scratch-" .. stamp .. ".md")
end

---Save Scratchpad content to a file chosen by the user.
---@param on_done? fun(saved: boolean, path?: string)
---@param opts? { clear_after?: boolean }
function M.save_as_file(on_done, opts)
  opts = opts or {}
  if not M.has_content() then
    vim.notify("aVim Scratchpad: nothing to save", vim.log.levels.INFO)
    if type(on_done) == "function" then
      on_done(false)
    end
    return
  end
  local default_path = M.default_save_path()
  vim.ui.input({ prompt = "Save Scratchpad to file: ", default = default_path, completion = "file" }, function(input)
    local target = type(input) == "string" and vim.trim(input) or ""
    if target == "" then
      if type(on_done) == "function" then
        on_done(false)
      end
      return
    end
    local abs = platform.normalize(vim.fn.fnamemodify(target, ":p"))
    local parent = vim.fs.dirname(abs)
    if parent and vim.fn.isdirectory(parent) == 0 then
      vim.fn.mkdir(parent, "p")
    end
    local lines = vim.api.nvim_buf_get_lines(scratch_buf, 0, -1, false)
    local ok, err = fs.write_file_atomic(abs, lines)
    if not ok then
      vim.notify("aVim Scratchpad: failed to save — " .. tostring(err), vim.log.levels.ERROR)
      if type(on_done) == "function" then
        on_done(false)
      end
      return
    end
    vim.notify("aVim Scratchpad: saved to " .. abs, vim.log.levels.INFO)
    if opts.clear_after then
      M.clear()
    end
    if type(on_done) == "function" then
      on_done(true, abs)
    end
  end)
end

---Send Scratchpad content to a Workflow (`wiki` | `sdd` | `audit`), opening a picker if `wf_id` is omitted.
---@param wf_id? "wiki"|"sdd"|"audit"
---@param on_done? fun(sent: boolean, wf_id?: string)
function M.send_to_workflow(wf_id, on_done)
  if not M.has_content() then
    vim.notify("aVim Scratchpad: nothing to send", vim.log.levels.INFO)
    if type(on_done) == "function" then
      on_done(false)
    end
    return
  end

  local function dispatch(chosen_wf)
    local text = vim.trim(M.content())
    M.hide()
    local sent = false
    if type(config.on_send) == "function" then
      local ok_s, res = pcall(config.on_send, chosen_wf, text)
      sent = ok_s and res == true
    else
      local ok_wf, wf_mod = pcall(require, "avim.workflow")
      if ok_wf and type(wf_mod) == "table" and type(wf_mod.open_workflow) == "function" then
        local bufnr = wf_mod.open_workflow(chosen_wf, { args = text })
        sent = bufnr ~= nil
      else
        local ok_ag, ag = pcall(require, "avim.agent")
        if ok_ag and type(ag.send_or_open) == "function" then
          local prefix = "/" .. tostring(chosen_wf) .. " "
          ag.send_or_open(prefix .. text, { submit = false, focus = true })
          sent = true
        end
      end
    end
    if sent then
      M.clear()
      vim.notify(("aVim Scratchpad: sent notes to %s workflow"):format(tostring(chosen_wf):upper()), vim.log.levels.INFO)
    end
    if type(on_done) == "function" then
      on_done(sent, chosen_wf)
    end
  end

  if type(wf_id) == "string" and wf_id ~= "" then
    for _, dest in ipairs(config.destinations) do
      if dest.id == wf_id then
        dispatch(wf_id)
        return
      end
    end
  end

  vim.ui.select(config.destinations, {
    prompt = "Send Scratchpad to Workflow:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice and choice.id then
      dispatch(choice.id)
    elseif type(on_done) == "function" then
      on_done(false)
    end
  end)
end

local function preview_summary()
  local lines = vim.api.nvim_buf_get_lines(scratch_buf, 0, -1, false)
  local non_empty = 0
  local first_line = ""
  for _, l in ipairs(lines) do
    local t = vim.trim(l)
    if t ~= "" then
      non_empty = non_empty + 1
      if first_line == "" then
        first_line = t
      end
    end
  end
  if #first_line > 44 then
    first_line = first_line:sub(1, 41) .. "..."
  end
  return ("Scratchpad has %d non-empty line(s): %q"):format(non_empty, first_line)
end

---Interactive exit gate called before quitting aVim when Scratchpad is non-empty.
---Offers: 1. Discard  2. Save as file  3. Send to workflow (wiki/sdd/audit)  4. Cancel.
---@param on_continue_quit fun()
function M.prompt_exit(on_continue_quit)
  if not M.has_content() or exit_resolved then
    if type(on_continue_quit) == "function" then
      on_continue_quit()
    end
    return
  end
  if #vim.api.nvim_list_uis() == 0 then
    if type(on_continue_quit) == "function" then
      on_continue_quit()
    end
    return
  end

  local confirm_fn = type(config.confirm) == "function"
      and config.confirm
    or require("avim.ui.dialogs").confirm
  confirm_fn({
    title = "Scratchpad Has Unsaved Notes",
    message = preview_summary(),
    choices = {
      { id = "discard", label = "Discard & Quit", key = "1", hl = "AVimBadgeError" },
      { id = "save", label = "Save as file & Quit", key = "2", hl = "AVimBadgeActive" },
      { id = "workflow", label = "Send to workflow (wiki / sdd / audit)", key = "3", hl = "AVimBrandTeal" },
      { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" },
    },
  }, function(choice)
    if not choice or choice.id == "cancel" then
      return
    end
    if choice.id == "discard" then
      exit_resolved = true
      M.clear()
      if type(on_continue_quit) == "function" then
        on_continue_quit()
      end
    elseif choice.id == "save" then
      M.save_as_file(function(saved)
        if saved then
          exit_resolved = true
          if type(on_continue_quit) == "function" then
            on_continue_quit()
          end
        end
      end, { clear_after = true })
    elseif choice.id == "workflow" then
      M.send_to_workflow(nil)
    end
  end)
end

---Reset internal scratchpad state (for tests).
function M._reset_for_test()
  M.hide()
  if buf_valid(scratch_buf) then
    pcall(vim.api.nvim_buf_delete, scratch_buf, { force = true })
  end
  scratch_buf = nil
  scratch_win = nil
  prev_win = nil
  preferred_mode = "float"
  exit_resolved = false
end

---@param opts? { destinations?: { id: string, label: string }[], on_send?: fun(id: string, text: string): boolean, confirm?: fun(opts: table, cb: fun(choice: table|nil)) }
function M.setup(opts)
  if type(opts) == "table" then
    if type(opts.destinations) == "table" and #opts.destinations > 0 then
      config.destinations = opts.destinations
    end
    if type(opts.on_send) == "function" then
      config.on_send = opts.on_send
    end
    if type(opts.confirm) == "function" then
      config.confirm = opts.confirm
    end
  end
  vim.api.nvim_create_user_command("AVimScratch", function(cmd_opts)
    local arg = vim.trim(cmd_opts.args or ""):lower()
    if arg == "" or arg == "toggle" then
      M.toggle()
    elseif arg == "float" or arg == "split" or arg == "vsplit" then
      M.open({ mode = arg })
    elseif arg == "hide" then
      M.hide()
    elseif arg == "save" then
      M.save_as_file()
    elseif arg == "send" then
      M.send_to_workflow()
    elseif arg == "wiki" or arg == "sdd" or arg == "audit" then
      M.send_to_workflow(arg)
    elseif arg == "clear" then
      M.clear({ confirm = true })
    else
      vim.notify("aVim Scratchpad: unknown action '" .. arg .. "'", vim.log.levels.WARN)
    end
  end, {
    nargs = "?",
    complete = function()
      return { "toggle", "float", "vsplit", "split", "hide", "save", "send", "wiki", "sdd", "audit", "clear" }
    end,
    desc = "Toggle or manage the persistent aVim Scratchpad",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>.", M.toggle, {
    group = "Editor & System",
    module = "scratch",
    key = "<leader>. / <M-n>",
    desc = "Scratchpad",
    label = "Toggle persistent Scratchpad (<C-w>m dock/float)",
    cmd = "AVimScratch",
  })
  keymaps.map_default({ "n", "i", "t" }, "<M-n>", M.toggle, { desc = "Toggle Scratchpad" })

  if not wired then
    wired = true
    local group = vim.api.nvim_create_augroup("avim_scratch_exit_guard", { clear = true })
    vim.api.nvim_create_autocmd("QuitPre", {
      group = group,
      callback = function()
        if #vim.api.nvim_list_uis() == 0 or exit_resolved or not M.has_content() then
          return
        end
        -- Only guard when closing the very last normal window (exiting aVim via :q)
        local total_real = 0
        for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
          for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tp)) do
            if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
              total_real = total_real + 1
            end
          end
        end
        local last_cmd = vim.trim(vim.fn.histget(":", -1) or "")
        if last_cmd:find("!", 1, true) then
          return
        end
        if total_real > 1 and not last_cmd:match("^qa") then
          return
        end

        -- Abort raw `:q` cleanly via a transient split and present aVim's floating exit card.
        pcall(vim.cmd, "split")
        vim.schedule(function()
          M.prompt_exit(function()
            require("avim.core.keymaps").quit_avim({ from_scratch = true })
          end)
        end)
      end,
      desc = "Prompt before exiting aVim when Scratchpad has unsaved notes",
    })
  end
end

return M
