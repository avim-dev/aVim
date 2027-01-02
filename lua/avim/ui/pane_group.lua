-- Lightweight Pane Group primitive for aVim Workflow Workspaces.
-- Treats a logical cluster of related buffers (e.g. Multi-Agent team or SDD live docs
-- `spec.md` / `AGENTS.md` / `README.md`) as ONE native Neovim window externally (so `<C-h/j/k/l>`,
-- resize, maximize, and close stay 100% native) with a clickable Winbar pill strip internally
-- and an optional split-expand toggle (`<leader>pz`).

local agent = require("avim.agent")
local board = require("avim.ui.board")
local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")

local M = {}

local next_id = 0
local groups_by_id = {}  -- id -> PaneGroup
local win_to_group = {}  -- winid -> group_id
local global_wired = false

local function esc(str)
  return (tostring(str or ""):gsub("%%", "%%%%"))
end

local function is_valid_win(win)
  return type(win) == "number" and vim.api.nvim_win_is_valid(win)
end

local function is_valid_buf(buf)
  return type(buf) == "number" and vim.api.nvim_buf_is_valid(buf)
end

local function stop_watcher(grp)
  if grp and grp.watcher then
    pcall(function()
      grp.watcher:stop()
      grp.watcher:close()
    end)
    grp.watcher = nil
  end
  if grp and type(grp.watchers) == "table" then
    for _, w in ipairs(grp.watchers) do
      pcall(function()
        w:stop()
        w:close()
      end)
    end
    grp.watchers = nil
  end
  if grp and grp.debounce_timer then
    pcall(function()
      grp.debounce_timer:stop()
      grp.debounce_timer:close()
    end)
    grp.debounce_timer = nil
  end
  if grp and grp.pulse_timer then
    pcall(function()
      grp.pulse_timer:stop()
      grp.pulse_timer:close()
    end)
    grp.pulse_timer = nil
  end
end

local function unbind_member_keys(buf)
  if not is_valid_buf(buf) then
    return
  end
  for _, g in pairs(groups_by_id) do
    for _, m in ipairs(g.members or {}) do
      if m.buf == buf then
        return
      end
    end
  end
  for _, lhs in ipairs({ "<S-l>", "<S-h>", "]g", "[g", "<leader>pz" }) do
    pcall(vim.keymap.del, "n", lhs, { buffer = buf })
  end
  for _, lhs in ipairs({ "<M-]>", "<M-[>" }) do
    pcall(vim.keymap.del, "n", lhs, { buffer = buf })
    pcall(vim.keymap.del, "t", lhs, { buffer = buf })
  end
end

local function cleanup_group(group_id)
  local grp = groups_by_id[group_id]
  if not grp then
    return
  end
  local prev_members = grp.members or {}
  stop_watcher(grp)
  if grp.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, grp.augroup)
    grp.augroup = nil
  end
  if grp.win and win_to_group[grp.win] == group_id then
    win_to_group[grp.win] = nil
  end
  for _, w in ipairs(grp.extra_wins or {}) do
    if win_to_group[w] == group_id then
      win_to_group[w] = nil
    end
  end
  groups_by_id[group_id] = nil
  for _, m in ipairs(prev_members) do
    unbind_member_keys(m.buf)
  end
end

local function prune_invalid_groups()
  for id, grp in pairs(groups_by_id) do
    if not is_valid_win(grp.win) then
      cleanup_group(id)
    end
  end
end

local function refresh_winbar(win)
  if type(vim.v.exiting) == "number" then
    return
  end
  if win and is_valid_win(win) then
    local wb = package.loaded["avim.ui.winbar"]
    if type(wb) == "table" and type(wb.sync_win) == "function" then
      wb.sync_win(win)
    end
  end
  pcall(vim.cmd, "redrawstatus")
end

---Detach any PaneGroup attached to `win` (e.g. when switching workspace modes in-place).
---@param win integer
function M.detach(win)
  local gid = win and win_to_group[win] or nil
  if gid then
    cleanup_group(gid)
    refresh_winbar(win)
  end
end

---Find the PaneGroup owning `win` (defaults to current window).
---@param win? integer
---@return table|nil
function M.for_win(win)
  win = (not win or win == 0) and vim.api.nvim_get_current_win() or win
  local gid = win_to_group[win]
  if not gid then
    return nil
  end
  local grp = groups_by_id[gid]
  if not grp or not is_valid_win(grp.win) then
    cleanup_group(gid)
    return nil
  end
  return grp
end

---Find the PaneGroup (across any tabpage) containing `bufnr` as a member.
---@param bufnr integer
---@return { group: table, group_id: integer, member_idx: integer, win: integer, tab: integer, title: string|nil, kind: string }|nil
function M.find_buf(bufnr)
  if not is_valid_buf(bufnr) then
    return nil
  end
  prune_invalid_groups()
  local cur_tab = vim.api.nvim_get_current_tabpage()
  local fallback = nil
  for id, grp in pairs(groups_by_id) do
    if is_valid_win(grp.win) then
      for idx, m in ipairs(grp.members or {}) do
        if m.buf == bufnr then
          local ok_t, tab = pcall(vim.api.nvim_win_get_tabpage, grp.win)
          if ok_t and vim.api.nvim_tabpage_is_valid(tab) then
            local hit = {
              group = grp,
              group_id = id,
              member_idx = idx,
              win = grp.win,
              tab = tab,
              title = grp.title,
              kind = grp.kind,
            }
            if tab == cur_tab then
              return hit
            end
            if not fallback then
              fallback = hit
            end
          end
        end
      end
    end
  end
  return fallback
end

local function make_waiting_buf(rel_path)
  local buf = board.create_scratch("avim-docs-waiting")
  local ns = vim.api.nvim_create_namespace("avim_pg_wait_" .. buf)
  local lines = {
    "",
    "",
    ("   Waiting for %s …"):format(rel_path),
    "",
    "   This pane updates live as soon as the Agent writes the file.",
    "   Switch pills with ⇧H / ⇧L or click the header · <leader>pz to split-expand.",
  }
  local spans = {
    [3] = { { hl = "AVimTitle", start_col = 3, end_col = #lines[3] } },
    [5] = { { hl = "AVimMuted", start_col = 3, end_col = #lines[5] } },
    [6] = { { hl = "AVimMuted", start_col = 3, end_col = #lines[6] } },
  }
  board.render(buf, ns, lines, spans)
  return buf
end

local function ensure_file_member_buf(member)
  if member.path and vim.fn.filereadable(member.path) == 1 then
    if is_valid_buf(member.buf) and vim.bo[member.buf].buftype == "" then
      member.status = "ready"
      return member.buf
    end
    local buf = vim.fn.bufadd(member.path)
    pcall(vim.fn.bufload, buf)
    vim.bo[buf].buflisted = true
    member.buf = buf
    member.status = "ready"
    return buf
  end
  member.status = "waiting"
  if not is_valid_buf(member.buf) or vim.bo[member.buf].buftype == "" then
    member.buf = make_waiting_buf(member.label)
  end
  return member.buf
end

local function bind_member_keys(grp, buf)
  if not is_valid_buf(buf) then
    return
  end
  local bopts = { buffer = buf, silent = true, nowait = true }
  local gid = grp.id
  vim.keymap.set("n", "<S-l>", function() M.step(gid, 1) end, vim.tbl_extend("force", bopts, { desc = "Next pill in pane" }))
  vim.keymap.set("n", "<S-h>", function() M.step(gid, -1) end, vim.tbl_extend("force", bopts, { desc = "Prev pill in pane" }))
  vim.keymap.set("n", "]g", function() M.step(gid, 1) end, vim.tbl_extend("force", bopts, { desc = "Next pill in pane" }))
  vim.keymap.set("n", "[g", function() M.step(gid, -1) end, vim.tbl_extend("force", bopts, { desc = "Prev pill in pane" }))
  vim.keymap.set({ "n", "t" }, "<M-]>", function()
    if vim.api.nvim_get_mode().mode == "t" then
      pcall(vim.cmd, "stopinsert")
    end
    M.step(gid, 1)
  end, vim.tbl_extend("force", bopts, { desc = "Next pill in pane" }))
  vim.keymap.set({ "n", "t" }, "<M-[>", function()
    if vim.api.nvim_get_mode().mode == "t" then
      pcall(vim.cmd, "stopinsert")
    end
    M.step(gid, -1)
  end, vim.tbl_extend("force", bopts, { desc = "Prev pill in pane" }))
  vim.keymap.set("n", "<leader>pz", function() M.toggle_expand(gid) end, vim.tbl_extend("force", bopts, { desc = "Expand / collapse pane group" }))
end

---Select member `idx` inside PaneGroup `group_id`.
---@param group_id integer
---@param idx integer
---@return boolean
function M.select(group_id, idx)
  local grp = groups_by_id[group_id]
  if not grp or not is_valid_win(grp.win) or #grp.members == 0 then
    return false
  end
  idx = ((idx - 1) % #grp.members) + 1
  local member = grp.members[idx]
  if not member then
    return false
  end
  grp.active = idx
  member.updated = false

  local prev_restoring = grp._restoring
  grp._restoring = true
  local buf
  if grp.kind == "docs" then
    buf = ensure_file_member_buf(member)
  else
    buf = member.buf
  end
  if not is_valid_buf(buf) then
    grp._restoring = prev_restoring
    return false
  end

  vim.api.nvim_win_set_buf(grp.win, buf)
  grp._restoring = prev_restoring
  bind_member_keys(grp, buf)
  if grp.kind == "agent" then
    agent.mark_focused(buf)
  else
    local is_wait = vim.bo[buf].filetype == "avim-docs-waiting"
    vim.wo[grp.win].number = not is_wait
    vim.wo[grp.win].relativenumber = false
    vim.wo[grp.win].signcolumn = is_wait and "no" or "yes"
    vim.wo[grp.win].wrap = true
  end

  refresh_winbar(grp.win)
  return true
end

---Cycle to next/previous member inside PaneGroup `group_id`.
---@param group_id integer
---@param delta integer
---@return boolean
function M.step(group_id, delta)
  local grp = groups_by_id[group_id]
  if not grp or #grp.members <= 1 then
    return false
  end
  return M.select(group_id, grp.active + (delta or 1))
end

local function prune_extra_wins(grp, remove_win)
  if not grp then
    return
  end
  local kept = {}
  for _, w in ipairs(grp.extra_wins or {}) do
    if w == remove_win or not is_valid_win(w) then
      if win_to_group[w] == grp.id then
        win_to_group[w] = nil
      end
    else
      kept[#kept + 1] = w
    end
  end
  grp.extra_wins = kept
  grp.expanded = #kept > 0
end

---Toggle between single tabbed Pane Group window and stacked/split member windows.
---@param group_id integer
---@return boolean expanded
function M.toggle_expand(group_id)
  local grp = groups_by_id[group_id]
  if not grp or not is_valid_win(grp.win) then
    return false
  end

  prune_extra_wins(grp)
  if grp.expanded then
    for _, w in ipairs(grp.extra_wins or {}) do
      win_to_group[w] = nil
      if is_valid_win(w) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
        pcall(vim.api.nvim_win_close, w, false)
      end
    end
    grp.extra_wins = {}
    grp.expanded = false
    if is_valid_win(grp.win) then
      vim.api.nvim_set_current_win(grp.win)
    end
    refresh_winbar(grp.win)
    return false
  end

  -- Collect other valid members (skip missing docs when real docs exist)
  local extras = {}
  for i, m in ipairs(grp.members) do
    if i ~= grp.active then
      if grp.kind == "docs" then
        if m.path and vim.fn.filereadable(m.path) == 1 then
          extras[#extras + 1] = m
        end
      elseif is_valid_buf(m.buf) then
        extras[#extras + 1] = m
      end
    end
    if #extras >= 2 then
      break
    end
  end
  if #extras == 0 then
    vim.notify("aVim: no other active pane in this group to expand", vim.log.levels.INFO)
    return false
  end

  local prev_win = vim.api.nvim_get_current_win()
  local anchor = grp.win
  grp.extra_wins = {}
  for _, m in ipairs(extras) do
    local b = grp.kind == "docs" and ensure_file_member_buf(m) or m.buf
    if is_valid_buf(b) and is_valid_win(anchor) then
      vim.api.nvim_set_current_win(anchor)
      vim.cmd("belowright split")
      local nw = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(nw, b)
      bind_member_keys(grp, b)
      win_to_group[nw] = grp.id
      grp.extra_wins[#grp.extra_wins + 1] = nw
      anchor = nw
    end
  end
  grp.expanded = #grp.extra_wins > 0
  if is_valid_win(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
  refresh_winbar(grp.win)
  for _, w in ipairs(grp.extra_wins) do
    refresh_winbar(w)
  end
  return grp.expanded
end

local SPAWN_FLASH_MS = 900
local PULSE_INTERVAL_MS = 450

local function now_ms()
  local uv = vim.uv or vim.loop
  return uv and uv.now() or (os.time() * 1000)
end

---Resolve the dot glyph, dot highlight, and label highlight for an Agent Pane Group member.
---States: spawn flash (first 900ms) -> working breathing light (`st.busy`) -> idle -> done / error.
---@param member table
---@param is_active boolean
---@param focused boolean
---@param pulse_phase integer
---@return string dot, string dot_hl, string label_hl
local function agent_member_style(member, is_active, focused, pulse_phase)
  local base_hl = focused and "AVimWinbar" or "AVimWinbarNC"
  local pill_hl = is_active and (focused and "AVimStatusProjBar" or "AVimWinbar") or base_hl
  local prefix
  if is_active and focused then
    prefix = "AVimWinbarPill"
  elseif focused then
    prefix = "AVimWinbarAgent"
  else
    prefix = "AVimWinbarNC"
  end

  local st = is_valid_buf(member.buf) and agent.status(member.buf) or nil
  if st and st.status == "exited" then
    local failed = st.exit_code ~= nil and st.exit_code ~= 0
    if failed then
      return "✕", prefix .. "Err", pill_hl
    end
    return "✓", prefix .. "Done", pill_hl
  end

  local spawn_age = type(member.spawned_at) == "number" and (now_ms() - member.spawned_at) or nil
  if spawn_age ~= nil and spawn_age >= 0 and spawn_age < SPAWN_FLASH_MS then
    if spawn_age < 300 then
      return "✦", prefix .. "Spawn", prefix .. "Spawn"
    elseif spawn_age < 600 then
      return "◉", prefix .. "Spawn", prefix .. "Spawn"
    end
    return "●", prefix .. "BusyBright", pill_hl
  end

  if st and st.busy == true then
    local bright = (pulse_phase % 2) == 0
    if bright then
      return "●", prefix .. "BusyBright", pill_hl
    end
    return "◉", prefix .. "BusyDim", pill_hl
  end

  return (is_active and "●" or "○"), pill_hl, pill_hl
end

local function group_needs_pulse(grp)
  if not grp or grp.kind ~= "agent" or not is_valid_win(grp.win) then
    return false
  end
  local t = now_ms()
  for _, m in ipairs(grp.members) do
    if type(m.spawned_at) == "number" and (t - m.spawned_at) < SPAWN_FLASH_MS then
      return true
    end
    local st = is_valid_buf(m.buf) and agent.status(m.buf) or nil
    if st and st.status == "running" and st.busy == true then
      return true
    end
  end
  return false
end

local function ensure_pulse_timer(grp)
  if not grp or grp.kind ~= "agent" or #vim.api.nvim_list_uis() == 0 then
    return
  end
  if not group_needs_pulse(grp) then
    if grp.pulse_timer then
      pcall(function()
        grp.pulse_timer:stop()
        grp.pulse_timer:close()
      end)
      grp.pulse_timer = nil
    end
    return
  end
  if grp.pulse_timer then
    return
  end
  local uv = vim.uv or vim.loop
  if not (uv and type(uv.new_timer) == "function") then
    return
  end
  local timer = uv.new_timer()
  grp.pulse_timer = timer
  local gid = grp.id
  pcall(function()
    timer:start(PULSE_INTERVAL_MS, PULSE_INTERVAL_MS, vim.schedule_wrap(function()
      local g = groups_by_id[gid]
      if type(vim.v.exiting) == "number" or not g or not group_needs_pulse(g) then
        if g and g.pulse_timer == timer then
          g.pulse_timer = nil
        end
        pcall(function()
          timer:stop()
          timer:close()
        end)
        refresh_winbar()
        return
      end
      g.pulse_phase = ((g.pulse_phase or 0) + 1) % 4
      refresh_winbar()
    end))
  end)
end

---Replace an existing member's buffer in-place (e.g. after restarting an Agent inside a PaneGroup)
---without tearing down the group or losing its pill slot.
---@param group_id integer
---@param old_buf integer
---@param new_buf integer
---@param label? string
---@return boolean
function M.replace_member(group_id, old_buf, new_buf, label)
  local grp = groups_by_id[group_id]
  if not grp or not is_valid_buf(new_buf) then
    return false
  end
  local replaced_idx = nil
  for i, m in ipairs(grp.members or {}) do
    if m.buf == old_buf then
      m.id = "buf:" .. tostring(new_buf)
      m.buf = new_buf
      m.status = "running"
      if type(label) == "string" and label ~= "" then
        m.label = label
      end
      replaced_idx = i
      break
    end
  end
  grp._restoring = nil
  if not replaced_idx then
    return false
  end
  if is_valid_win(grp.win) and vim.api.nvim_win_get_buf(grp.win) == new_buf then
    grp.active = replaced_idx
  end
  if old_buf ~= new_buf then
    unbind_member_keys(old_buf)
  end
  bind_member_keys(grp, new_buf)
  ensure_pulse_timer(grp)
  refresh_winbar(grp.win)
  for _, ew in ipairs(grp.extra_wins or {}) do
    refresh_winbar(ew)
  end
  return true
end

---Render the clickable Winbar pill strip for a Pane Group window (consumed by `avim.ui.winbar`).
---@param win integer
---@return string|nil
function M.render_winbar(win)
  local grp = M.for_win(win)
  if not grp then
    return nil
  end
  local cur_buf = is_valid_win(win) and vim.api.nvim_win_get_buf(win) or nil
  if cur_buf then
    local owns_cur = false
    for _, m in ipairs(grp.members) do
      if m.buf == cur_buf then
        owns_cur = true
        break
      end
    end
    if not owns_cur then
      if grp._restoring then
        return nil
      end
      -- Never tear down augroups or libuv handles synchronously inside %! winbar evaluation.
      win_to_group[win] = nil
      if win == grp.win then
        local gid = grp.id
        vim.schedule(function()
          cleanup_group(gid)
        end)
      else
        prune_extra_wins(grp, win)
      end
      return nil
    end
  end
  local focused = (win == vim.api.nvim_get_current_win())
  local agent_normal = false
  if focused and grp.kind == "agent" and cur_buf and vim.bo[cur_buf].buftype == "terminal" then
    local st = agent.status(cur_buf)
    agent_normal = (st ~= nil and st.status == "running" and vim.api.nvim_get_mode().mode ~= "t")
  end
  local base_hl = agent_normal and "AVimWinbarAgentNormal" or (focused and "AVimWinbar" or "AVimWinbarNC")
  local parts = { "%#" .. base_hl .. "# " }
  local used_w = 1
  local phase = grp.pulse_phase or 0

  for i, m in ipairs(grp.members) do
    local is_active = (win == grp.win and i == grp.active) or (win ~= grp.win and cur_buf and m.buf == cur_buf)
    local dot, dot_hl, label_hl
    if grp.kind == "agent" then
      dot, dot_hl, label_hl = agent_member_style(m, is_active, focused, phase)
      if agent_normal then
        dot_hl = base_hl
        label_hl = base_hl
      end
    else
      if m.status == "waiting" then
        dot = "·"
      elseif m.updated then
        dot = "✦"
      else
        dot = is_active and "●" or "○"
      end
      local pill_hl = is_active and (focused and "AVimStatusProjBar" or "AVimWinbar") or base_hl
      dot_hl = pill_hl
      label_hl = pill_hl
    end

    -- Encode (group_id * 100 + idx) into click minwid so mouse clicks jump straight to that member
    local click_id = grp.id * 100 + i
    local pill_lbl = tostring(m.label or "")
    if grp.kind == "agent" and is_valid_buf(m.buf) and agent.watch_status(m.buf) ~= nil then
      pill_lbl = pill_lbl .. " " .. icons.get("watch")
    end
    parts[#parts + 1] = ("%%%d@v:lua._avim_pane_group_click@%%#%s# %s %%#%s#%s %%X%%#%s#"):format(
      click_id,
      dot_hl,
      dot,
      label_hl,
      esc(pill_lbl),
      base_hl
    )
    used_w = used_w + vim.fn.strdisplaywidth(dot) + vim.fn.strdisplaywidth(pill_lbl) + 3
    if i < #grp.members then
      parts[#parts + 1] = " "
      used_w = used_w + 1
    end
  end

  local mode_badge = ""
  if agent_normal then
    local mode = vim.api.nvim_get_mode().mode
    local is_visual = mode:sub(1, 1):lower() == "v" or mode == "\22"
    mode_badge = is_visual and " VISUAL " or " NORMAL · i to type "
  end
  local title = (not agent_normal and focused and grp.title and grp.title ~= "") and (" " .. esc(grp.title) .. " ") or ""
  local win_w = is_valid_win(win) and vim.api.nvim_win_get_width(win) or 80
  if mode_badge ~= "" then
    local short_badge = mode_badge == " VISUAL " and " VISUAL " or " NORMAL "
    local badge_txt = (used_w + vim.fn.strdisplaywidth(mode_badge) + 2) <= win_w and mode_badge or short_badge
    parts[#parts + 1] = "%=" .. "%#" .. base_hl .. "#" .. badge_txt
  elseif title ~= "" and (used_w + vim.fn.strdisplaywidth(title) + 2) <= win_w then
    parts[#parts + 1] = "%=" .. "%#" .. base_hl .. "#" .. title
  else
    parts[#parts + 1] = "%=" .. "%#" .. base_hl .. "#"
  end
  return table.concat(parts)
end

local function ensure_global_click_handler()
  if global_wired then
    return
  end
  global_wired = true
  _G._avim_pane_group_click = function(minwid)
    local gid = math.floor((tonumber(minwid) or 0) / 100)
    local idx = (tonumber(minwid) or 0) % 100
    local grp = groups_by_id[gid]
    if grp and is_valid_win(grp.win) and idx >= 1 then
      vim.api.nvim_set_current_win(grp.win)
      M.select(gid, idx)
    end
  end
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("avim_pane_group_leave", { clear = true }),
    once = true,
    callback = function()
      for _, grp in pairs(groups_by_id) do
        stop_watcher(grp)
      end
    end,
  })
end

local function sync_docs_group(grp)
  if type(vim.v.exiting) == "number" or not grp or groups_by_id[grp.id] ~= grp or not is_valid_win(grp.win) then
    return
  end
  local switched = false
  local active_member = grp.members[grp.active]
  local active_was_waiting = active_member and active_member.status == "waiting"

  local prev_restoring = grp._restoring
  grp._restoring = true
  for i, m in ipairs(grp.members) do
    local readable = m.path and vim.fn.filereadable(m.path) == 1
    if readable then
      local was_waiting = (m.status == "waiting")
      local buf = ensure_file_member_buf(m)
      if was_waiting then
        if active_was_waiting and not switched then
          grp.active = i
          vim.api.nvim_win_set_buf(grp.win, buf)
          bind_member_keys(grp, buf)
          vim.wo[grp.win].number = true
          vim.wo[grp.win].relativenumber = false
          vim.wo[grp.win].signcolumn = "yes"
          vim.wo[grp.win].wrap = true
          switched = true
        elseif i ~= grp.active then
          m.updated = true
        end
      elseif is_valid_buf(buf) then
        pcall(vim.api.nvim_buf_call, buf, function()
          vim.cmd("silent! checktime")
        end)
        if i ~= grp.active then
          m.updated = true
        end
      end
    end
  end
  grp._restoring = prev_restoring
  refresh_winbar(grp.win)
end

local function is_abs_path(p)
  return type(p) == "string" and (p:match("^/") ~= nil or p:match("^%a:[/\\]") ~= nil or p:match("^\\\\") ~= nil)
end

---Open a Live Docs Preview Pane Group (`spec.md` / `AGENTS.md` / `README.md`, or custom
---relative/absolute paths and `{ path, label }` descriptors) inside `win`.
---Never writes blank junk files to disk; uses `uv.fs_event` to load & auto-refresh files the moment they appear.
---@param win integer
---@param root string
---@param rel_paths? (string|{ path: string, label?: string })[]
---@return table group
function M.open_docs_group(win, root, rel_paths)
  ensure_global_click_handler()
  prune_invalid_groups()

  root = platform.normalize(root)
  if type(rel_paths) ~= "table" or #rel_paths == 0 then
    local has_git = vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
    rel_paths = has_git and { "spec.md", "AGENTS.md", "README.md" } or { "spec.md", "AGENTS.md" }
  end

  next_id = next_id + 1
  local gid = next_id
  local members = {}
  local first_ready = 1
  local found_ready = false
  local dirs_to_watch = {}
  for i, item in ipairs(rel_paths) do
    local raw_path = type(item) == "table" and item.path or item
    local abs = is_abs_path(raw_path) and platform.normalize(raw_path) or platform.normalize(root .. "/" .. raw_path)
    local label = (type(item) == "table" and type(item.label) == "string" and item.label ~= "") and item.label
      or (is_abs_path(raw_path) and vim.fs.basename(abs) or tostring(raw_path))
    local exists = vim.fn.filereadable(abs) == 1
    if exists and not found_ready then
      first_ready = i
      found_ready = true
    end
    members[#members + 1] = {
      id = raw_path,
      label = label,
      path = abs,
      kind = "file",
      status = exists and "ready" or "waiting",
      updated = false,
      buf = nil,
    }
    local dir = platform.normalize(vim.fs.dirname(abs))
    local base = vim.fs.basename(abs):lower()
    dirs_to_watch[dir] = dirs_to_watch[dir] or {}
    dirs_to_watch[dir][base] = true
  end

  local grp = {
    id = gid,
    kind = "docs",
    title = "Live Docs",
    root = root,
    win = win,
    members = members,
    active = first_ready,
    expanded = false,
    extra_wins = {},
    watchers = {},
    augroup = vim.api.nvim_create_augroup("avim_pane_group_" .. gid, { clear = true }),
  }
  if win_to_group[win] then
    cleanup_group(win_to_group[win])
  end
  groups_by_id[gid] = grp
  win_to_group[win] = gid

  M.select(gid, first_ready)

  -- Watch each member's parent directory so newly written files (project or state-isolated logs) load automatically
  local uv = vim.uv or vim.loop
  if uv and type(uv.new_fs_event) == "function" then
    local timer = uv.new_timer()
    grp.debounce_timer = timer
    for dir, wanted in pairs(dirs_to_watch) do
      if vim.fn.isdirectory(dir) == 1 then
        local watcher = uv.new_fs_event()
        grp.watchers[#grp.watchers + 1] = watcher
        pcall(function()
          watcher:start(dir, {}, function(err, fname)
            if err or not fname or not wanted[tostring(fname):lower()] then
              return
            end
            if groups_by_id[gid] ~= grp or type(vim.v.exiting) == "number" then
              return
            end
            pcall(function()
              if timer:is_closing() then
                return
              end
              timer:stop()
              timer:start(120, 0, vim.schedule_wrap(function()
                sync_docs_group(grp)
              end))
            end)
          end)
        end)
      end
    end
  end

  local function wire_detach_on_foreign_buf()
    vim.api.nvim_create_autocmd("BufWinEnter", {
      group = grp.augroup,
      callback = function(ev)
        if type(vim.v.exiting) == "number" or groups_by_id[gid] ~= grp or grp._restoring then
          return
        end
        if vim.api.nvim_get_current_win() ~= grp.win then
          return
        end
        local b = ev.buf
        for _, m in ipairs(grp.members) do
          if m.buf == b then
            return
          end
        end
        vim.schedule(function()
          if type(vim.v.exiting) == "number" or groups_by_id[gid] ~= grp or grp._restoring then
            return
          end
          if not is_valid_win(grp.win) then
            cleanup_group(gid)
            return
          end
          local cur_b = vim.api.nvim_win_get_buf(grp.win)
          for _, m in ipairs(grp.members) do
            if m.buf == cur_b then
              return
            end
          end
          cleanup_group(gid)
        end)
      end,
    })
  end

  wire_detach_on_foreign_buf()
  vim.api.nvim_create_autocmd("FocusGained", {
    group = grp.augroup,
    callback = function()
      sync_docs_group(grp)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = grp.augroup,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed == grp.win then
        cleanup_group(gid)
      elseif closed then
        prune_extra_wins(grp, closed)
      end
    end,
  })

  return grp
end

---Attach an Agent Pane Group to `win` starting with `primary_buf`.
---When `opts.auto_adopt ~= false`, automatically adds hidden spawned helper Agents in the same `root` to the Winbar strip.
---@param win integer
---@param primary_buf integer
---@param opts? { root?: string, label?: string, title?: string, auto_adopt?: boolean, companion_bufs?: integer[] }
---@return table group
function M.attach_agent_group(win, primary_buf, opts)
  opts = opts or {}
  local auto_adopt = opts.auto_adopt ~= false
  ensure_global_click_handler()
  prune_invalid_groups()

  local root = platform.normalize(opts.root or vim.fn.getcwd())
  local root_key = platform.path_key(root)
  local st = agent.status(primary_buf)
  local primary_label = opts.label or ((st and st.profile) and ("Main · " .. st.profile) or "Agent")

  -- Idempotent update when re-attaching to a window that already owns an Agent Pane Group
  local existing = M.for_win(win)
  if existing and existing.kind == "agent" then
    if opts.title then
      existing.title = opts.title
    end
    if opts.auto_adopt ~= nil then
      existing.auto_adopt = auto_adopt
    end
    existing.root = root
    local found_idx = nil
    for i, m in ipairs(existing.members) do
      if m.buf == primary_buf then
        found_idx = i
        if opts.label then
          m.label = primary_label
        end
        break
      end
    end
    if not found_idx then
      existing.members[#existing.members + 1] = {
        id = "buf:" .. tostring(primary_buf),
        label = primary_label,
        buf = primary_buf,
        kind = "agent",
        status = "running",
      }
      found_idx = #existing.members
    end
    existing.active = found_idx
    bind_member_keys(existing, primary_buf)
    if type(opts.companion_bufs) == "table" then
      for _, cb in ipairs(opts.companion_bufs) do
        if is_valid_buf(cb) and cb ~= primary_buf and not agent.is_watcher(cb) then
          local seen_cb = false
          for _, m in ipairs(existing.members) do
            if m.buf == cb then
              seen_cb = true
              break
            end
          end
          if not seen_cb then
            local cst = agent.status(cb)
            local cprof = (cst and cst.profile) or "agent"
            local crole = vim.b[cb].avim_agent_role
            local clbl = ((type(crole) == "string" and crole ~= "") and crole:gsub("^%l", string.upper) or "Sub") .. " · " .. cprof
            existing.members[#existing.members + 1] = {
              id = "buf:" .. tostring(cb),
              label = clbl,
              buf = cb,
              kind = "agent",
              status = "running",
            }
            bind_member_keys(existing, cb)
          end
        end
      end
    end
    ensure_pulse_timer(existing)
    refresh_winbar(win)
    return existing
  end

  next_id = next_id + 1
  local gid = next_id
  local initial_members = {}
  local initial_active = 1
  if type(opts.prepend_buf) == "number" and opts.prepend_buf ~= primary_buf and is_valid_buf(opts.prepend_buf) then
    local pst = agent.status(opts.prepend_buf)
    local plabel = opts.prepend_label or ((pst and pst.profile) or "Agent")
    initial_members[#initial_members + 1] = {
      id = "buf:" .. tostring(opts.prepend_buf),
      label = plabel,
      buf = opts.prepend_buf,
      kind = "agent",
      status = "running",
    }
    initial_active = 2
  end
  initial_members[#initial_members + 1] = {
    id = "buf:" .. tostring(primary_buf),
    label = primary_label,
    buf = primary_buf,
    kind = "agent",
    status = "running",
  }
  local grp = {
    id = gid,
    kind = "agent",
    title = opts.title or "Agents",
    auto_adopt = auto_adopt,
    root = root,
    win = win,
    members = initial_members,
    active = initial_active,
    expanded = false,
    extra_wins = {},
    augroup = vim.api.nvim_create_augroup("avim_pane_group_" .. gid, { clear = true }),
  }
  if win_to_group[win] then
    cleanup_group(win_to_group[win])
  end
  groups_by_id[gid] = grp
  win_to_group[win] = gid

  for _, m in ipairs(grp.members) do
    bind_member_keys(grp, m.buf)
  end
  refresh_winbar(win)

  local function has_buf(bufnr)
    for _, m in ipairs(grp.members) do
      if m.buf == bufnr then
        return true
      end
    end
    return false
  end

  local function prune_dead_members()
    local removed = false
    for i = #grp.members, 1, -1 do
      if grp.members[i].kind == "agent" and not is_valid_buf(grp.members[i].buf) then
        table.remove(grp.members, i)
        if i < grp.active then
          grp.active = grp.active - 1
        end
        removed = true
      end
    end
    if removed then
      if #grp.members == 0 then
        cleanup_group(gid)
        return true
      end
      grp.active = math.max(1, math.min(#grp.members, grp.active))
    end
    return removed
  end

  local function remove_member_buf(target_buf)
    if type(target_buf) ~= "number" or not has_buf(target_buf) then
      return false
    end
    local was_active = grp.members[grp.active] and grp.members[grp.active].buf == target_buf
    for i = #grp.members, 1, -1 do
      if grp.members[i].buf == target_buf then
        table.remove(grp.members, i)
        if i < grp.active then
          grp.active = grp.active - 1
        end
      end
    end
    unbind_member_keys(target_buf)
    if #grp.members == 0 then
      cleanup_group(gid)
      return true
    end
    grp.active = math.max(1, math.min(#grp.members, grp.active))
    ensure_pulse_timer(grp)
    if was_active and #grp.members >= 1 then
      grp._restoring = true
      vim.schedule(function()
        if type(vim.v.exiting) ~= "number" and groups_by_id[gid] == grp then
          grp._restoring = nil
          M.select(gid, grp.active)
        end
      end)
    else
      refresh_winbar(grp.win)
    end
    return true
  end

  local function resolve_sub_role(bufnr, prof)
    local explicit = vim.b[bufnr].avim_agent_role
    if type(explicit) == "string" and explicit ~= "" then
      return explicit:gsub("^%l", string.upper)
    end
    local ok_r, roles_mod = pcall(require, "avim.agent.roles")
    if ok_r and type(roles_mod) == "table" and type(roles_mod.snapshot) == "function" then
      local snap = roles_mod.snapshot()
      local rmap = type(snap) == "table" and type(snap.roles) == "table" and snap.roles or {}
      for _, rk in ipairs({ "helper", "auditor", "worker" }) do
        if rmap[rk] == prof then
          return rk:gsub("^%l", string.upper)
        end
      end
    end
    return "Sub"
  end

  local function add_helper_buf(bufnr, profile)
    if not is_valid_buf(bufnr) or has_buf(bufnr) or agent.is_watcher(bufnr) then
      return
    end
    -- Visible sub-agents already own their own split pane & Winbar; only fold hidden background
    -- helpers into the primary Agent Pane Group so Winbar pills never duplicate open splits.
    local shown = vim.fn.win_findbuf(bufnr)
    if type(shown) == "table" and #shown > 0 then
      return
    end
    local meta = agent.status(bufnr)
    local cwd = meta and meta.cwd or nil
    if cwd and platform.path_key(cwd) ~= root_key and not platform.is_subpath(cwd, root) then
      return
    end
    local prof = profile or (meta and meta.profile) or "agent"
    local lbl = resolve_sub_role(bufnr, prof) .. " · " .. prof
    grp.members[#grp.members + 1] = {
      id = "buf:" .. tostring(bufnr),
      label = lbl,
      buf = bufnr,
      kind = "agent",
      status = "running",
      spawned_at = now_ms(),
    }
    bind_member_keys(grp, bufnr)
    ensure_pulse_timer(grp)
    refresh_winbar(grp.win)
  end

  if type(opts.companion_bufs) == "table" then
    for _, cb in ipairs(opts.companion_bufs) do
      if type(cb) == "number" and cb ~= primary_buf then
        add_helper_buf(cb)
      end
    end
  end

  ensure_pulse_timer(grp)

  vim.api.nvim_create_autocmd("User", {
    group = grp.augroup,
    pattern = { "AgentBufferOpen", "AgentBufferActivity", "AgentBufferExit", "AgentBufferClosed", "AgentPowersWatchChanged" },
    callback = function(ev)
      if type(vim.v.exiting) == "number" then
        return
      end
      local data = ev.data or {}
      if ev.match == "AgentBufferOpen" and type(data.bufnr) == "number" then
        if grp.auto_adopt ~= false then
          vim.schedule(function()
            if groups_by_id[gid] then
              add_helper_buf(data.bufnr, data.profile)
            end
          end)
        end
      elseif ev.match == "AgentBufferActivity" then
        ensure_pulse_timer(grp)
        refresh_winbar()
      elseif ev.match == "AgentBufferExit" and type(data.bufnr) == "number" then
        prune_dead_members()
        if
          groups_by_id[gid] == grp
          and data.exit_code == 0
          and #grp.members > 1
          and is_valid_win(grp.win)
          and vim.api.nvim_win_get_buf(grp.win) == data.bufnr
        then
          local next_idx = nil
          for i, m in ipairs(grp.members) do
            if m.buf ~= data.bufnr and is_valid_buf(m.buf) then
              next_idx = i
              break
            end
          end
          if next_idx then
            M.select(gid, next_idx)
          end
        end
        if groups_by_id[gid] == grp then
          ensure_pulse_timer(grp)
          refresh_winbar(grp.win)
        end
      elseif ev.match == "AgentBufferClosed" and type(data.bufnr) == "number" then
        if not remove_member_buf(data.bufnr) then
          prune_dead_members()
          ensure_pulse_timer(grp)
          refresh_winbar(grp.win)
        end
      else
        prune_dead_members()
        ensure_pulse_timer(grp)
        refresh_winbar(grp.win)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = grp.augroup,
    callback = function(ev)
      if type(vim.v.exiting) == "number" then
        return
      end
      remove_member_buf(ev.buf)
    end,
  })

  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = grp.augroup,
    callback = function(ev)
      if type(vim.v.exiting) == "number" or groups_by_id[gid] ~= grp or grp._restoring then
        return
      end
      if vim.api.nvim_get_current_win() ~= grp.win or has_buf(ev.buf) then
        return
      end
      vim.schedule(function()
        if type(vim.v.exiting) == "number" or groups_by_id[gid] ~= grp or grp._restoring then
          return
        end
        if not is_valid_win(grp.win) or not has_buf(vim.api.nvim_win_get_buf(grp.win)) then
          cleanup_group(gid)
        end
      end)
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = grp.augroup,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed == grp.win then
        cleanup_group(gid)
      elseif closed then
        prune_extra_wins(grp, closed)
      end
    end,
  })

  return grp
end

---Reset all active Pane Groups cleanly (used in tests).
function M._reset_for_test()
  for id in pairs(groups_by_id) do
    cleanup_group(id)
  end
end

return M
