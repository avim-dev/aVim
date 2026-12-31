-- Lightweight shared UI board rendering primitive for aVim surfaces (Dashboard, Menu, panels).
-- Handles CJK/Unicode display-width alignment (`strdisplaywidth`), byte-accurate highlight spans,
-- scratch buffer setup, and centered rounded floating windows in one place.

local M = {}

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

---Open a centered rounded floating window styled with aVim's semantic border/title highlights.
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

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "solid",
    title = opts.title,
    title_pos = opts.title and "center" or nil,
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter"
  return win
end

return M
