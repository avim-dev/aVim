-- Lightweight shared UI board rendering primitive for aVim surfaces (Dashboard, Menu, panels).
-- Handles CJK/Unicode display-width alignment (`strdisplaywidth`), byte-accurate highlight spans,
-- scratch buffer setup, and centered rounded floating windows in one place.

local M = {}

local EXPLORER_FTS = {
  snacks_picker_list = true,
  snacks_picker_input = true,
  snacks_layout_box = true,
  ["neo-tree"] = true,
  NvimTree = true,
}

local SIDEBAR_FTS = {
  snacks_picker_list = true,
  snacks_picker_input = true,
  snacks_layout_box = true,
  ["neo-tree"] = true,
  NvimTree = true,
  ["avim-agent-dock"] = true,
  ["avim-workflow-dock"] = true,
}

---Single canonical check for whether a filetype belongs to the file explorer sidebar.
---@param ft? string
---@return boolean
function M.is_explorer_ft(ft)
  return EXPLORER_FTS[ft] == true
end

---Single canonical check for whether a filetype belongs to an aVim workspace sidebar.
---@param ft? string
---@return boolean
function M.is_sidebar_ft(ft)
  return SIDEBAR_FTS[ft] == true
end

local KEY_SYMBOLS = {
  space = "␣",
  cr = "↵",
  enter = "↵",
  esc = "⎋",
  tab = "⇥",
  bs = "←",
  bar = "|",
  left = "←",
  right = "→",
  up = "↑",
  down = "↓",
}

---Format Vim key notation into crisp display symbols matching which-key (`␣`, `↵`, `⎋`, `⇥`, `←`, `⌃x`, `⇧X`),
---while preserving `<leader>` as-is for readability.
---@param key string
---@return string
function M.format_key(key)
  local s = tostring(key or "")
  return (s:gsub("<([^>%s]+)>", function(tok)
    local low = tok:lower()
    if low == "leader" or low == "localleader" then
      return "<" .. tok .. ">"
    end
    if KEY_SYMBOLS[low] then
      return KEY_SYMBOLS[low]
    end
    local rest = tok
    local mods = {}
    local has_shift = false
    while true do
      local m, tail = rest:match("^([CcMmAaSs])%-(.+)$")
      if not m then
        break
      end
      local ml = m:lower()
      if ml == "c" then
        mods[#mods + 1] = "⌃"
      elseif ml == "m" or ml == "a" then
        mods[#mods + 1] = "⌥"
      elseif ml == "s" then
        mods[#mods + 1] = "⇧"
        has_shift = true
      end
      rest = tail
    end
    if #mods == 0 then
      return "<" .. tok .. ">"
    end
    local base = KEY_SYMBOLS[rest:lower()]
    if not base then
      base = (has_shift and rest:match("^%a$")) and rest:upper() or rest
    end
    return table.concat(mods) .. base
  end))
end

---Truncate `text` to at most `max_w` terminal display cells, appending `…` when clipped (CJK/Unicode safe).
---@param text string
---@param max_w integer
---@return string
function M.truncate_display(text, max_w)
  local s = tostring(text or "")
  if vim.fn.strdisplaywidth(s) <= max_w then
    return s
  end
  if max_w <= 1 then
    return "…"
  end
  local out = ""
  local w = 0
  local n = vim.fn.strchars(s)
  for i = 0, n - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if w + cw + 1 > max_w then
      break
    end
    out = out .. ch
    w = w + cw
  end
  return out .. "…"
end

---Pad `text` on the right to at least `target_width` terminal display cells (CJK/Unicode safe).
---@param text string
---@param target_width integer
---@return string
function M.pad_display(text, target_width)
  local s = tostring(text or "")
  local w = vim.fn.strdisplaywidth(s)
  if w >= target_width then
    return s
  end
  return s .. string.rep(" ", target_width - w)
end

---Build one rendered line and its exact UTF-8 byte highlight spans from structured segments.
---Each segment is `{ text, hl?, pad_width? }`.
---@param segments table[]
---@return string line, { hl: string, start_col: integer, end_col: integer }[] spans
function M.build_row(segments)
  local parts = {}
  local spans = {}
  local byte_col = 0
  for _, seg in ipairs(segments or {}) do
    local txt = tostring(seg[1] or "")
    local hl = seg[2]
    local pad_w = seg[3]
    if type(pad_w) == "number" and pad_w > 0 then
      txt = M.pad_display(txt, pad_w)
    end
    local next_col = byte_col + #txt
    parts[#parts + 1] = txt
    if type(hl) == "string" and hl ~= "" and #txt > 0 then
      spans[#spans + 1] = { hl = hl, start_col = byte_col, end_col = next_col }
    end
    byte_col = next_col
  end
  return table.concat(parts), spans
end

---Create a standard non-listed, wipe-on-hide scratch buffer with the given filetype.
---@param filetype? string
---@return integer bufnr
function M.create_scratch(filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  if type(filetype) == "string" and filetype ~= "" then
    vim.bo[buf].filetype = filetype
  end
  return buf
end

---Write lines and byte-accurate highlights to a scratch buffer cleanly.
---@param buf integer
---@param ns integer
---@param lines string[]
---@param spans_by_row table<integer, { hl: string, start_col: integer, end_col: integer }[]> 1-based row -> spans
function M.render(buf, ns, lines, spans_by_row)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for row_1based, spans in pairs(spans_by_row or {}) do
    local row0 = row_1based - 1
    for _, sp in ipairs(spans) do
      vim.api.nvim_buf_add_highlight(buf, ns, sp.hl, row0, sp.start_col, sp.end_col)
    end
  end
end

---Return the active floating-window border matching loong's `frame_corner` (square / round / meander),
---falling back cleanly to global `vim.o.winborder` or `"rounded"` when loong is not loaded.
---@return string|table
function M.float_border()
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.float_border) == "function" then
    local ok, b = pcall(loong.float_border)
    if ok and (type(b) == "string" or type(b) == "table") then
      return b
    end
  end
  if vim.fn.exists("+winborder") == 1 and type(vim.o.winborder) == "string" and vim.o.winborder ~= "" then
    return vim.o.winborder
  end
  return "rounded"
end

---Propagate updated floating-window border geometry to already-configured overlays (e.g. which-key, lazy).
function M.sync_float_borders()
  local b = M.float_border()
  local wk_cfg = package.loaded["which-key.config"]
  if type(wk_cfg) == "table" and type(wk_cfg.win) == "table" then
    wk_cfg.win.border = b
  end
  local lazy_cfg = package.loaded["lazy.core.config"]
  if type(lazy_cfg) == "table" and type(lazy_cfg.options) == "table" and type(lazy_cfg.options.ui) == "table" then
    lazy_cfg.options.ui.border = b
  end
end

---Open a centered floating window styled with aVim's semantic border/title highlights.
---@param buf integer
---@param opts? { title?: string, max_width?: integer, min_width?: integer, target_height?: integer, min_height?: integer }
---@return integer win
function M.open_centered_float(buf, opts)
  opts = opts or {}
  local max_w = math.max(20, vim.o.columns - 4)
  local max_h = math.max(6, vim.o.lines - 4)
  local desired_w = math.min(opts.max_width or 82, math.max(opts.min_width or 54, vim.o.columns - 6))
  local desired_h = math.min(opts.target_height or 24, math.max(opts.min_height or 14, vim.o.lines - 6))
  local width = math.min(max_w, desired_w)
  local height = math.min(max_h, desired_h)
  local row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local border = M.float_border()
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = border,
    title = opts.title,
    title_pos = opts.title and "center" or nil,
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter"
  return win
end

---Bind unified modal close & focus-trap keys on a floating dialog/popup buffer.
---Always binds `q`, `<Esc>` (or `opts.esc_fn`), and `<C-c>`, and traps `<C-h/j/k/l>`
---by default (`opts.trap_nav ~= false`) so global window navigation cannot escape a modal.
---@param buf integer
---@param close_fn fun()
---@param opts? { esc_fn?: fun(), trap_nav?: boolean, extra_close_keys?: string[], close_on_leave?: boolean }
function M.bind_modal_keys(buf, close_fn, opts)
  opts = opts or {}
  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close_fn, bopts)
  vim.keymap.set("n", "<Esc>", type(opts.esc_fn) == "function" and opts.esc_fn or close_fn, bopts)
  vim.keymap.set("n", "<C-c>", close_fn, bopts)
  if opts.trap_nav ~= false then
    for _, k in ipairs({ "<C-h>", "<C-j>", "<C-k>", "<C-l>" }) do
      vim.keymap.set("n", k, function() end, bopts)
    end
  end
  for _, k in ipairs(opts.extra_close_keys or {}) do
    vim.keymap.set("n", k, close_fn, bopts)
  end
  if opts.close_on_leave == true then
    vim.api.nvim_create_autocmd("WinLeave", {
      buffer = buf,
      once = true,
      callback = function()
        vim.schedule(close_fn)
      end,
    })
  end
end

---Show buffer-local keymap help: uses `which-key` live popup in interactive UIs when loaded,
---falling back to a compact centered float offline, headless, or when `which-key` is disabled.
---@param opts { title: string, sections: table[], ns?: string, key_width?: integer, extra_close_keys?: string[], prefer_which_key?: boolean }
---@return integer|nil win, integer|nil buf
function M.show_keymap_help(opts)
  opts = opts or {}
  if opts.prefer_which_key ~= false and #vim.api.nvim_list_uis() > 0 then
    local ok_wk, wk = pcall(require, "which-key")
    if ok_wk and type(wk) == "table" and type(wk.show) == "function" then
      local ok_show = pcall(wk.show, { global = false })
      if ok_show then
        return nil, nil
      end
    end
  end

  local buf = M.create_scratch("avim-help")
  local ns = vim.api.nvim_create_namespace(opts.ns or "avim_keymap_help")
  local lines = { "" }
  local spans_by_row = {}
  local key_w = opts.key_width or 16

  local function push(segs)
    local l, sp = M.build_row(segs)
    lines[#lines + 1] = l
    if sp and #sp > 0 then
      spans_by_row[#lines] = sp
    end
  end

  for idx, sec in ipairs(opts.sections or {}) do
    if idx > 1 then
      lines[#lines + 1] = ""
    end
    push({ { "  " }, { sec.title, "AVimSection" } })
    for _, item in ipairs(sec.items or {}) do
      push({
        { "    " },
        { M.format_key(item.key), "AVimKey", key_w },
        { "  " },
        { M.format_key(item.desc), "AVimLabel" },
      })
    end
  end
  lines[#lines + 1] = ""
  push({ { "  " }, { "Press ?, q, or ⎋ to close", "AVimMuted" } })

  M.render(buf, ns, lines, spans_by_row)
  local win = M.open_centered_float(buf, {
    title = opts.title or " Keymaps ",
    max_width = 74,
    min_width = 56,
    target_height = math.min(#lines + 1, 32),
    min_height = 14,
  })
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local extra = { "<CR>", "?" }
  for _, k in ipairs(opts.extra_close_keys or {}) do
    extra[#extra + 1] = k
  end
  M.bind_modal_keys(buf, close, {
    extra_close_keys = extra,
    close_on_leave = true,
  })
  return win, buf
end

return M
