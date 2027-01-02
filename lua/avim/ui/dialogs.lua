-- Centered floating confirmation card (`M.confirm`) and `snacks.nvim`-backed `vim.ui.select` / `vim.ui.input`.
-- Delegates general selection and completion-aware text input to `snacks.picker.select` and `snacks.input`,
-- while keeping a crisp single-key (`y`/`d`/`n`) centered confirmation card for Quit, Unsaved Changes,
-- and `y/N` prompts (falling back cleanly to stock Neovim UI when offline or headless).

local board = require("avim.ui.board")

local M = {}

local orig_select = vim.ui.select
local orig_input = vim.ui.input
local installed = false
local saved_guicursor = nil
local cursor_hide_depth = 0
local cursor_leave_wired = false

local function ensure_cursor_leave_guard()
  if cursor_leave_wired then
    return
  end
  cursor_leave_wired = true
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("avim_dialogs_cursor_leave", { clear = true }),
    once = true,
    callback = function()
      if saved_guicursor ~= nil then
        pcall(function() vim.o.guicursor = saved_guicursor end)
        saved_guicursor = nil
        cursor_hide_depth = 0
      end
    end,
  })
end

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
  local width = math.min(max_w, math.max(opts.min_width or 36, opts.width or 44))
  local height = math.min(max_h, math.max(1, opts.height or 5))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(1, math.floor((vim.o.columns - width) / 2))

  local border = board.float_border()
  local win_cfg = {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = border,
    title = opts.title,
    title_pos = "center",
    zindex = opts.zindex or 80,
  }
  if opts.footer then
    win_cfg.footer = opts.footer
    win_cfg.footer_pos = "center"
  end

  local win = vim.api.nvim_open_win(buf, true, win_cfg)
  vim.wo[win].cursorline = opts.cursorline == true
  vim.wo[win].wrap = opts.wrap == true
  vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter"
  return win
end

local function choice_hls(choice)
  if choice.hl == "AVimBadgeError" then
    return "AVimDialogBtnSelDanger"
  elseif choice.hl == "AVimBadgeActive" then
    return "AVimDialogBtnSelOk"
  end
  return "AVimDialogBtnSel"
end

local function format_choice_parts(choice, idx)
  local key_char = (type(choice.key) == "string" and choice.key ~= "") and choice.key:upper() or tostring(idx)
  local lbl = tostring(choice.label or "")
  return key_char, lbl
end

---Open a light, airy centered floating confirmation card with crisp shortcut keys.
---@param opts { title?: string, message?: string, default_id?: string, choices?: { id: string, label: string, key?: string, hl?: string }[] }
---@param on_choice fun(choice: table|nil)
---@return integer win, integer buf
function M.confirm(opts, on_choice)
  opts = opts or {}
  local choices = opts.choices or {
    { id = "yes", label = "Yes", key = "y", hl = "AVimBadgeActive" },
    { id = "no", label = "No", key = "n", hl = "AVimMuted" },
  }

  -- Respect `modules.dialogs = false` centrally so every caller gets a clean `vim.ui.select` fallback.
  local ok_avim, avim = pcall(require, "avim")
  if ok_avim and type(avim) == "table" and type(avim.is_enabled) == "function" and not avim.is_enabled("dialogs") then
    local prompt = clean_title(opts.title, "Confirm")
    if type(opts.message) == "string" and vim.trim(opts.message) ~= "" then
      prompt = prompt .. " — " .. vim.trim(opts.message):gsub("\n+", " ")
    end
    vim.ui.select(choices, {
      prompt = prompt .. ":",
      format_item = function(item)
        return tostring(item.label or item.id or "")
      end,
    }, function(chosen)
      if type(on_choice) == "function" then
        on_choice(chosen)
      end
    end)
    return nil, nil
  end

  local prev_win = vim.api.nvim_get_current_win()

  local buf = board.create_scratch("avim-dialog")
  local ns = vim.api.nvim_create_namespace("avim_dialog_confirm")
  local settled = false
  local sel_idx = 1
  if type(opts.default_id) == "string" and opts.default_id ~= "" then
    for i, c in ipairs(choices) do
      if c.id == opts.default_id then
        sel_idx = i
        break
      end
    end
  end
  local choice_hits = {} -- list of { idx, row, start_col, end_col }
  local win = nil
  local cursor_hidden = false

  local function restore_cursor()
    if not cursor_hidden then
      return
    end
    cursor_hidden = false
    cursor_hide_depth = math.max(0, cursor_hide_depth - 1)
    if cursor_hide_depth == 0 and saved_guicursor ~= nil then
      local orig = saved_guicursor
      saved_guicursor = nil
      pcall(function() vim.o.guicursor = orig end)
    end
  end

  local function hide_cursor()
    if #vim.api.nvim_list_uis() > 0 and not cursor_hidden then
      ensure_cursor_leave_guard()
      cursor_hidden = true
      if cursor_hide_depth == 0 then
        saved_guicursor = vim.o.guicursor
        pcall(function() vim.o.guicursor = "a:ver1-AVimDialogCursor" end)
      end
      cursor_hide_depth = cursor_hide_depth + 1
    end
  end

  local raw_msg_lines = {}
  if type(opts.message) == "string" and vim.trim(opts.message) ~= "" then
    for line in (opts.message:gsub("\r\n", "\n") .. "\n"):gmatch("([^\n]*)\n") do
      raw_msg_lines[#raw_msg_lines + 1] = line
    end
  end

  local btn_gap = 3
  local horiz_btns_w = 0
  local max_btn_w = 0
  for i, c in ipairs(choices) do
    local key_char, lbl = format_choice_parts(c, i)
    local bw = vim.fn.strdisplaywidth("  " .. key_char .. "  " .. lbl .. "  ")
    max_btn_w = math.max(max_btn_w, bw)
    horiz_btns_w = horiz_btns_w + bw + (i > 1 and btn_gap or 0)
  end

  local max_avail_w = math.max(24, vim.o.columns - 6)
  local horizontal = (#choices <= 3) and (horiz_btns_w <= math.min(54, max_avail_w - 6))
  local footer_txt = " ↵ confirm · ⎋ cancel "
  local content_w = math.max(
    vim.fn.strdisplaywidth(opts.title or "Confirm") + 8,
    vim.fn.strdisplaywidth(footer_txt) + 6,
    horizontal and (horiz_btns_w + 6) or (max_btn_w + 8)
  )
  for _, l in ipairs(raw_msg_lines) do
    content_w = math.max(content_w, vim.fn.strdisplaywidth(l) + 8)
  end

  local win_w = math.min(max_avail_w, math.min(62, math.max(36, content_w)))
  local max_msg_w = math.max(20, win_w - 4)
  local msg_lines = {}
  for _, line in ipairs(raw_msg_lines) do
    if vim.fn.strdisplaywidth(line) <= max_msg_w then
      msg_lines[#msg_lines + 1] = line
    else
      local cur = ""
      local cur_w = 0
      local n = vim.fn.strchars(line)
      for idx = 0, n - 1 do
        local ch = vim.fn.strcharpart(line, idx, 1)
        local cw = vim.fn.strdisplaywidth(ch)
        if cur_w + cw > max_msg_w and cur ~= "" then
          msg_lines[#msg_lines + 1] = cur
          cur = (ch == " ") and "" or ch
          cur_w = (ch == " ") and 0 or cw
        else
          cur = cur .. ch
          cur_w = cur_w + cw
        end
      end
      if cur ~= "" then
        msg_lines[#msg_lines + 1] = cur
      end
    end
  end
  local choice_block_h = horizontal and 1 or math.max(1, #choices * 2 - 1)
  local total_h = 2 + (#msg_lines > 0 and (#msg_lines + 1) or 0) + choice_block_h

  local function finish(choice)
    if settled then
      return
    end
    settled = true
    restore_cursor()
    safe_close(win, prev_win)
    if type(on_choice) == "function" then
      on_choice(choice)
    end
  end

  local function render()
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local w = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_width(win) or win_w
    local lines = { "" }
    local spans_by_row = {}
    choice_hits = {}

    if #msg_lines > 0 then
      for _, ml in ipairs(msg_lines) do
        local mw = vim.fn.strdisplaywidth(ml)
        local left_pad = math.max(2, math.floor((w - mw) / 2))
        local l, sp = board.build_row({
          { string.rep(" ", left_pad) },
          { ml, "AVimLabel" },
        })
        lines[#lines + 1] = l
        spans_by_row[#lines] = sp
      end
      lines[#lines + 1] = ""
    end

    if horizontal then
      local left_pad = math.max(2, math.floor((w - horiz_btns_w) / 2))
      local segs = { { string.rep(" ", left_pad) } }
      local byte_pos = left_pad
      local row_idx = #lines + 1

      for i, c in ipairs(choices) do
        if i > 1 then
          segs[#segs + 1] = { string.rep(" ", btn_gap) }
          byte_pos = byte_pos + btn_gap
        end
        local active = (i == sel_idx)
        local sel_hl = choice_hls(c)
        local key_char, lbl = format_choice_parts(c, i)
        local start_col = byte_pos
        local txt = "  " .. key_char .. "  " .. lbl .. "  "
        segs[#segs + 1] = { txt, active and sel_hl or "AVimMuted" }
        byte_pos = byte_pos + #txt
        choice_hits[i] = {
          idx = i,
          row = row_idx,
          start_col = start_col,
          end_col = byte_pos - 1,
        }
      end

      local l, sp = board.build_row(segs)
      lines[#lines + 1] = l
      spans_by_row[#lines] = sp
    else
      local left_pad = math.max(2, math.floor((w - max_btn_w) / 2))
      for i, c in ipairs(choices) do
        if i > 1 then
          lines[#lines + 1] = ""
        end
        local active = (i == sel_idx)
        local sel_hl = choice_hls(c)
        local key_char, lbl = format_choice_parts(c, i)
        local row_idx = #lines + 1
        local inner = "  " .. key_char .. "  " .. lbl .. "  "
        local trail = string.rep(" ", math.max(0, max_btn_w - vim.fn.strdisplaywidth(inner)))
        local segs = {
          { string.rep(" ", left_pad) },
          { inner .. trail, active and sel_hl or "AVimMuted" },
        }
        local l, sp = board.build_row(segs)
        lines[#lines + 1] = l
        spans_by_row[#lines] = sp
        choice_hits[i] = {
          idx = i,
          row = row_idx,
          start_col = left_pad,
          end_col = left_pad + #inner + #trail - 1,
        }
      end
    end

    lines[#lines + 1] = ""
    board.render(buf, ns, lines, spans_by_row)
    if win and vim.api.nvim_win_is_valid(win) then
      -- Park cursor on the empty bottom-left margin so no terminal cursor block overlaps the Y/N button pill.
      pcall(vim.api.nvim_win_set_cursor, win, { #lines, 0 })
    end
  end

  local function find_hit_at(row, col)
    for _, hit in ipairs(choice_hits) do
      if hit.row == row and (not horizontal or (col >= hit.start_col and col <= hit.end_col)) then
        return hit.idx
      end
    end
    return nil
  end

  win = open_dialog_win(buf, {
    title = clean_title(opts.title, "Confirm"),
    footer = footer_txt,
    width = win_w,
    height = total_h,
    cursorline = false,
    zindex = 85,
  })
  hide_cursor()
  render()

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function step(delta)
    sel_idx = ((sel_idx - 1 + delta) % #choices) + 1
    render()
  end
  vim.keymap.set("n", "j", function() step(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() step(1) end, bopts)
  vim.keymap.set("n", "<C-j>", function() step(1) end, bopts)
  vim.keymap.set("n", "l", function() step(1) end, bopts)
  vim.keymap.set("n", "<Right>", function() step(1) end, bopts)
  vim.keymap.set("n", "<C-l>", function() step(1) end, bopts)
  vim.keymap.set("n", "<Tab>", function() step(1) end, bopts)
  vim.keymap.set("n", "k", function() step(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<C-k>", function() step(-1) end, bopts)
  vim.keymap.set("n", "h", function() step(-1) end, bopts)
  vim.keymap.set("n", "<Left>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<C-h>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<S-Tab>", function() step(-1) end, bopts)
  vim.keymap.set("n", "<CR>", function() finish(choices[sel_idx]) end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local mpos = vim.fn.getmousepos()
    if type(mpos) ~= "table" or mpos.winid ~= win then
      return
    end
    local hit_idx = find_hit_at(mpos.line, math.max(0, (mpos.column or 1) - 1))
    if hit_idx then
      finish(choices[hit_idx])
    end
  end, bopts)
  board.bind_modal_keys(buf, function() finish(nil) end, { trap_nav = false })

  for i, c in ipairs(choices) do
    if i <= 9 then
      vim.keymap.set("n", tostring(i), function() finish(c) end, bopts)
    end
    if type(c.key) == "string" and #c.key == 1 then
      local low = c.key:lower()
      if low ~= "j" and low ~= "k" and low ~= "h" and low ~= "l" then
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
      local pos = vim.api.nvim_win_get_cursor(win)
      local hit_idx = find_hit_at(pos[1], pos[2])
      if hit_idx and sel_idx ~= hit_idx then
        sel_idx = hit_idx
        render()
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    once = true,
    callback = function()
      restore_cursor()
      if not settled then
        vim.schedule(function()
          finish(nil)
        end)
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      restore_cursor()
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

---Selection dialog: delegates to `snacks.picker.select` for live fuzzy filtering when loaded,
---falling back to stock `vim.ui.select` when offline or headless.
---@param items any[]
---@param opts? { prompt?: string, format_item?: fun(item: any): string, kind?: string }
---@param on_choice fun(item: any, idx: integer|nil)
function M.select(items, opts, on_choice)
  local ok_s, snacks = pcall(require, "snacks")
  if ok_s and type(snacks) == "table" and type(snacks.picker) == "table" and type(snacks.picker.select) == "function" then
    return snacks.picker.select(items, opts, on_choice)
  end
  return orig_select(items, opts, on_choice)
end

---Text input dialog: upgrades `y/n` prompts into a centered Yes/No card and delegates general
---prompts (including `completion`) to `snacks.input` when loaded, falling back to stock `vim.ui.input`.
---@param opts? { prompt?: string, default?: string, completion?: string }
---@param on_confirm fun(input: string|nil)
---@return integer|nil win, integer|nil buf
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
  local ok_s, snacks = pcall(require, "snacks")
  if ok_s and type(snacks) == "table" and type(snacks.input) == "table" and type(snacks.input.input) == "function" then
    return snacks.input.input(opts, on_confirm)
  end
  return orig_input(opts, on_confirm)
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
