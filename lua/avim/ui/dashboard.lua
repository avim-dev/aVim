-- AI-Native Dashboard surface for aVim (:AVimDashboard).
-- Centered, card-framed landing screen styled with sculpted Unicode typography,
-- dynamic window-resize re-centering, and mouse + keyboard ergonomics.
-- Delegates action dispatch and pickers to `avim.ui.dashboard_actions`.

local agent = require("avim.agent")
local agent_dock = require("avim.ui.agent_dock")
local board = require("avim.ui.board")
local dash_actions = require("avim.ui.dashboard_actions")
local icons = require("avim.ui.icons")
local project = require("avim.core.project")

local M = {}

local cockpit_opts = {
  tree = true,
  agent_dock = true,
}

-- Per-tabpage record of transient sidebars auto-opened by Dashboard (never auto-closes user-toggled sidebars).
-- tabpage_id -> { tree = boolean, dock = boolean, dash_buf = integer|nil }
local cockpit_auto = {}
local opening_cockpit = false

local function get_cockpit_state(tab)
  tab = tab or vim.api.nvim_get_current_tabpage()
  for tid in pairs(cockpit_auto) do
    if not vim.api.nvim_tabpage_is_valid(tid) then
      cockpit_auto[tid] = nil
    end
  end
  return cockpit_auto[tab]
end

---Mark a sidebar ("tree" | "dock") as explicitly managed by the user so Dashboard will not auto-close it.
---@param which "tree"|"dock"
---@param tab? integer
function M.mark_sidebar_manual(which, tab)
  local st = get_cockpit_state(tab)
  if st and (which == "tree" or which == "dock") then
    st[which] = false
  end
end

local function close_tree_in_tab(tab)
  local ok_api, api = pcall(require, "nvim-tree.api")
  if ok_api and type(api) == "table" and type(api.tree) == "table" and type(api.tree.close) == "function" then
    if tab == vim.api.nvim_get_current_tabpage() then
      pcall(api.tree.close)
      return
    end
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "NvimTree" and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
        pcall(vim.api.nvim_win_close, w, true)
      end
    end
  end
end

---Dismiss transient sidebars (and optionally the landing Dashboard split) auto-opened for the cockpit.
---@param opts? { tab?: integer, keep_win?: integer, close_dashboard?: boolean, only?: "tree"|"dock" }
function M.dismiss_cockpit(opts)
  opts = opts or {}
  if opening_cockpit then
    return
  end
  local tab = opts.tab or vim.api.nvim_get_current_tabpage()
  if not vim.api.nvim_tabpage_is_valid(tab) then
    cockpit_auto[tab] = nil
    return
  end
  local st = cockpit_auto[tab]
  if not st then
    return
  end

  local keep_win = opts.keep_win
  if not (keep_win and vim.api.nvim_win_is_valid(keep_win)) then
    keep_win = vim.api.nvim_get_current_win()
  end

  if (not opts.only or opts.only == "tree") and st.tree then
    st.tree = false
    close_tree_in_tab(tab)
  end

  if (not opts.only or opts.only == "dock") and st.dock then
    st.dock = false
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if w ~= keep_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == agent_dock.FILETYPE and #vim.api.nvim_tabpage_list_wins(tab) > 1 then
          pcall(vim.api.nvim_win_close, w, true)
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

  if not st.tree and not st.dock then
    cockpit_auto[tab] = nil
  end

  if keep_win and vim.api.nvim_win_is_valid(keep_win) then
    pcall(vim.api.nvim_set_current_win, keep_win)
  end
  local cf = package.loaded["loong.card_frame"]
  if type(cf) == "table" and type(cf.update) == "function" then
    vim.schedule(cf.update)
  end
end

local function is_sidebar_ft(ft)
  return ft == "NvimTree" or ft == "neo-tree" or ft == agent_dock.FILETYPE
end

local function is_sole_content_win(target_win)
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if w ~= target_win and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if not is_sidebar_ft(ft) then
        return false
      end
    end
  end
  return true
end

---Detect runnable CLI coding Agents via avim.agent's runtime facade (respects custom profile cmd/cwd).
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
local A_COL_LIMIT = 9 -- first 9 display cells belong to the upright rounded 'A'

local function logo_segments(raw_line, left_pad, row_idx)
  local segs = {}
  if left_pad > 0 then
    segs[#segs + 1] = { string.rep(" ", left_pad) }
  end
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
      -- Match assets/logo.svg gradient: left leg mint-green (#5CF086) -> arch teal (#24D198) -> right leg cyan (#06B4CF)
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

local function truncate_display(text, max_w)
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

local function build_project_bar(pad, bar_w, project_label, branch, active_count, wf_summary)
  local left_txt = icons.get("project") .. " " .. project_label
  if branch and branch ~= "" then
    left_txt = left_txt .. ("  %s %s"):format(icons.get("branch"), branch)
  end
  local right_parts = { ("%s %d agent(s)"):format(active_count > 0 and icons.get("agent_on") or icons.get("agent_off"), active_count) }
  if wf_summary then
    right_parts[#right_parts + 1] = "Workflow: " .. wf_summary
  end
  local right_txt = table.concat(right_parts, " · ")
  local left_max = math.max(12, bar_w - vim.fn.strdisplaywidth(right_txt) - 2)
  left_txt = truncate_display(left_txt, left_max)
  local gap = math.max(2, bar_w - vim.fn.strdisplaywidth(left_txt) - vim.fn.strdisplaywidth(right_txt))
  return board.build_row({
    { pad },
    { left_txt, "AVimSection" },
    { string.rep(" ", gap) },
    { right_txt, (active_count > 0 or wf_summary) and "AVimBadgeActive" or "AVimMuted" },
  })
end

local function render_dashboard(buf, win, ns, state_ctx)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
    return
  end

  local win_w = math.max(36, vim.api.nvim_win_get_width(win))
  local win_h = math.max(20, vim.api.nvim_win_get_height(win))

  -- Spacious, frameless column that scales smoothly from 3-pane cockpit (~56 cols) to full screen
  local col_w = math.min(62, math.max(36, win_w - 4))
  local col_pad_w = math.max(0, math.floor((win_w - col_w) / 2))
  local col_pad = string.rep(" ", col_pad_w)

  local items = dash_actions.entries(M.open)
  local active = agent.running()
  local root = state_ctx.root
  local proj_name = dash_actions.project_name(root)
  local wf_summary = agent.workflow_summary()
  local clis = M.detected_clis()

  local content_lines = {}
  local content_spans = {}
  local rel_line_actions = {}
  local first_rel_entry = nil

  local function push_row(line, spans)
    content_lines[#content_lines + 1] = line
    if spans and #spans > 0 then
      content_spans[#content_lines] = spans
    end
    return #content_lines
  end

  local function push_centered(segments, text_w)
    local pad_w = math.max(0, math.floor((win_w - text_w) / 2))
    local full = {}
    if pad_w > 0 then
      full[#full + 1] = { string.rep(" ", pad_w) }
    end
    for _, s in ipairs(segments) do
      full[#full + 1] = s
    end
    local l, sp = board.build_row(full)
    return push_row(l, sp)
  end

  -- 1. Signature green->cyan AVIM wordmark + breathing room
  if win_w >= LOGO_WIDTH + 6 then
    local logo_pad = math.max(0, math.floor((win_w - LOGO_WIDTH) / 2))
    for row_idx, raw_logo in ipairs(LOGO_LINES) do
      local l, sp = board.build_row(logo_segments(raw_logo, logo_pad, row_idx))
      push_row(l, sp)
    end
    push_row("")
    local sub = "A G E N T I C   N E O V I M"
    push_centered({ { sub, "AVimSubtitle" } }, vim.fn.strdisplaywidth(sub))
  else
    local compact = "aVim · Agentic Neovim"
    push_centered({
      { "a", "AVimBrandGreen" },
      { "Vim", "AVimBrandWord" },
      { " · Agentic Neovim", "AVimSubtitle" },
    }, vim.fn.strdisplaywidth(compact))
  end

  push_row("")
  push_row("")

  -- 2. Spacious grouped action list with distinct semantic icons and clean right-aligned keys
  local icon_w = 2
  local label_w = win_w >= 56 and 14 or 12
  local key_w = 2
  local gap_w = win_w >= 56 and 3 or 2
  local desc_w = math.max(10, col_w - icon_w - 2 - label_w - gap_w - gap_w - key_w)
  local gap_str = string.rep(" ", gap_w)
  local last_section = nil

  for _, item in ipairs(items) do
    local sec = item.section or (item.subtle and "system" or "main")
    if last_section ~= nil and sec ~= last_section then
      push_row("")
    end
    last_section = sec

    local glyph = item.icon and icons.get(item.icon) or icons.get("file")
    local glyph_hl = item.hl or (item.subtle and "AVimMuted" or "AVimBrandGreen")
    local clean_desc = truncate_display(item.desc, desc_w)
    local row_l, row_sp = board.build_row({
      { col_pad },
      { glyph, glyph_hl, icon_w },
      { "  " },
      { item.label, item.subtle and "AVimMuted" or "AVimLabel", label_w },
      { gap_str },
      { clean_desc, "AVimMuted", desc_w },
      { gap_str },
      { item.key, "AVimKey", key_w },
    })
    local rel_row = push_row(row_l, row_sp)
    rel_line_actions[rel_row] = item.run
    if not first_rel_entry then
      first_rel_entry = rel_row
    end
  end

  push_row("")
  local rule_l, rule_sp = board.build_row({
    { col_pad },
    { string.rep("─", col_w), "AVimCardBorder" },
  })
  push_row(rule_l, rule_sp)

  -- 3. Grounded project & runtime bar + CLI summary + interaction hint
  local proj_l, proj_sp = build_project_bar(col_pad, col_w, proj_name, state_ctx.branch, #active, wf_summary)
  local rel_proj_row = push_row(proj_l, proj_sp)

  push_row("")
  local dock_visible = agent_dock.find_win() ~= nil
  local foot_max = math.max(24, win_w - 4)
  if not dock_visible then
    if #clis > 0 then
      local cli_txt = truncate_display("CLIs: " .. table.concat(clis, ", "), foot_max)
      push_centered({ { cli_txt, "AVimMuted" } }, vim.fn.strdisplaywidth(cli_txt))
    else
      local setup_txt = truncate_display("No CLI Agent found on PATH — run :checkhealth avim", foot_max)
      push_centered({ { setup_txt, "AVimBadgeGate" } }, vim.fn.strdisplaywidth(setup_txt))
    end
  end

  local raw_hint = dock_visible
      and "<C-h> Tree · <C-l> Agents · <CR>/key open · ? Menu"
    or (dash_actions.mod_enabled("help")
      and "Press key · j/k + <Enter> · double-click · ? for aVim Menu"
      or "Press key · j/k + <Enter> · double-click")
  local hint_txt = truncate_display(raw_hint, foot_max)
  push_centered({ { hint_txt, "AVimMuted" } }, vim.fn.strdisplaywidth(hint_txt))

  -- Vertical centering inside the current window
  local top_pad = math.max(1, math.floor((win_h - #content_lines) / 2))
  local lines = {}
  local spans_by_row = {}
  local line_actions = {}
  for _ = 1, top_pad do
    lines[#lines + 1] = ""
  end
  for i, l in ipairs(content_lines) do
    local abs_row = top_pad + i
    lines[abs_row] = l
    if content_spans[i] then
      spans_by_row[abs_row] = content_spans[i]
    end
    if rel_line_actions[i] then
      line_actions[abs_row] = rel_line_actions[i]
    end
  end

  board.render(buf, ns, lines, spans_by_row)

  state_ctx.line_actions = line_actions
  state_ctx.proj_row = top_pad + rel_proj_row
  state_ctx.col_pad = col_pad
  state_ctx.col_w = col_w
  state_ctx.proj_name = proj_name
  state_ctx.active_count = #active
  state_ctx.wf_summary = wf_summary

  if first_rel_entry then
    local target_row = top_pad + first_rel_entry
    local target_col = math.min(#(lines[target_row] or ""), col_pad_w)
    pcall(vim.api.nvim_win_set_cursor, win, { target_row, target_col })
  end
end

---Open responsive cockpit sidebars (left File Tree + right Agent Dock) around `dash_win`,
---keeping focus anchored on the center Dashboard.
---@param dash_win integer
---@param root string
---@return boolean changed
function M.open_cockpit(dash_win, root)
  if not (dash_win and vim.api.nvim_win_is_valid(dash_win)) then
    return false
  end
  if not is_sole_content_win(dash_win) then
    return false
  end
  local total_cols = vim.o.columns
  local tab = vim.api.nvim_win_get_tabpage(dash_win)
  local st = cockpit_auto[tab] or { tree = false, dock = false }
  local changed = false

  opening_cockpit = true
  local ok_open, err_open = pcall(function()
    local tree_w = 30
    local dock_w = total_cols >= 120 and agent_dock.DEFAULT_WIDTH or 30

    if total_cols >= 120 and cockpit_opts.tree ~= false and dash_actions.mod_enabled("explorer") then
      local ok_exp, explorer = pcall(require, "avim.explorer")
      if ok_exp and type(explorer.open_sidebar) == "function" then
        if not explorer.is_open() then
          if explorer.open_sidebar({ root = root, focus = false }) then
            st.tree = true
            changed = true
          end
        end
      end
    end

    if total_cols >= 90 and cockpit_opts.agent_dock ~= false and not agent_dock.find_win() then
      if vim.api.nvim_win_is_valid(dash_win) then
        vim.api.nvim_set_current_win(dash_win)
      end
      local dock_win = agent_dock.open({ focus = false, width = dock_w })
      if dock_win then
        st.dock = true
        changed = true
      end
    end

    -- Normalize sidebar widths so a previously stretched NvimTree or Agent Dock never steals half the screen
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if ft == "NvimTree" then
          pcall(vim.api.nvim_win_set_width, w, tree_w)
        elseif ft == agent_dock.FILETYPE then
          pcall(vim.api.nvim_win_set_width, w, dock_w)
        end
      end
    end

    if vim.api.nvim_win_is_valid(dash_win) then
      vim.api.nvim_set_current_win(dash_win)
    end
  end)
  opening_cockpit = false

  if st.tree or st.dock then
    st.dash_buf = vim.api.nvim_win_is_valid(dash_win) and vim.api.nvim_win_get_buf(dash_win) or nil
    cockpit_auto[tab] = st
  end
  if not ok_open then
    error(err_open)
  end
  return changed
end

---@param opts? { cockpit?: boolean }
function M.open(opts)
  opts = opts or {}
  local win = vim.api.nvim_get_current_win()
  local prev_buf = vim.api.nvim_win_get_buf(win)
  local from_dash = vim.api.nvim_buf_is_valid(prev_buf) and vim.bo[prev_buf].filetype == "avim-dashboard"
  local saved_wo = from_dash and vim.b[prev_buf].avim_dash_saved_wo or {
    number = vim.wo[win].number,
    relativenumber = vim.wo[win].relativenumber,
    signcolumn = vim.wo[win].signcolumn,
    cursorline = vim.wo[win].cursorline,
    wrap = vim.wo[win].wrap,
  }

  local buf = board.create_scratch("avim-dashboard")
  vim.b[buf].avim_dash_saved_wo = saved_wo
  vim.api.nvim_set_current_buf(buf)

  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false

  -- Restore window options when leaving Dashboard so regular files keep line numbers & signcolumn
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
        vim.wo[win].number = saved_wo.number
        vim.wo[win].relativenumber = saved_wo.relativenumber
        vim.wo[win].signcolumn = saved_wo.signcolumn
        vim.wo[win].cursorline = saved_wo.cursorline
        vim.wo[win].wrap = saved_wo.wrap
        -- Leaving Dashboard into a real buffer frees the screen by folding transient cockpit sidebars
        M.dismiss_cockpit({
          tab = vim.api.nvim_win_get_tabpage(win),
          keep_win = win,
        })
      end)
    end,
    desc = "Restore window options and dismiss transient cockpit sidebars when leaving Dashboard",
  })

  local ns = vim.api.nvim_create_namespace("avim_dashboard")
  local state_ctx = {
    root = project.root(),
    branch = nil,
    line_actions = {},
  }

  local want_cockpit = opts.cockpit ~= false and (#vim.api.nvim_list_uis() > 0 or opts.cockpit == true)
  if want_cockpit then
    M.open_cockpit(win, state_ctx.root)
  end

  render_dashboard(buf, win, ns, state_ctx)

  -- Re-center smoothly when terminal window resizes
  local resize_group = vim.api.nvim_create_augroup("avim_dashboard_resize_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = resize_group,
    callback = function()
      if not vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_del_augroup_by_id, resize_group)
        return
      end
      local wins = vim.fn.win_findbuf(buf)
      if type(wins) == "table" and wins[1] and vim.api.nvim_win_is_valid(wins[1]) then
        render_dashboard(buf, wins[1], ns, state_ctx)
      end
    end,
    desc = "Re-center aVim Dashboard on terminal resize",
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = resize_group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, resize_group)
    end,
  })

  -- Populate git branch asynchronously when workspace module is loaded (never blocks startup).
  local ws = project.workspace()
  if ws and type(ws.git_branch_async) == "function" then
    ws.git_branch_async(state_ctx.root, function(branch)
      if not branch or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      state_ctx.branch = branch
      if state_ctx.proj_row and state_ctx.col_pad and state_ctx.col_w then
        local new_line, new_spans = build_project_bar(
          state_ctx.col_pad,
          state_ctx.col_w,
          state_ctx.proj_name,
          branch,
          state_ctx.active_count or 0,
          state_ctx.wf_summary
        )
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, state_ctx.proj_row - 1, state_ctx.proj_row, false, { new_line })
        vim.bo[buf].modifiable = false
        vim.api.nvim_buf_clear_namespace(buf, ns, state_ctx.proj_row - 1, state_ctx.proj_row)
        for _, sp in ipairs(new_spans) do
          vim.api.nvim_buf_add_highlight(buf, ns, sp.hl, state_ctx.proj_row - 1, sp.start_col, sp.end_col)
        end
      end
    end)
  end

  local bopts = { buffer = buf, silent = true }
  for _, item in ipairs(dash_actions.entries(M.open)) do
    local kopts = vim.tbl_extend("force", {}, bopts, { nowait = #item.key == 1 })
    vim.keymap.set("n", item.key, item.run, kopts)
  end
  vim.keymap.set("n", "A", function() dash_actions.action_agent(true) end, bopts)
  if dash_actions.mod_enabled("spec") then
    vim.keymap.set("n", "E", function() dash_actions.action_spec(true) end, bopts)
  end
  local function trigger_current_row()
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    local fn = state_ctx.line_actions[lnum]
    if fn then
      fn()
    end
  end
  vim.keymap.set("n", "<CR>", trigger_current_row, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", trigger_current_row, bopts)

  return buf
end

---Determine whether startup should auto-open the Dashboard (and an optional directory to cd into).
---Handles both empty startup (`avim`) and single-directory startup (`avim .` / `avim <dir>`) so
---opening a project directory lands on the aVim Dashboard instead of stock Netrw.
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
  if vim.bo[buf].filetype == "netrw" then
    return true
  end
  local bname = vim.api.nvim_buf_get_name(buf)
  return bname ~= "" and vim.fn.isdirectory(bname) == 1
end

---Return true when any real listed editing file or live terminal buffer still exists.
---Explicitly ignores Netrw / directory buffers so closing the last file or Agent always lands on Dashboard.
---@param ignore_buf? integer
---@return boolean
local function has_any_real_buffer(ignore_buf)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= ignore_buf and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and not is_stray_dir_buf(b) then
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

---Return to Dashboard automatically when the last real buffer (file or Agent) closes,
---whether leaving an empty `[No Name]` buffer or leaving only stretched sidebar window(s).
---@param opts? { ignore_buf?: integer, force_ui?: boolean }
function M.open_if_empty(opts)
  opts = opts or {}
  if not opts.force_ui and #vim.api.nvim_list_uis() == 0 then
    return false
  end
  if type(vim.v.exiting) == "number" and vim.v.exiting ~= 0 then
    return false
  end
  if opening_cockpit then
    return false
  end

  local tab = vim.api.nvim_get_current_tabpage()
  local content_wins = {}
  local sidebar_wins = {}
  local has_dash = false
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if ft == "avim-dashboard" then
        has_dash = true
      elseif is_sidebar_ft(ft) then
        sidebar_wins[#sidebar_wins + 1] = w
      else
        content_wins[#content_wins + 1] = w
      end
    end
  end
  if has_dash then
    return false
  end

  if has_any_real_buffer(opts.ignore_buf) then
    return false
  end

  -- Case A: Only sidebar window(s) remain (e.g. closing last file left NvimTree stretched full-screen).
  -- Create a clean center window and let Dashboard re-establish balanced cockpit widths.
  if #content_wins == 0 and #sidebar_wins > 0 then
    local left_tree = nil
    for _, w in ipairs(sidebar_wins) do
      local b = vim.api.nvim_win_get_buf(w)
      if vim.bo[b].filetype == "NvimTree" then
        left_tree = w
        break
      end
    end
    if left_tree and vim.api.nvim_win_is_valid(left_tree) then
      vim.api.nvim_set_current_win(left_tree)
      vim.cmd("rightbelow vertical new")
    else
      vim.cmd("leftabove vertical new")
    end
    M.open({ cockpit = opts.force_ui or nil })
    return true
  end

  -- Case B: Sole empty unnamed `[No Name]` or stray Netrw/directory buffer (with or without sidebars).
  if #content_wins == 1 then
    local cwin = content_wins[1]
    local cbuf = vim.api.nvim_win_get_buf(cwin)
    if vim.api.nvim_buf_is_valid(cbuf) then
      local stray_dir = is_stray_dir_buf(cbuf)
      local empty_unnamed = vim.bo[cbuf].buftype == ""
        and not vim.bo[cbuf].modified
        and vim.api.nvim_buf_get_name(cbuf) == ""
      if empty_unnamed then
        local lines = vim.api.nvim_buf_get_lines(cbuf, 0, 2, false)
        empty_unnamed = #lines <= 1 and (lines[1] == nil or lines[1] == "")
      end
      if stray_dir or empty_unnamed then
        vim.api.nvim_set_current_win(cwin)
        M.open({ cockpit = opts.force_ui or nil })
        if stray_dir and vim.api.nvim_buf_is_valid(cbuf) then
          pcall(vim.api.nvim_buf_delete, cbuf, { force = true })
        end
        return true
      end
    end
  end

  return false
end

---@param opts? { tree?: boolean, agent_dock?: boolean }
function M.setup(opts)
  opts = type(opts) == "table" and opts or {}
  cockpit_opts = {
    tree = opts.tree ~= false,
    agent_dock = opts.agent_dock ~= false,
  }
  agent_dock.setup()

  vim.api.nvim_create_user_command("AVimDashboard", function()
    M.open()
  end, { desc = "Open the aVim AI Native dashboard" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>h", "<cmd>AVimDashboard<cr>", { group = "Editor & System", module = "dashboard", desc = "Open aVim dashboard", label = "Open aVim Dashboard", cmd = "AVimDashboard" })

  local group = vim.api.nvim_create_augroup("avim_dashboard", { clear = true })
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
      local should_open, target_dir = M.startup_decision()
      if not should_open then
        return
      end
      local prev_buf = vim.api.nvim_get_current_buf()
      vim.schedule(function()
        if target_dir then
          pcall(vim.cmd.cd, vim.fn.fnameescape(target_dir))
          project.invalidate_cache()
        end
        local dash_buf = M.open()
        if target_dir and prev_buf ~= dash_buf and vim.api.nvim_buf_is_valid(prev_buf) then
          local ft = vim.bo[prev_buf].filetype
          local bname = vim.api.nvim_buf_get_name(prev_buf)
          if ft == "netrw" or (bname ~= "" and vim.fn.isdirectory(bname) == 1) then
            pcall(vim.api.nvim_buf_delete, prev_buf, { force = true })
          end
        end
      end)
    end,
    desc = "Show aVim dashboard on empty or single-directory startup",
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

  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(ev)
      if opening_cockpit then
        return
      end
      local tab = vim.api.nvim_get_current_tabpage()
      if not cockpit_auto[tab] then
        return
      end
      local buf = ev.buf
      if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        return
      end
      if vim.bo[buf].buftype ~= "" then
        return
      end
      local ft = vim.bo[buf].filetype
      if ft == "avim-dashboard" or is_sidebar_ft(ft) then
        return
      end
      local win = vim.api.nvim_get_current_win()
      if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_config(win).relative ~= "" then
        return
      end
      -- A real editing buffer opened (e.g. :new, :vnew, :e, <leader>ff, tree click):
      -- fold transient Dashboard sidebars and any stale Dashboard split so the buffer gets full space.
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(win) then
          M.dismiss_cockpit({
            tab = vim.api.nvim_win_get_tabpage(win),
            keep_win = win,
            close_dashboard = true,
          })
        end
      end)
    end,
    desc = "Auto-dismiss transient Dashboard cockpit when opening or creating a real buffer",
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      if #vim.api.nvim_list_uis() == 0 then
        return
      end
      local b = ev.buf
      if b and vim.api.nvim_buf_is_valid(b) then
        local ft = vim.bo[b].filetype
        -- Never snap back to Dashboard when Dashboard itself or a sidebar/scratch buffer wipes (e.g. `:enew`)
        if ft == "avim-dashboard" or is_sidebar_ft(ft) or (vim.bo[b].buftype ~= "" and vim.bo[b].buftype ~= "terminal") then
          return
        end
      end
      vim.schedule(function()
        M.open_if_empty({ ignore_buf = b })
      end)
    end,
    desc = "Return to aVim Dashboard automatically when the last real buffer is deleted",
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      if #vim.api.nvim_list_uis() == 0 or opening_cockpit then
        return
      end
      local closed_win = tonumber(ev.match)
      if closed_win and vim.api.nvim_win_is_valid(closed_win) then
        if vim.api.nvim_win_get_config(closed_win).relative ~= "" then
          return
        end
        local b = vim.api.nvim_win_get_buf(closed_win)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if ft == "avim-dashboard" or is_sidebar_ft(ft) then
          return
        end
      end
      vim.schedule(function()
        M.open_if_empty()
      end)
    end,
    desc = "Return to aVim Dashboard automatically when closing the last editing window leaves only sidebars",
  })
end

return M
