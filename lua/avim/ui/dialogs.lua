-- Centered floating dialogs (`vim.ui.select`, `vim.ui.input`, and Yes/No confirm) for aVim.
-- Keeps confirmation and choice prompts visible in the center of the editor instead of the
-- bottom statusline/cmdheight=0 bar, harmonized with the active colorscheme (`AVimBorder`/`AVimTitle`).

local board = require("avim.ui.board")

local M = {}

local orig_select = vim.ui.select
local orig_input = vim.ui.input
local installed = false

local function clean_title(prompt, fallback)
  local s = vim.trim(tostring(prompt or ""))
  s = s:gsub("[%s:%-]+$", "")
  s = s:gsub("%s*%(?[yY]/[nN]%)?$", "")
  s = s:gsub("%s*%[[yY]/[nN]%]$", "")
  s = vim.trim(s)
  if s == "" then
    s = fallback or "Select"
  end
  return " " .. s .. " "
end

local function is_yes_no_prompt(prompt)
  if type(prompt) ~= "string" then
    return false
  end
  local low = vim.trim(prompt):lower()
  return low:match("y/n%s*:?$") ~= nil
    or low:match("%(y/n%)%s*:?$") ~= nil
    or low:match("%[y/n%]%s*:?$") ~= nil
end

local function safe_close(win, prev_win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if prev_win and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
end

local function open_dialog_win(buf, opts)
  local max_w = math.max(24, vim.o.columns - 6)
  local max_h = math.max(3, vim.o.lines - 6)
  local width = math.min(max_w, math.max(opts.min_width or 36, opts.width or 48))
  local height = math.min(max_h, math.max(1, opts.height or 5))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(1, math.floor((vim.o.columns - width) / 2))

  local win_cfg = {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "solid",
    title = opts.title,
    title_pos = "center",
    zindex = opts.zindex or 80,
  }
  if opts.footer then
    win_cfg.footer = opts.footer
    win_cfg.footer_pos = "center"
  end

  local win = vim.api.nvim_open_win(buf, true, win_cfg)
  vim.wo[win].cursorline = opts.cursorline ~= false
  vim.wo[win].wrap = opts.wrap == true
  vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter"
  return win
end

---Open a centered floating confirmation dialog with crisp choices and instant shortcut keys.
---@param opts { title?: string, message?: string, choices?: { id: string, label: string, key?: string, hl?: string }[] }
---@param on_choice fun(choice: table|nil)
---@return integer win, integer buf
function M.confirm(opts, on_choice)
  opts = opts or {}
  local prev_win = vim.api.nvim_get_current_win()
  local choices = opts.choices or {
    { id = "yes", label = "Yes", key = "y", hl = "AVimBadgeActive" },
    { id = "no", label = "No", key = "n", hl = "AVimMuted" },
  }

  local buf = board.create_scratch("avim-dialog")
  local ns = vim.api.nvim_create_namespace("avim_dialog_confirm")
  local settled = false
  local sel_idx = 1
  local choice_rows = {}
  local win = nil

  local msg_lines = {}
  if type(opts.message) == "string" and vim.trim(opts.message) ~= "" then
    for line in (opts.message:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do
      msg_lines[#msg_lines + 1] = line
    end
  end

  local max_line_w = vim.fn.strdisplaywidth(opts.title or "Confirm") + 6
  for _, l in ipairs(msg_lines) do
    max_line_w = math.max(max_line_w, vim.fn.strdisplaywidth(l) + 6)
  end
  for _, c in ipairs(choices) do
    max_line_w = math.max(max_line_w, vim.fn.strdisplaywidth(c.label) + 12)
  end

  local total_h = 2 + (#msg_lines > 0 and (#msg_lines + 1) or 0) + #choices

  local function finish(choice)
    if settled then
      return
    end
    settled = true
    safe_close(win, prev_win)
    if type(on_choice) == "function" then
      on_choice(choice)
    end
  end

  local function render()
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local lines = { "" }
    local spans_by_row = {}
    choice_rows = {}

    if #msg_lines > 0 then
      for _, ml in ipairs(msg_lines) do
        local l, sp = board.build_row({ { "   " }, { ml, "AVimLabel" }, { "   " } })
        lines[#lines + 1] = l
        spans_by_row[#lines] = sp
      end
      lines[#lines + 1] = ""
    end

    for i, c in ipairs(choices) do
      local active = (i == sel_idx)
      local ptr = active and "▸" or " "
      local key_hint = c.key and ("[" .. c.key .. "]") or tostring(i)
      local l, sp = board.build_row({
        { "   " },
        { ptr .. " ", active and "AVimTitle" or "AVimMuted" },
        { key_hint, active and "AVimKey" or "AVimMuted", 4 },
        { " " },
        { c.label, active and (c.hl or "AVimTitle") or "AVimLabel" },
        { "   " },
      })
      lines[#lines + 1] = l
      spans_by_row[#lines] = sp
      choice_rows[i] = #lines
    end
    lines[#lines + 1] = ""

    board.render(buf, ns, lines, spans_by_row)
    if win and vim.api.nvim_win_is_valid(win) and choice_rows[sel_idx] then
      pcall(vim.api.nvim_win_set_cursor, win, { choice_rows[sel_idx], 3 })
    end
  end

  win = open_dialog_win(buf, {
    title = clean_title(opts.title, "Confirm"),
    footer = " ↵ confirm · q/esc cancel ",
    width = math.min(72, math.max(44, max_line_w + 6)),
    height = total_h,
    zindex = 85,
  })
  render()

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function step(delta)
    sel_idx = ((sel_idx - 1 + delta) % #choices) + 1
    render()
  end
  vim.keymap.set("n", "j", function() step(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() step(1) end, bopts)
  vim.keymap.set("n", "l", function() step(1) end, bopts)
  vim.keymap.set("n", "<Tab>", function() step(1) end, bopts)
  vim.keymap.set("n", "k", function() step(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() step(-1) end, bopts)
  vim.keymap.set("n", "h", function() step(-1) end, bopts)
  vim.keymap.set("n", "<S-Tab>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<CR>", function() finish(choices[sel_idx]) end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    for i, r in ipairs(choice_rows) do
      if r == row then
        finish(choices[i])
        return
      end
    end
  end, bopts)
  vim.keymap.set("n", "<Esc>", function() finish(nil) end, bopts)
  vim.keymap.set("n", "q", function() finish(nil) end, bopts)

  for i, c in ipairs(choices) do
    if i <= 9 then
      vim.keymap.set("n", tostring(i), function() finish(c) end, bopts)
    end
    if type(c.key) == "string" and #c.key == 1 then
      local low = c.key:lower()
      if low ~= "j" and low ~= "k" then
        vim.keymap.set("n", low, function() finish(c) end, bopts)
        vim.keymap.set("n", c.key:upper(), function() finish(c) end, bopts)
      end
    end
  end

  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    callback = function()
      if settled or not (win and vim.api.nvim_win_is_valid(win)) then
        return
      end
      local row = vim.api.nvim_win_get_cursor(win)[1]
      for i, r in ipairs(choice_rows) do
        if r == row and sel_idx ~= i then
          sel_idx = i
          render()
          return
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if not settled then
        settled = true
        if type(on_choice) == "function" then
          vim.schedule(function()
            on_choice(nil)
          end)
        end
      end
    end,
  })

  return win, buf
end

---Centered floating replacement for `vim.ui.select`.
---@param items any[]
---@param opts? { prompt?: string, format_item?: fun(item: any): string, kind?: string }
---@param on_choice fun(item: any, idx: integer|nil)
---@return integer|nil win, integer|nil buf
function M.select(items, opts, on_choice)
  opts = opts or {}
  items = type(items) == "table" and items or {}
  if #items == 0 then
    if type(on_choice) == "function" then
      on_choice(nil, nil)
    end
    return nil, nil
  end

  local prev_win = vim.api.nvim_get_current_win()
  local fmt = type(opts.format_item) == "function" and opts.format_item or tostring
  local labels = {}
  local max_w = vim.fn.strdisplaywidth(opts.prompt or "Select") + 6
  for i, item in ipairs(items) do
    local ok_f, txt = pcall(fmt, item)
    local label = ok_f and tostring(txt or "") or tostring(item)
    labels[i] = label
    max_w = math.max(max_w, vim.fn.strdisplaywidth(label) + 10)
  end

  local buf = board.create_scratch("avim-select")
  local ns = vim.api.nvim_create_namespace("avim_dialog_select")
  local settled = false
  local sel_idx = 1
  local win = nil

  local function finish(idx)
    if settled then
      return
    end
    settled = true
    safe_close(win, prev_win)
    if type(on_choice) == "function" then
      if idx and items[idx] ~= nil then
        on_choice(items[idx], idx)
      else
        on_choice(nil, nil)
      end
    end
  end

  local function render()
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local lines = { "" }
    local spans_by_row = {}
    for i, label in ipairs(labels) do
      local active = (i == sel_idx)
      local ptr = active and "▸" or " "
      local num = i <= 9 and tostring(i) or "·"
      local l, sp = board.build_row({
        { "   " },
        { ptr .. " ", active and "AVimTitle" or "AVimMuted" },
        { num .. " ", active and "AVimKey" or "AVimMuted" },
        { label, active and "AVimTitle" or "AVimLabel" },
        { "   " },
      })
      lines[#lines + 1] = l
      spans_by_row[#lines] = sp
    end
    lines[#lines + 1] = ""
    board.render(buf, ns, lines, spans_by_row)
    if win and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_set_cursor, win, { sel_idx + 1, 3 })
    end
  end

  local height = math.min(math.max(4, #items + 2), math.max(6, math.floor(vim.o.lines * 0.6)))
  win = open_dialog_win(buf, {
    title = clean_title(opts.prompt, "Select"),
    footer = " j/k · ↵ select · q/esc close ",
    width = math.min(78, math.max(42, max_w + 4)),
    height = height,
    zindex = 80,
  })
  render()

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function step(delta)
    sel_idx = ((sel_idx - 1 + delta) % #items) + 1
    render()
  end
  vim.keymap.set("n", "j", function() step(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() step(1) end, bopts)
  vim.keymap.set("n", "k", function() step(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<CR>", function() finish(sel_idx) end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local idx = row - 1
    if idx >= 1 and idx <= #items then
      finish(idx)
    end
  end, bopts)
  vim.keymap.set("n", "<Esc>", function() finish(nil) end, bopts)
  vim.keymap.set("n", "q", function() finish(nil) end, bopts)

  for i = 1, math.min(9, #items) do
    vim.keymap.set("n", tostring(i), function() finish(i) end, bopts)
  end

  -- Quick y/n shortcuts when a 2-option picker represents an affirmative/negative confirmation
  if #items == 2 then
    local low1 = labels[1]:lower()
    local low2 = labels[2]:lower()
    local yes_idx, no_idx
    if low1:match("^cancel") or low1:match("^no") or low1:match("^keep") then
      no_idx, yes_idx = 1, 2
    elseif low2:match("^cancel") or low2:match("^no") or low2:match("^keep") then
      yes_idx, no_idx = 1, 2
    end
    if yes_idx and no_idx then
      vim.keymap.set("n", "y", function() finish(yes_idx) end, bopts)
      vim.keymap.set("n", "Y", function() finish(yes_idx) end, bopts)
      vim.keymap.set("n", "n", function() finish(no_idx) end, bopts)
      vim.keymap.set("n", "N", function() finish(no_idx) end, bopts)
    end
  end

  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    callback = function()
      if settled or not (win and vim.api.nvim_win_is_valid(win)) then
        return
      end
      local idx = vim.api.nvim_win_get_cursor(win)[1] - 1
      if idx >= 1 and idx <= #items and sel_idx ~= idx then
        sel_idx = idx
        render()
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if not settled then
        settled = true
        if type(on_choice) == "function" then
          vim.schedule(function()
            on_choice(nil, nil)
          end)
        end
      end
    end,
  })

  return win, buf
end

---Centered floating replacement for `vim.ui.input`.
---Automatically upgrades `y/n` prompts (such as nvim-tree delete/trash) into a centered Yes/No card.
---@param opts? { prompt?: string, default?: string, completion?: string }
---@param on_confirm fun(input: string|nil)
---@return integer win, integer buf
function M.input(opts, on_confirm)
  opts = opts or {}
  if is_yes_no_prompt(opts.prompt) then
    return M.confirm({
      title = "Confirm",
      message = vim.trim(clean_title(opts.prompt, "Confirm")),
      choices = {
        { id = "y", label = "Yes", key = "y", hl = "AVimBadgeActive" },
        { id = "n", label = "No", key = "n", hl = "AVimMuted" },
      },
    }, function(choice)
      if type(on_confirm) == "function" then
        on_confirm(choice and choice.id or nil)
      end
    end)
  end

  local prev_win = vim.api.nvim_get_current_win()
  local buf = board.create_scratch("avim-input")
  vim.bo[buf].modifiable = true
  local default_val = type(opts.default) == "string" and opts.default or ""
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default_val })

  local settled = false
  local win = open_dialog_win(buf, {
    title = clean_title(opts.prompt, "Input"),
    footer = " ↵ confirm · esc cancel ",
    width = math.min(72, math.max(44, vim.fn.strdisplaywidth(opts.prompt or "") + 16, vim.fn.strdisplaywidth(default_val) + 12)),
    height = 1,
    cursorline = false,
    zindex = 80,
  })

  local function finish(val)
    if settled then
      return
    end
    settled = true
    pcall(vim.cmd, "stopinsert")
    safe_close(win, prev_win)
    if type(on_confirm) == "function" then
      on_confirm(val)
    end
  end

  local function submit()
    local line = vim.api.nvim_buf_is_valid(buf) and (vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "") or ""
    finish(line)
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<CR>", submit, bopts)
  vim.keymap.set({ "i", "n" }, "<Esc>", function() finish(nil) end, bopts)
  vim.keymap.set({ "i", "n" }, "<C-c>", function() finish(nil) end, bopts)
  vim.keymap.set("n", "q", function() finish(nil) end, bopts)

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if not settled then
        settled = true
        if type(on_confirm) == "function" then
          vim.schedule(function()
            on_confirm(nil)
          end)
        end
      end
    end,
  })

  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert!")
  end

  return win, buf
end

function M.setup()
  if installed then
    return
  end
  installed = true
  vim.ui.select = function(items, opts, on_choice)
    if #vim.api.nvim_list_uis() == 0 then
      return orig_select(items, opts, on_choice)
    end
    return M.select(items, opts, on_choice)
  end
  vim.ui.input = function(opts, on_confirm)
    if #vim.api.nvim_list_uis() == 0 then
      return orig_input(opts, on_confirm)
    end
    return M.input(opts, on_confirm)
  end
end

return M
