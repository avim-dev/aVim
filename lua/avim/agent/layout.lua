-- Tri-state Agent <-> File/Review window layout ergonomics for aVim.
-- Operates strictly on native Neovim buffers and windows (never locks windows with winfixbuf).

local board = require("avim.ui.board")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

-- Per-tabpage layout state so multi-tab sessions never jump across tabs or cross-contaminate zoom buffers.
-- tabpage_id -> { last_code_win = integer|nil, last_code_buf = integer|nil, zoom_code_buf = integer|nil }
local tab_state = {}

local function get_tab_state(tab)
  tab = tab or vim.api.nvim_get_current_tabpage()
  for tid in pairs(tab_state) do
    if not vim.api.nvim_tabpage_is_valid(tid) then
      tab_state[tid] = nil
    end
  end
  local st = tab_state[tab]
  if not st then
    st = {}
    tab_state[tab] = st
  end
  return st
end

function M.is_agent_buf(bufnr)
  local agent = package.loaded["avim.agent"]
  if type(agent) == "table" and type(agent.is_agent_buf) == "function" then
    return agent.is_agent_buf(bufnr)
  end
  return false
end

local function is_floating_win(win)
  local ok, cfg = pcall(vim.api.nvim_win_get_config, win)
  return ok and type(cfg) == "table" and cfg.relative ~= nil and cfg.relative ~= ""
end

local is_sidebar_ft = board.is_sidebar_ft

local function partition_tab_wins()
  local agent_wins, code_wins = {}, {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and not is_floating_win(w) then
      local b = vim.api.nvim_win_get_buf(w)
      if M.is_agent_buf(b) then
        agent_wins[#agent_wins + 1] = w
      elseif not is_sidebar_ft(vim.bo[b].filetype) then
        code_wins[#code_wins + 1] = w
      end
    end
  end
  return agent_wins, code_wins
end

local function win_in_list(target, wins)
  if not target or not vim.api.nvim_win_is_valid(target) then
    return false
  end
  for _, w in ipairs(wins) do
    if w == target then
      return true
    end
  end
  return false
end

function M.track_code_focus(win, buf)
  if not win or not vim.api.nvim_win_is_valid(win) or is_floating_win(win) then
    return
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) or M.is_agent_buf(buf) then
    return
  end
  local ft = vim.bo[buf].filetype
  if ft == "avim-help" or ft == "avim-dashboard" or is_sidebar_ft(ft) then
    return
  end
  local ok_tab, tab = pcall(vim.api.nvim_win_get_tabpage, win)
  if not ok_tab then
    return
  end
  local st = get_tab_state(tab)
  st.last_code_win = win
  st.last_code_buf = buf
end

local function find_restore_code_buf(st)
  local candidates = { st.zoom_code_buf, st.last_code_buf }
  for _, b in ipairs(candidates) do
    if type(b) == "number" and vim.api.nvim_buf_is_valid(b) and not M.is_agent_buf(b) then
      return b
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and not M.is_agent_buf(b) then
      return b
    end
  end
  return nil
end

local function is_code_compatible(item)
  local b = item and item.bufnr
  if type(b) ~= "number" or not vim.api.nvim_buf_is_valid(b) then
    return false
  end
  local wf = vim.b[b].avim_workflow
  if type(wf) == "string" and wf ~= "" then
    return false
  end
  local om = vim.b[b].avim_origin_mode
  return om == nil or om == "" or om == "code"
end

local function preferred_running(agent)
  local items = {}
  for _, item in ipairs(agent.running()) do
    if is_code_compatible(item) then
      items[#items + 1] = item
    end
  end
  if #items == 0 then
    return nil
  end
  local cur_root = project.workspace_root()
  if cur_root then
    local no_cwd_fallback = nil
    for _, item in ipairs(items) do
      if type(item.cwd) == "string" and item.cwd ~= "" then
        if platform.is_subpath(item.cwd, cur_root) then
          return item
        end
      elseif not no_cwd_fallback then
        no_cwd_fallback = item
      end
    end
    return no_cwd_fallback
  end
  return items[1]
end

local function maybe_startinsert()
  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
end

local function close_wins(wins, skip_win)
  for i = #wins, 1, -1 do
    local w = wins[i]
    if w ~= skip_win and vim.api.nvim_win_is_valid(w) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
      pcall(vim.api.nvim_win_close, w, false)
    end
  end
end

local function activate_agent_buf(agent, bufnr, split_cmd)
  if split_cmd then
    vim.cmd(split_cmd .. " " .. bufnr)
  else
    vim.api.nvim_set_current_buf(bufnr)
  end
  agent.mark_focused(bufnr)
  maybe_startinsert()
end

local function open_default_agent(agent, open_opts)
  if type(agent) == "table" and type(agent.open_for_mode) == "function" then
    local tm = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
    local target_mode = (tm == "agent" or tm == "workflow") and tm or "code"
    return agent.open_for_mode(nil, {
      mode = target_mode,
      smods = open_opts and open_opts.smods or nil,
    }) ~= nil
  end
  local ok, ab = pcall(require, "agent-buffer")
  if ok and type(ab.open) == "function" then
    return ab.open(nil, open_opts or {}) ~= nil
  end
  vim.notify("aVim: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
  return false
end

---Toggle Agent workspace visibility in Coding / Review Mode (Split <-> File/Review-only,
---keeping Agent processes alive in background).
---@param agent table
---@return "split"|"code_only"
function M.toggle_agent(agent)
  local tab_mode = vim.t[vim.api.nvim_get_current_tabpage()].avim_mode
  if tab_mode == "agent" then
    vim.notify("aVim: Agent Mode centers on chat — press <leader>lc to switch to Coding Mode", vim.log.levels.INFO)
    return "split"
  end
  if tab_mode == "workflow" then
    vim.notify(
      "aVim: Workflow Mode uses a multi-pane layout — press <leader>pm to zoom a pane or <leader>lc for Coding Mode",
      vim.log.levels.INFO
    )
    return "split"
  end

  local st = get_tab_state()
  local agent_wins, code_wins = partition_tab_wins()

  if #agent_wins > 0 and #code_wins > 0 then
    close_wins(agent_wins)
    local dest = win_in_list(st.last_code_win, code_wins) and st.last_code_win or code_wins[1]
    if dest and vim.api.nvim_win_is_valid(dest) then
      pcall(vim.api.nvim_set_current_win, dest)
    end
    return "code_only"
  end

  if #agent_wins > 0 and #code_wins == 0 then
    local cur_buf = vim.api.nvim_get_current_buf()
    if vim.api.nvim_buf_is_valid(cur_buf) and is_sidebar_ft(vim.bo[cur_buf].filetype) then
      vim.api.nvim_set_current_win(agent_wins[1])
    end
    local keep_win = vim.api.nvim_get_current_win()
    close_wins(agent_wins, keep_win)
    local restore = find_restore_code_buf(st)
    st.zoom_code_buf = nil
    if restore then
      vim.api.nvim_set_current_buf(restore)
    else
      vim.cmd("enew")
    end
    return "code_only"
  end

  M.track_code_focus(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf())
  local dock = package.loaded["avim.ui.agent_dock"]
  local dock_win = (type(dock) == "table" and type(dock.morphable_right_win) == "function")
      and dock.morphable_right_win()
    or nil
  local pref = preferred_running(agent)
  if pref and vim.api.nvim_buf_is_valid(pref.bufnr) then
    if dock_win and vim.api.nvim_win_is_valid(dock_win) then
      vim.api.nvim_set_current_win(dock_win)
      dock.prepare_win_for_agent(dock_win)
      activate_agent_buf(agent, pref.bufnr)
      return "split"
    end
    -- Replace an empty mode placeholder in-place instead of leaving a stray split
    if #code_wins == 1 and vim.api.nvim_win_is_valid(code_wins[1]) then
      local cb = vim.api.nvim_win_get_buf(code_wins[1])
      if vim.api.nvim_buf_is_valid(cb) and vim.bo[cb].filetype == "avim-mode-placeholder" then
        vim.api.nvim_set_current_win(code_wins[1])
        activate_agent_buf(agent, pref.bufnr)
        return "split"
      end
    end
    activate_agent_buf(agent, pref.bufnr, "botright vertical sbuffer")
    return "split"
  end
  if dock_win and vim.api.nvim_win_is_valid(dock_win) then
    vim.api.nvim_set_current_win(dock_win)
    dock.prepare_win_for_agent(dock_win)
    if open_default_agent(agent, { smods = {} }) then
      return "split"
    end
    return "code_only"
  end
  if open_default_agent(agent, { smods = { vertical = true } }) then
    return "split"
  end
  return "code_only"
end

---Toggle Agent-only zoomed view (Agent-only <-> Agent + File/Review split).
---@param agent table
---@return "agent_only"|"split"
function M.toggle_zoom_agent(agent)
  local st = get_tab_state()
  local agent_wins, code_wins = partition_tab_wins()

  -- Never tear apart the 3-pane Diff Review workbench; users can still toggle an Agent split with <leader>a<space>.
  for _, w in ipairs(code_wins) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "avim-review-files" then
      vim.notify(
        "aVim: Agent-only zoom is disabled inside Diff Review tab (use <leader>a␣ to toggle Agent split, or q to close Review)",
        vim.log.levels.INFO
      )
      return "split"
    end
  end

  if #agent_wins >= 1 and #code_wins == 0 then
    local restore = find_restore_code_buf(st)
    st.zoom_code_buf = nil
    if restore then
      vim.cmd("leftabove vertical sbuffer " .. restore)
    else
      vim.cmd("leftabove vertical new")
    end
    return "split"
  end

  local saved_code = nil
  if win_in_list(st.last_code_win, code_wins) then
    saved_code = vim.api.nvim_win_get_buf(st.last_code_win)
  elseif code_wins[1] and vim.api.nvim_win_is_valid(code_wins[1]) then
    saved_code = vim.api.nvim_win_get_buf(code_wins[1])
  end
  st.zoom_code_buf = saved_code

  if #agent_wins > 0 then
    local target_win = agent_wins[1]
    vim.api.nvim_set_current_win(target_win)
    close_wins(code_wins)
    agent.mark_focused(vim.api.nvim_win_get_buf(target_win))
    maybe_startinsert()
    return "agent_only"
  end

  local pref = preferred_running(agent)
  if pref and vim.api.nvim_buf_is_valid(pref.bufnr) then
    local cur = vim.api.nvim_get_current_win()
    activate_agent_buf(agent, pref.bufnr)
    close_wins(code_wins, cur)
    return "agent_only"
  end

  if open_default_agent(agent, {}) then
    close_wins(code_wins, vim.api.nvim_get_current_win())
    return "agent_only"
  end
  st.zoom_code_buf = nil
  return "code_only"
end

---Jump focus directly between the Agent workspace and the File/Review workspace.
---@param agent table
---@return "agent"|"code"
function M.jump_focus(agent)
  local st = get_tab_state()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  local agent_wins, code_wins = partition_tab_wins()

  if M.is_agent_buf(cur_buf) then
    if #code_wins > 0 then
      local dest = win_in_list(st.last_code_win, code_wins) and st.last_code_win or code_wins[1]
      vim.api.nvim_set_current_win(dest)
      pcall(vim.cmd, "stopinsert")
      return "code"
    end
    M.toggle_zoom_agent(agent)
    pcall(vim.cmd, "stopinsert")
    return "code"
  end

  M.track_code_focus(cur_win, cur_buf)
  if #agent_wins > 0 then
    vim.api.nvim_set_current_win(agent_wins[1])
    agent.mark_focused(vim.api.nvim_win_get_buf(agent_wins[1]))
    maybe_startinsert()
    return "agent"
  end
  M.toggle_agent(agent)
  return "agent"
end

local function find_item_idx(items, bufnr)
  for i, item in ipairs(items) do
    if item.bufnr == bufnr then
      return i
    end
  end
  return nil
end

---Cycle through running Agent buffers in stable bufnr order (`delta` = +1 for next, -1 for prev).
---@param agent table
---@param delta? integer
---@return integer|nil bufnr
function M.cycle_running(agent, delta)
  delta = (delta == -1) and -1 or 1
  local items = agent.running()
  if #items == 0 then
    vim.notify("aVim: no running agent buffers (press <leader>a␣ to start one)", vim.log.levels.INFO)
    return nil
  end
  table.sort(items, function(a, b)
    return a.bufnr < b.bufnr
  end)

  local cur_idx = find_item_idx(items, vim.api.nvim_get_current_buf())
  local target
  if cur_idx then
    target = items[((cur_idx - 1 + delta) % #items) + 1].bufnr
  else
    local agent_wins = partition_tab_wins()
    if #agent_wins > 0 then
      local aw_idx = find_item_idx(items, vim.api.nvim_win_get_buf(agent_wins[1]))
      local next_idx = aw_idx and (((aw_idx - 1 + delta) % #items) + 1) or 1
      target = items[next_idx].bufnr
    else
      target = items[1].bufnr
    end
  end

  if type(agent.jump_to) == "function" then
    agent.jump_to(target)
    return target
  end
  activate_agent_buf(agent, target, cur_idx and nil or "botright vertical sbuffer")
  return target
end

---Open another running Agent buffer in a side-by-side vertical split (Multi-Agent observation).
---@param agent table
---@return boolean
function M.split_running(agent)
  local cur_buf = vim.api.nvim_get_current_buf()
  local others = {}
  for _, item in ipairs(agent.running()) do
    if item.bufnr ~= cur_buf then
      others[#others + 1] = item
    end
  end
  if #others == 0 then
    vim.notify(
      "aVim: no other running agent to split side-by-side (press <leader>av or <leader>a␣ to start one)",
      vim.log.levels.INFO
    )
    return false
  end
  if #others == 1 then
    activate_agent_buf(agent, others[1].bufnr, "botright vertical sbuffer")
    return true
  end
  vim.ui.select(others, {
    prompt = "Split side-by-side with running Agent:",
    format_item = function(item)
      return ("%s@%d [running]  %s"):format(item.profile, item.bufnr, item.cwd or "")
    end,
  }, function(choice)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      activate_agent_buf(agent, choice.bufnr, "botright vertical sbuffer")
    end
  end)
  return true
end

function M.reset()
  tab_state = {}
end

return M
