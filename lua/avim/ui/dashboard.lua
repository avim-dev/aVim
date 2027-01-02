-- Minimalist Editorial Dashboard for aVim (:AVimDashboard).
-- Pure single-buffer landing canvas (zero startup splits or git subprocesses):
--   Left   : Sculpted AVIM wordmark, slanted slogan, and 4 focused mode selectors
--            (Code / Agent / Workflow / Settings) with a live rounded selection box.
--   Right  : Tongue-in-cheek "A BRIEF HISTORY OF AI" decorative vertical timeline.
--   Bottom : Balanced editorial quote ("the feature has arrived, it commences now") + sleeping cat.

local agent = require("avim.agent")
local agent_dock = require("avim.ui.agent_dock")
local board = require("avim.ui.board")
local dash_actions = require("avim.ui.dashboard_actions")
local project = require("avim.core.project")
local workflow_dock = require("avim.ui.workflow_dock")

local M = {}

local is_sidebar_ft = board.is_sidebar_ft

local function close_tree_in_tab(tab)
  local ok_exp, explorer = pcall(require, "avim.explorer")
  if ok_exp and type(explorer.close_in_tab) == "function" then
    pcall(explorer.close_in_tab, tab)
  end
end

---Backwards-compatible no-op hook kept for sidebar toggle callers.
function M.mark_sidebar_manual() end

---Backwards-compatible sidebar cleanup helper used by workflow/agent launchers.
---@param opts? { tab?: integer, keep_win?: integer, close_dashboard?: boolean, only?: string|string[], force_sidebars?: boolean }
function M.dismiss_cockpit(opts)
  opts = opts or {}
  local tab = opts.tab or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tab) then
    return
  end
  local keep_win = opts.keep_win
  if not (keep_win and vim.api.nvim_win_is_valid(keep_win)) then
    keep_win = vim.api.nvim_get_current_win()
  end

  local function want_only(name)
    if not opts.only then
      return true
    end
    if type(opts.only) == "string" then
      return opts.only == name
    end
    if type(opts.only) == "table" then
      for _, v in ipairs(opts.only) do
        if v == name then
          return true
        end
      end
    end
    return false
  end

  if opts.force_sidebars then
    if want_only("workflow_dock") then
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if w ~= keep_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
          local b = vim.api.nvim_win_get_buf(w)
          if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == workflow_dock.FILETYPE and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
            pcall(vim.api.nvim_win_close, w, true)
          end
        end
      end
    end
    if want_only("tree") then
      close_tree_in_tab(tab)
    end
    if want_only("dock") then
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if w ~= keep_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
          local b = vim.api.nvim_win_get_buf(w)
          if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == agent_dock.FILETYPE and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
            pcall(vim.api.nvim_win_close, w, true)
          end
        end
      end
    end
  end

  if opts.close_dashboard then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if w ~= keep_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "avim-dashboard" and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
          pcall(vim.api.nvim_win_close, w, true)
        end
      end
    end
  end

  if keep_win and vim.api.nvim_win_is_valid(keep_win) then
    pcall(vim.api.nvim_set_current_win, keep_win)
  end
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
end

---Backwards-compatible export (the minimalist Dashboard no longer opens sidebars on startup).
function M.open_cockpit()
  return false
end

---Detect runnable CLI coding Agents via avim.agent's runtime facade.
---@return string[]
function M.detected_clis()
  return (agent.runnable_profiles())
end

-- Sculpted wordmark matching assets/logo.svg: upright rounded green->teal->cyan
-- ribbon 'A' (6 rows tall, 9 cells wide) paired with compact baseline-aligned 'Vim' (4 rows tall).
local LOGO_LINES = {
  "  ▄███▄                       ",
  " ▄█▀ ▀█▄                      ",
  "▄█▀   ▀█▄  ██  ██  ██  ██▄ ▄██",
  "██     ██  ██  ██  ██  ██▀█▀██",
  "██     ██  ▀█▄▄█▀  ██  ██   ██",
  "▀▀     ▀▀   ▀▀▀▀   ▀▀  ▀▀   ▀▀",
}
local LOGO_WIDTH = 30
local A_COL_LIMIT = 9

-- Restrained "A BRIEF HISTORY OF THE AI BOOM" timeline (chronological order; muted unified spine)
local AI_TIMELINE = {
  { year = "1986", label = "Backpropagation",      dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2012", label = "AlexNet",              dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2016", label = "AlphaGo win",          dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2022", label = "ChatGPT moment",       dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2025", label = "DeepSeek moment",      dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2025", label = "Claude Code released", dot_hl = "AVimTimelineDot",    year_hl = "AVimTimelineYear",   label_hl = "AVimLabel" },
  { year = "2026", label = "aVim released",        dot_hl = "AVimBrandGreen",     year_hl = "AVimBrandGreen",     label_hl = "AVimBrandWord" },
  { year = "????", label = "AGI is coming...",     dot_hl = "AVimTimelineFuture", year_hl = "AVimTimelineFuture", label_hl = "AVimTimelineFutureItalic" },
}

local function logo_segments(raw_line, row_idx)
  local segs = {}
  local cell = 0
  local run_txt = ""
  local run_hl = nil
  local function flush()
    if run_txt ~= "" then
      segs[#segs + 1] = { run_txt, run_hl }
      run_txt = ""
    end
  end
  local char_count = vim.fn.strchars(raw_line)
  for i = 0, char_count - 1 do
    local ch = vim.fn.strcharpart(raw_line, i, 1)
    cell = cell + vim.fn.strdisplaywidth(ch)
    local hl
    if ch == " " then
      hl = nil
    elseif cell <= A_COL_LIMIT then
      if cell <= 4 then
        hl = row_idx <= 4 and "AVimBrandGreen" or "AVimBrandTeal"
      elseif cell == 5 then
        hl = "AVimBrandTeal"
      else
        hl = row_idx <= 2 and "AVimBrandTeal" or "AVimBrandCyan"
      end
    else
      hl = "AVimBrandWord"
    end
    if hl ~= run_hl then
      flush()
      run_hl = hl
    end
    run_txt = run_txt .. ch
  end
  flush()
  return segs
end

local truncate_display = board.truncate_display

---Pad a list of `{ text, hl }` segments to an exact display width so two-column rows align to the cell.
---@param segs table[]
---@param target_w integer
---@return table[]
local function pad_segments(segs, target_w)
  local out = {}
  local w = 0
  for _, s in ipairs(segs) do
    local txt = tostring(s[1] or "")
    out[#out + 1] = { txt, s[2] }
    w = w + vim.fn.strdisplaywidth(txt)
  end
  if w < target_w then
    out[#out + 1] = { string.rep(" ", target_w - w) }
  end
  return out
end

---Build the 24-row Left Column: Wordmark + Slanted Slogan + Hairline + 4 Boxed Mode Items.
---@param left_w integer
---@param items table[]
---@param selected_idx integer
---@return table[] rows, table<integer, integer> rel_row_to_idx
local function build_left_column(left_w, items, selected_idx)
  local rows = {}
  local rel_row_to_idx = {}

  local function push_centered(segs, content_w)
    local lp = math.max(0, math.floor((left_w - content_w) / 2))
    local full = {}
    if lp > 0 then
      full[#full + 1] = { string.rep(" ", lp) }
    end
    for _, s in ipairs(segs) do
      full[#full + 1] = s
    end
    rows[#rows + 1] = pad_segments(full, left_w)
  end

  local function push_blank()
    rows[#rows + 1] = { { string.rep(" ", left_w) } }
  end

  -- 1. Logo (6 rows)
  if left_w >= LOGO_WIDTH then
    for r, raw in ipairs(LOGO_LINES) do
      push_centered(logo_segments(raw, r), LOGO_WIDTH)
    end
  else
    local compact = "aVim"
    push_centered({ { "a", "AVimBrandGreen" }, { "Vim", "AVimBrandWord" } }, #compact)
  end

  push_blank()

  -- 2. Larger bold-italic fullwidth brand mark echoing the 30-cell AVIM wordmark (no divider rule below)
  if left_w >= 32 then
    push_centered({
      { "╱ ", "AVimSubtitleSlash" },
      { "ＡＧ", "AVimSubtitleGreen" },
      { "ＥＮＴ", "AVimSubtitleTeal" },
      { "ＩＣ", "AVimSubtitleCyan" },
      { "  " },
      { "ＮＥＯＶＩＭ", "AVimSubtitleWord" },
      { " ╱", "AVimSubtitleSlash" },
    }, 32)
  else
    local sub = "AGENTIC NEOVIM"
    push_centered({ { sub, "AVimSubtitle" } }, vim.fn.strdisplaywidth(sub))
  end

  push_blank()
  push_blank()
  push_blank()

  -- 4. 4 Mode entries (3 rows each = 12 rows total; active row displays a restrained cyan frame + subtle tint)
  local box_w = left_w
  local inner_w = math.max(24, box_w - 2)
  local key_pad_l = 2
  local label_w = 10
  local desc_w = math.max(8, inner_w - key_pad_l - 1 - 5 - label_w - 2 - 1)

  for idx, item in ipairs(items) do
    local active = (idx == selected_idx)
    local desc_txt = truncate_display(item.desc, desc_w)
    local label_pad = math.max(0, label_w - vim.fn.strdisplaywidth(item.label))
    local desc_pad = math.max(0, desc_w - vim.fn.strdisplaywidth(desc_txt))

    if active then
      rows[#rows + 1] = { { "╭" .. string.rep("─", inner_w) .. "╮", "AVimSelectBorder" } }
      rel_row_to_idx[#rows] = idx
      rows[#rows + 1] = pad_segments({
        { "│", "AVimSelectBorder" },
        { string.rep(" ", key_pad_l), "AVimSelectBg" },
        { item.key, "AVimSelectKey" },
        { "  │  ", "AVimSelectSep" },
        { item.label .. string.rep(" ", label_pad), "AVimSelectLabel" },
        { "  ", "AVimSelectBg" },
        { desc_txt .. string.rep(" ", desc_pad), "AVimSelectDesc" },
        { " ", "AVimSelectBg" },
        { "│", "AVimSelectBorder" },
      }, left_w)
      rel_row_to_idx[#rows] = idx
      rows[#rows + 1] = { { "╰" .. string.rep("─", inner_w) .. "╯", "AVimSelectBorder" } }
      rel_row_to_idx[#rows] = idx
    else
      push_blank()
      rel_row_to_idx[#rows] = idx
      rows[#rows + 1] = pad_segments({
        { " " },
        { string.rep(" ", key_pad_l) },
        { item.key, "AVimBrandTeal" },
        { "  │  ", "AVimCardBorder" },
        { item.label .. string.rep(" ", label_pad), "AVimLabel" },
        { "  " },
        { desc_txt .. string.rep(" ", desc_pad), "AVimMuted" },
        { "  " },
      }, left_w)
      rel_row_to_idx[#rows] = idx
      push_blank()
      rel_row_to_idx[#rows] = idx
    end
  end

  return rows, rel_row_to_idx
end

---Build the matching 24-row Right Column: restrained "A BRIEF HISTORY OF THE AI BOOM" vertical timeline.
---@param right_w integer
---@return table[] rows
local function build_timeline_column(right_w)
  local rows = {}
  local function push(segs)
    rows[#rows + 1] = pad_segments(segs, right_w)
  end
  local function push_blank()
    rows[#rows + 1] = { { string.rep(" ", right_w) } }
  end

  local title = "A Brief History of the AI Boom"
  push({
    { truncate_display(title, right_w), "AVimTimelineTitle" },
  })
  push_blank()

  -- Unified dark-cyan vertical spine above first milestone
  push({ { "  │", "AVimTimelineLine" } })

  for i, node in ipairs(AI_TIMELINE) do
    local lbl = truncate_display(node.label, math.max(8, right_w - 12))
    push({
      { "  " },
      { "●", node.dot_hl },
      { "   " },
      { node.year, node.year_hl },
      { "  " },
      { lbl, node.label_hl },
    })
    if i < #AI_TIMELINE then
      push({ { "  │", "AVimTimelineLine" } })
      push({ { "  │", "AVimTimelineLine" } })
    end
  end

  return rows
end

---Build the 4-row bottom editorial counterweight: flanking rules + quote + subtle sleeping cat.
---@param comp_w integer
---@param left_pad string
---@return table[] rows (each row is a list of `{text, hl}` segments)
local function build_bottom_counterweight(comp_w, left_pad)
  local q1 = "the feature has arrived."
  local q2 = " it commences now."
  local q_w = vim.fn.strdisplaywidth(q1) + vim.fn.strdisplaywidth(q2)
  local show_cat = comp_w >= (q_w + 24)

  if not show_cat then
    local pad_in = math.max(0, math.floor((comp_w - q_w) / 2))
    return {
      { { left_pad .. string.rep(" ", pad_in) }, { q1, "AVimQuoteMuted" }, { q2, "AVimQuoteAccent" } },
    }
  end

  local cat_gap = 4
  local cat_w = 7 -- "( -.- )"
  local center_w = q_w + cat_gap + cat_w
  local inner_pad = 3
  local avail_rules = math.max(6, comp_w - center_w - inner_pad * 2)
  local left_rule_w = math.floor(avail_rules / 2)
  local right_rule_w = avail_rules - left_rule_w
  local cat_col = left_rule_w + inner_pad + q_w + cat_gap

  return {
    {
      { left_pad .. string.rep(" ", cat_col + 5) },
      { "zZ", "AVimCatZzz" },
    },
    {
      { left_pad .. string.rep(" ", cat_col + 1) },
      { "/\\_/\\", "AVimCatMuted" },
    },
    {
      { left_pad },
      { string.rep("─", left_rule_w), "AVimCardBorder" },
      { string.rep(" ", inner_pad) },
      { q1, "AVimQuoteMuted" },
      { q2, "AVimQuoteAccent" },
      { string.rep(" ", cat_gap) },
      { "( -.- )", "AVimCatMuted" },
      { string.rep(" ", inner_pad) },
      { string.rep("─", right_rule_w), "AVimCardBorder" },
    },
    {
      { left_pad .. string.rep(" ", cat_col + 1) },
      { "> ^ <", "AVimCatMuted" },
    },
  }
end

local function render_dashboard(buf, win, ns, state_ctx)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
    return
  end

  local win_w = math.max(40, vim.api.nvim_win_get_width(win))
  local win_h = math.max(18, vim.api.nvim_win_get_height(win))
  local items = state_ctx.items or dash_actions.entries(M.open)
  state_ctx.items = items
  local sel = math.max(1, math.min(#items, tonumber(state_ctx.selected_idx) or 1))
  state_ctx.selected_idx = sel

  -- Airy 55:45 two-column composition with responsive negative space (no dividing line)
  local two_col = win_w >= 100
  local left_w = two_col and 54 or math.min(54, math.max(36, win_w - 4))
  local right_w = 34
  local col_gap = two_col and math.max(8, math.min(20, math.floor((win_w - left_w - right_w) * 0.36))) or 0
  local comp_w = two_col and (left_w + col_gap + right_w) or left_w
  local canvas_pad_w = math.max(0, math.floor((win_w - comp_w) / 2))
  local canvas_pad = string.rep(" ", canvas_pad_w)

  local left_rows, rel_row_to_idx = build_left_column(left_w, items, sel)
  local right_rows = two_col and build_timeline_column(right_w) or nil

  local content_lines = {}
  local content_spans = {}
  local rel_line_idx = {}

  local function push_segments(segs)
    local l, sp = board.build_row(segs)
    content_lines[#content_lines + 1] = l
    if sp and #sp > 0 then
      content_spans[#content_lines] = sp
    end
    return #content_lines
  end

  local function push_blank()
    content_lines[#content_lines + 1] = ""
    return #content_lines
  end

  -- 1. Main two-column (or responsive single-column) editorial block
  local total_rows = two_col and math.max(#left_rows, #right_rows) or #left_rows
  for r = 1, total_rows do
    local segs = {}
    if canvas_pad_w > 0 then
      segs[#segs + 1] = { canvas_pad }
    end
    local lrow = left_rows[r] or { { string.rep(" ", left_w) } }
    for _, s in ipairs(lrow) do
      segs[#segs + 1] = s
    end
    if two_col then
      segs[#segs + 1] = { string.rep(" ", col_gap) }
      local rrow = right_rows[r] or { { string.rep(" ", right_w) } }
      for _, s in ipairs(rrow) do
        segs[#segs + 1] = s
      end
    end
    local cur_r = push_segments(segs)
    if rel_row_to_idx[r] then
      rel_line_idx[cur_r] = rel_row_to_idx[r]
    end
  end

  -- 2. Mid-lower editorial counterweight (quote + subtle sleeping cat) with generous breathing room
  push_blank()
  push_blank()
  if win_h >= 36 then
    push_blank()
  end
  for _, qsegs in ipairs(build_bottom_counterweight(comp_w, canvas_pad)) do
    push_segments(qsegs)
  end

  -- 3. Minimal unobtrusive footer hint
  push_blank()
  if win_h >= 34 then
    push_blank()
  end
  local has_help = require("avim").is_enabled("help")
  local hint = has_help
      and "j/k navigate  ·  ↵ select  ·  ? help  ·  q quit"
    or "j/k navigate  ·  ↵ select  ·  q quit"
  local hint_w = vim.fn.strdisplaywidth(hint)
  local hint_pad = canvas_pad_w + math.max(0, math.floor((comp_w - hint_w) / 2))
  push_segments({ { string.rep(" ", hint_pad) }, { hint, "AVimMuted" } })

  -- Slight upward optical shift so the wordmark sits comfortably above geometric midpoint
  local top_pad = math.max(0, math.floor((win_h - #content_lines) / 2) - 1)
  local lines = {}
  local spans_by_row = {}
  local row_to_item = {}

  for _ = 1, top_pad do
    lines[#lines + 1] = ""
  end
  for i, l in ipairs(content_lines) do
    local abs_row = top_pad + i
    lines[abs_row] = l
    if content_spans[i] then
      spans_by_row[abs_row] = content_spans[i]
    end
    if rel_line_idx[i] then
      row_to_item[abs_row] = rel_line_idx[i]
    end
  end

  board.render(buf, ns, lines, spans_by_row)
  state_ctx.row_to_item = row_to_item

  -- Keep single-screen Dashboard anchored at topline=1 and park cursor unobtrusively on bottom-left margin
  pcall(vim.api.nvim_win_call, win, function()
    vim.fn.winrestview({ topline = 1, lnum = #lines, col = 0 })
  end)
end

---@param opts? table
function M.open(opts)
  opts = opts or {}
  local win = vim.api.nvim_get_current_win()
  local prev_buf = vim.api.nvim_win_get_buf(win)
  local from_dash = vim.api.nvim_buf_is_valid(prev_buf) and vim.bo[prev_buf].filetype == "avim-dashboard"
  local use_global_wo = opts.from_startup == true or (not from_dash and not vim.wo[win].number and vim.go.number)
  local saved_wo = from_dash and vim.b[prev_buf].avim_dash_saved_wo or {
    number = use_global_wo and vim.go.number or vim.wo[win].number,
    relativenumber = use_global_wo and vim.go.relativenumber or vim.wo[win].relativenumber,
    signcolumn = use_global_wo and vim.go.signcolumn or vim.wo[win].signcolumn,
    cursorline = use_global_wo and vim.go.cursorline or vim.wo[win].cursorline,
    wrap = use_global_wo and vim.go.wrap or vim.wo[win].wrap,
  }

  local function set_local_wo(w, name, val)
    pcall(vim.api.nvim_set_option_value, name, val, { scope = "local", win = w })
  end

  local buf = board.create_scratch("avim-dashboard")
  vim.b[buf].avim_dash_saved_wo = saved_wo
  vim.api.nvim_set_current_buf(buf)

  set_local_wo(win, "number", false)
  set_local_wo(win, "relativenumber", false)
  set_local_wo(win, "signcolumn", "no")
  set_local_wo(win, "cursorline", false) -- selection is rendered by the rounded cyan box (never cuts across timeline)
  set_local_wo(win, "wrap", false)

  local leave_group = vim.api.nvim_create_augroup("avim_dashboard_leave", { clear = false })
  vim.api.nvim_clear_autocmds({ group = leave_group, buffer = buf })
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = leave_group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_clear_autocmds, { group = leave_group, buffer = buf })
      vim.schedule(function()
        if not vim.api.nvim_win_is_valid(win) then
          return
        end
        local cur = vim.api.nvim_win_get_buf(win)
        local ft = vim.api.nvim_buf_is_valid(cur) and vim.bo[cur].filetype or ""
        if ft == "avim-dashboard" or ft == "avim-review-files" or ft == "agent-powers-status" or is_sidebar_ft(ft) then
          return
        end
        if agent.is_agent_buf(cur) then
          return
        end
        if vim.bo[cur].buftype == "terminal" then
          set_local_wo(win, "number", false)
          set_local_wo(win, "relativenumber", false)
          set_local_wo(win, "signcolumn", "no")
          set_local_wo(win, "cursorline", false)
          set_local_wo(win, "wrap", false)
        else
          set_local_wo(win, "number", saved_wo.number)
          set_local_wo(win, "relativenumber", saved_wo.relativenumber)
          set_local_wo(win, "signcolumn", saved_wo.signcolumn)
          set_local_wo(win, "cursorline", saved_wo.cursorline)
          if ft ~= "markdown" and ft ~= "md" and ft ~= "mdx" then
            set_local_wo(win, "wrap", saved_wo.wrap)
          end
        end
      end)
    end,
    desc = "Restore window options when leaving Dashboard",
  })

  local ns = vim.api.nvim_create_namespace("avim_dashboard")
  local items = dash_actions.entries(M.open)
  local state_ctx = {
    root = project.root(),
    items = items,
    selected_idx = 1,
    row_to_item = {},
  }

  render_dashboard(buf, win, ns, state_ctx)

  local function rerender()
    local wins = vim.fn.win_findbuf(buf)
    if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
      render_dashboard(buf, wins[1], ns, state_ctx)
    end
  end

  local resize_group = vim.api.nvim_create_augroup("avim_dashboard_resize_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = resize_group,
    callback = function()
      if not vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_del_augroup_by_id, resize_group)
        return
      end
      rerender()
    end,
    desc = "Re-center minimalist aVim Dashboard on terminal resize",
  })
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = resize_group,
    callback = function()
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      for _, w in ipairs(vim.fn.win_findbuf(buf)) do
        if vim.api.nvim_win_is_valid(w) and vim.api.nvim_buf_line_count(buf) <= vim.api.nvim_win_get_height(w) then
          pcall(vim.api.nvim_win_call, w, function()
            local view = vim.fn.winsaveview()
            if view and view.topline and view.topline > 1 then
              vim.fn.winrestview({ topline = 1 })
            end
          end)
        end
      end
    end,
    desc = "Keep single-screen aVim Dashboard viewport anchored at topline=1",
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = resize_group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, resize_group)
    end,
  })

  local bopts = { buffer = buf, silent = true, nowait = true }
  local function move_selection(delta)
    local total = #state_ctx.items
    if total == 0 then
      return
    end
    local next_idx = ((state_ctx.selected_idx - 1 + delta) % total) + 1
    state_ctx.selected_idx = next_idx
    rerender()
  end

  local function run_selected()
    local item = state_ctx.items[state_ctx.selected_idx]
    if item and type(item.run) == "function" then
      item.run()
    end
  end

  -- Direct hotkeys for the 4 focused modes (plus optional alias such as `r` for Code)
  for idx, item in ipairs(items) do
    local function launch_item()
      state_ctx.selected_idx = idx
      item.run()
    end
    vim.keymap.set("n", item.key, launch_item, bopts)
    if type(item.alias) == "string" and item.alias ~= "" then
      vim.keymap.set("n", item.alias, launch_item, bopts)
    end
  end

  -- Smart item-jumping navigation moving the live rounded selection box cleanly
  vim.keymap.set("n", "j", function() move_selection(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() move_selection(1) end, bopts)
  vim.keymap.set("n", "<ScrollWheelDown>", function() move_selection(1) end, bopts)
  vim.keymap.set("n", "k", function() move_selection(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() move_selection(-1) end, bopts)
  vim.keymap.set("n", "<ScrollWheelUp>", function() move_selection(-1) end, bopts)
  -- Lock viewport on the single-screen Dashboard canvas (prevent scrolling into blank void)
  for _, scroll_key in ipairs({
    "<C-d>", "<C-u>", "<C-f>", "<C-b>", "<C-e>", "<C-y>",
    "<PageDown>", "<PageUp>", "zz", "zt", "zb", "H", "M", "L",
  }) do
    vim.keymap.set("n", scroll_key, function() end, bopts)
  end
  vim.keymap.set("n", "gg", function()
    state_ctx.selected_idx = 1
    rerender()
  end, bopts)
  vim.keymap.set("n", "G", function()
    state_ctx.selected_idx = #state_ctx.items
    rerender()
  end, bopts)
  vim.keymap.set("n", "<CR>", run_selected, bopts)
  -- Leave <Space> (<leader>) unbound on Dashboard so pressing <leader> opens which-key without launching a mode.

  -- Mouse click selects the hovered mode box (or focuses another split when clicked outside)
  vim.keymap.set("n", "<LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if not pos then
      return
    end
    if pos.winid == win and pos.line then
      local hit = state_ctx.row_to_item[pos.line]
      if hit and hit ~= state_ctx.selected_idx then
        state_ctx.selected_idx = hit
        rerender()
      end
    elseif pos.winid and pos.winid ~= 0 and vim.api.nvim_win_is_valid(pos.winid) then
      pcall(vim.api.nvim_set_current_win, pos.winid)
    end
  end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos and pos.winid == win and pos.line then
      local hit = state_ctx.row_to_item[pos.line]
      if hit then
        state_ctx.selected_idx = hit
        run_selected()
      end
    end
  end, bopts)

  if dash_actions.mod_enabled("help") then
    vim.keymap.set("n", "?", function() require("avim.ui.help").open() end, bopts)
  end
  vim.keymap.set("n", "q", function() require("avim.core.keymaps").quit_avim() end, bopts)

  return buf
end

---Determine whether startup should auto-open the Dashboard (and an optional directory to cd into).
---@param opts? { argc?: integer, argv0?: string, has_ui?: boolean }
---@return boolean open, string|nil target_dir
function M.startup_decision(opts)
  opts = opts or {}
  local has_ui = opts.has_ui
  if has_ui == nil then
    has_ui = #vim.api.nvim_list_uis() > 0
  end
  if not has_ui then
    return false, nil
  end
  local argc = opts.argc ~= nil and opts.argc or vim.fn.argc()
  if argc == 1 then
    local arg0 = opts.argv0 ~= nil and opts.argv0 or vim.fn.argv(0)
    if type(arg0) == "string" and arg0 ~= "" and vim.fn.isdirectory(arg0) == 1 then
      return true, vim.fn.fnamemodify(arg0, ":p")
    end
    return false, nil
  end
  if argc > 1 then
    return false, nil
  end
  local buf = vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified then
    return false, nil
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, 2, false)
  if #lines > 1 or (#lines == 1 and lines[1] ~= "") then
    return false, nil
  end
  return true, nil
end

local function is_stray_dir_buf(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return false
  end
  if vim.bo[buf].filetype == "netrw" or vim.bo[buf].filetype == "directory" then
    return true
  end
  local bname = vim.api.nvim_buf_get_name(buf)
  return bname ~= "" and vim.fn.isdirectory(bname) == 1
end

local function is_utility_term(buf)
  return buf ~= nil
    and vim.api.nvim_buf_is_valid(buf)
    and (vim.b[buf].avim_bottom_term == true or vim.b[buf].snacks_terminal ~= nil)
end

local function has_any_real_buffer(ignore_buf)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= ignore_buf and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted
      and not is_utility_term(b) and not is_stray_dir_buf(b)
    then
      local bt = vim.bo[b].buftype
      local bname = vim.api.nvim_buf_get_name(b)
      if bt == "terminal" then
        return true
      end
      if bt == "" then
        if bname ~= "" or vim.bo[b].modified then
          return true
        end
        local blines = vim.api.nvim_buf_get_lines(b, 0, 2, false)
        if #blines > 1 or (#blines == 1 and blines[1] ~= "") then
          return true
        end
      end
    end
  end
  return false
end

---Whenever zero real buffers remain, collapse leftover sidebars/placeholders and return cleanly to the Dashboard.
---@param opts? { ignore_buf?: integer, force_ui?: boolean }
function M.open_if_empty(opts)
  opts = opts or {}
  if not opts.force_ui and #vim.api.nvim_list_uis() == 0 then
    return false
  end
  if type(vim.v.exiting) == "number" then
    return false
  end
  if has_any_real_buffer(opts.ignore_buf) then
    return false
  end

  local tab = vim.api.nvim_get_current_tabpage()
  close_tree_in_tab(tab)

  local sidebar_fts = {
    ["avim-agent-dock"] = true,
    ["avim-workflow-dock"] = true,
    ["avim-review-files"] = true,
    ["snacks_picker_list"] = true,
    ["neo-tree"] = true,
    ["NvimTree"] = true,
  }

  local wins = {}
  local dash_win = nil
  local content_win = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      wins[#wins + 1] = w
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if ft == "avim-dashboard" then
        dash_win = w
      elseif not content_win and not sidebar_fts[ft] and not vim.wo[w].winfixbuf then
        content_win = w
      end
    end
  end

  if dash_win and #wins == 1 then
    vim.t[tab].avim_mode = nil
    return false
  end

  local host_win = dash_win or content_win or wins[1]
  if not (host_win and vim.api.nvim_win_is_valid(host_win)) then
    return false
  end

  local cur_win = vim.api.nvim_get_current_win()
  local keep_float_focus = vim.api.nvim_win_is_valid(cur_win)
    and vim.api.nvim_win_get_config(cur_win).relative ~= ""

  local pg = package.loaded["avim.ui.pane_group"]
  local stray_bufs = {}
  for _, w in ipairs(wins) do
    if type(pg) == "table" and type(pg.detach) == "function" then
      pg.detach(w)
    end
    if w ~= host_win and vim.api.nvim_win_is_valid(w) then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and is_stray_dir_buf(b) then
        stray_bufs[#stray_bufs + 1] = b
      end
      if #vim.api.nvim_tabpage_list_wins(tab) > 1 then
        pcall(vim.api.nvim_win_close, w, true)
      end
    end
  end

  local hb = vim.api.nvim_win_get_buf(host_win)
  if vim.api.nvim_buf_is_valid(hb) and is_stray_dir_buf(hb) then
    stray_bufs[#stray_bufs + 1] = hb
  end

  pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = host_win })
  pcall(vim.api.nvim_set_option_value, "winfixwidth", false, { scope = "local", win = host_win })
  pcall(vim.api.nvim_set_option_value, "winhighlight", "", { scope = "local", win = host_win })

  vim.t[tab].avim_mode = nil
  if keep_float_focus then
    vim.api.nvim_win_call(host_win, function()
      M.open()
    end)
  else
    vim.api.nvim_set_current_win(host_win)
    M.open()
  end
  for _, sb in ipairs(stray_bufs) do
    if vim.api.nvim_buf_is_valid(sb) then
      pcall(vim.api.nvim_buf_delete, sb, { force = true })
    end
  end
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
  return true
end

function M.setup()
  local modes = require("avim.ui.modes")

  vim.api.nvim_create_user_command("AVimDashboard", function()
    modes.exit_layout()
  end, { desc = "Exit active layout and open the aVim Dashboard" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>qh", "<cmd>AVimDashboard<cr>", {
    group = "Editor & System",
    module = "dashboard",
    desc = "Home",
    label = "Exit active layout and return to Dashboard",
    cmd = "AVimDashboard",
  })

  local group = vim.api.nvim_create_augroup("avim_dashboard", { clear = true })
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
      local should_open, target_dir = M.startup_decision()
      if not should_open then
        return
      end
      local prev_buf = vim.api.nvim_get_current_buf()
      local prev_lr = vim.o.lazyredraw
      vim.o.lazyredraw = true
      local ok_dash, err_dash = pcall(function()
        if target_dir then
          pcall(vim.cmd.cd, vim.fn.fnameescape(target_dir))
          project.invalidate_cache()
        end
        local dash_buf = M.open({ from_startup = true })
        if target_dir and prev_buf ~= dash_buf and vim.api.nvim_buf_is_valid(prev_buf) then
          if is_stray_dir_buf(prev_buf) then
            pcall(vim.api.nvim_buf_delete, prev_buf, { force = true })
          end
        end
      end)
      vim.o.lazyredraw = prev_lr
      pcall(vim.cmd, "redraw")
      if not ok_dash then
        vim.notify("aVim: failed to open Dashboard: " .. tostring(err_dash), vim.log.levels.ERROR)
      end
    end,
    desc = "Show minimalist aVim dashboard on empty or single-directory startup",
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "AgentBufferClosed", "AgentBufferExit" },
    callback = function()
      vim.schedule(function()
        M.open_if_empty()
      end)
    end,
    desc = "Return to aVim Dashboard automatically when the last Agent buffer closes or exits",
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if #vim.api.nvim_list_uis() == 0 or modes.is_transitioning() then
        return
      end
      local b = ev.buf
      if b and vim.api.nvim_buf_is_valid(b) then
        local ft = vim.bo[b].filetype
        local bt = vim.bo[b].buftype
        if is_utility_term(b) or ft == "avim-dashboard" or is_sidebar_ft(ft) or (bt ~= "" and bt ~= "terminal") then
          return
        end
        if bt == "" and vim.api.nvim_buf_get_name(b) == "" and not vim.bo[b].modified then
          local lines = vim.api.nvim_buf_get_lines(b, 0, 2, false)
          if #lines <= 1 and (lines[1] == nil or lines[1] == "") then
            return
          end
        end
      end
      vim.schedule(function()
        if not modes.is_transitioning() then
          M.open_if_empty({ ignore_buf = b })
        end
      end)
    end,
    desc = "Return to aVim Dashboard automatically when the last real buffer is deleted",
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      if #vim.api.nvim_list_uis() == 0 or modes.is_transitioning() then
        return
      end
      local closed_win = tonumber(ev.match)
      if closed_win and vim.api.nvim_win_is_valid(closed_win) then
        if vim.api.nvim_win_get_config(closed_win).relative ~= "" then
          return
        end
        local b = vim.api.nvim_win_get_buf(closed_win)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if is_utility_term(b) or ft == "avim-dashboard" or is_sidebar_ft(ft) then
          return
        end
      end
      vim.schedule(function()
        if not modes.is_transitioning() then
          M.open_if_empty()
        end
      end)
    end,
    desc = "Return to aVim Dashboard automatically when closing the last editing window leaves only sidebars",
  })
end

return M
