-- Independent, toggleable per-pane header bar (`modules.winbar = false` to disable).
-- Gives every split (Explorer / Code / Agent / Diff Review) a crisp boundary, filetype icon,
-- and active-focus cue without coupling to `avim.ui.statusline`.

local agent = require("avim.agent")
local board = require("avim.ui.board")
local icons = require("avim.ui.icons")

local M = {}

local AVIM_WINBAR = "%!v:lua.require('avim.ui.winbar').render()"

local function esc(str)
  return (tostring(str or ""):gsub("%%", "%%%%"))
end

---Canonical short label for any buffer (shared by winbar and statusline).
---@param bufnr? integer
---@return string
function M.buffer_label(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ft = vim.bo[bufnr].filetype
  if vim.b[bufnr].avim_scratch then
    return "Scratchpad"
  end
  if ft == "avim-dashboard" then
    return "aVim Dashboard"
  end
  if ft == "avim-agent-monitor" then
    return "Running Agents"
  end
  if ft == "avim-settings" or ft == "avim-settings-nav" then
    return "Settings"
  end
  if ft == "avim-dialog" then
    return "Confirm"
  end
  if ft == "avim-context-menu" then
    return "Leader Menu"
  end
  if ft == "avim-help" then
    return "aVim Menu"
  end
  if ft == "avim-docs-waiting" then
    return "Live Docs"
  end
  if ft == "avim-mode-placeholder" then
    return vim.b[bufnr].avim_placeholder_title or "Workspace"
  end
  if ft == "snacks_layout_box" then
    return "Explorer"
  end
  if ft == "avim-agent-dock" then
    return "CLI Agents"
  end
  if ft == "avim-workflow-dock" then
    return "Workflows"
  end
  if ft == "avim-review-files" then
    return "Diff Review · Files"
  end
  if ft == "agent-powers-status" then
    return "Workflow Board"
  end
  local st = vim.b[bufnr].snacks_terminal
  if type(st) == "table" then
    local cmd0 = type(st.cmd) == "table" and st.cmd[1] or (type(st.cmd) == "string" and st.cmd or nil)
    if type(cmd0) == "string" and cmd0:lower():find("lazygit", 1, true) then
      return "LazyGit"
    end
    return "Terminal"
  end
  if vim.b[bufnr].avim_bottom_term then
    return "Terminal"
  end

  local ab_meta = agent.status(bufnr)
  if type(ab_meta) == "table" and ab_meta.profile then
    local role = vim.b[bufnr].avim_agent_role
    local name = (type(role) == "string" and role ~= "")
        and (role:gsub("^%l", string.upper) .. " · " .. ab_meta.profile)
      or ab_meta.profile
    if ab_meta.status == "exited" then
      if ab_meta.exit_code ~= nil and ab_meta.exit_code ~= 0 then
        return ("%s (exit %d)"):format(name, ab_meta.exit_code)
      end
      return name .. " (done)"
    end
    return name
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    if vim.bo[bufnr].buftype == "terminal" then
      return "Terminal"
    end
    return "[No Name]"
  end
  local rel = vim.fn.fnamemodify(name, ":~:.")
  local flags = ""
  if vim.bo[bufnr].modified then
    flags = flags .. " " .. icons.get("modified")
  end
  if vim.bo[bufnr].readonly then
    flags = flags .. " " .. icons.get("readonly")
  end
  return rel .. flags
end

local winbar_enabled = false

local SIDEBAR_HEADERS = {
  snacks_layout_box = { icon = "explorer", title = "EXPLORER" },
  ["avim-agent-dock"] = { icon = "agent_on", title = "CLI AGENTS" },
  ["avim-workflow-dock"] = { icon = "workflow", title = "WORKFLOWS" },
  ["avim-review-files"] = { icon = "review", title = "DIFF REVIEW" },
}

local function count_content_wins()
  local content_count = 0
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local wb = vim.api.nvim_win_get_buf(w)
      local wft = vim.api.nvim_buf_is_valid(wb) and vim.bo[wb].filetype or ""
      if not board.is_sidebar_ft(wft) then
        content_count = content_count + 1
      end
    end
  end
  return content_count
end

local function should_hide_winbar(win, bufnr)
  if not (bufnr and vim.api.nvim_buf_is_valid(bufnr)) then
    return true
  end
  local ft = vim.bo[bufnr].filetype
  if ft == "avim-dashboard" or ft == "avim-help" or ft == "avim-mode-placeholder"
    or ft == "snacks_picker_list" or ft == "snacks_picker_input"
  then
    return true
  end
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.is_card_framed) == "function" and loong.is_card_framed(ft) then
    if type(loong.card_frame_needs_winbar) == "function" and not loong.card_frame_needs_winbar(ft) then
      return true
    end
    return false
  end
  if SIDEBAR_HEADERS[ft] then
    return vim.o.showtabline == 2
  end
  if vim.o.showtabline == 2 and vim.bo[bufnr].buftype == "" and not vim.b[bufnr].avim_review_head then
    if count_content_wins() <= 1 then
      return true
    end
  end
  -- Hide WinBar completely on empty unnamed unmodified buffers (e.g. Coding layout in an empty folder)
  if vim.bo[bufnr].buftype == "" and not vim.bo[bufnr].modified and vim.api.nvim_buf_get_name(bufnr) == "" then
    return true
  end
  return false
end

local function sync_snacks_root_wo(win, want)
  local ok_s, snacks = pcall(function() return _G.Snacks end)
  if not (ok_s and type(snacks) == "table" and type(snacks.picker) == "table" and type(snacks.picker.get) == "function") then
    return
  end
  local ok_list, pickers = pcall(snacks.picker.get, { source = "explorer" })
  if ok_list and type(pickers) == "table" then
    for _, p in ipairs(pickers) do
      local root = p and p.layout and p.layout.root
      if root and root.win == win and type(root.opts) == "table" then
        root.opts.wo = type(root.opts.wo) == "table" and root.opts.wo or {}
        root.opts.wo.winbar = want
      end
    end
  end
end

local function sync_winbar_for_win(win)
  if not winbar_enabled or not (win and vim.api.nvim_win_is_valid(win)) then
    return false
  end
  local cfg = vim.api.nvim_win_get_config(win)
  if cfg and cfg.relative ~= "" then
    return false
  end
  local bufnr = vim.api.nvim_win_get_buf(win)
  local pg = package.loaded["avim.ui.pane_group"]
  local in_pg = false
  if type(pg) == "table" and type(pg.for_win) == "function" then
    local grp = pg.for_win(win)
    if type(grp) == "table" and type(grp.members) == "table" then
      for _, m in ipairs(grp.members) do
        if m.buf == bufnr then
          in_pg = true
          break
        end
      end
    end
  end
  -- Global `vim.go.winbar` stays empty `""` so setting local `winbar = ""` truly collapses the row (zero blank bar).
  local want = (not in_pg and should_hide_winbar(win, bufnr)) and "" or AVIM_WINBAR
  local ft = vim.bo[bufnr].filetype
  if ft == "snacks_layout_box" then
    sync_snacks_root_wo(win, want)
  end
  if vim.wo[win].winbar ~= want then
    pcall(vim.api.nvim_set_option_value, "winbar", want, { scope = "local", win = win })
    return true
  end
  return false
end

local function sync_all_wins()
  if type(vim.v.exiting) == "number" then
    return
  end
  local any_changed = false
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if sync_winbar_for_win(w) then
      any_changed = true
    end
  end
  if any_changed then
    pcall(vim.cmd, "redrawstatus")
  end
end

M.sync_win = sync_winbar_for_win
M.sync_all = sync_all_wins

---Render the current window's minimal pane header bar (hidden on Dashboard, empty [No Name], and floats).
---@return string
function M.render()
  local win = vim.g.statusline_winid or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return ""
  end
  local cfg = vim.api.nvim_win_get_config(win)
  if cfg and cfg.relative ~= "" then
    return ""
  end
  local bufnr = vim.api.nvim_win_get_buf(win)
  local ft = vim.bo[bufnr].filetype
  if ft == "avim-dashboard" or ft == "avim-help" or ft == "avim-mode-placeholder"
    or ft == "snacks_picker_list" or ft == "snacks_picker_input"
  then
    return ""
  end

  local pg = package.loaded["avim.ui.pane_group"]
  if type(pg) == "table" and type(pg.render_winbar) == "function" then
    local custom = pg.render_winbar(win)
    if custom then
      return custom
    end
  end

  -- When loong card_frame draws a titled card border on row 0 (top/full anchors), reserve row 0
  -- using the sidebar's elevated surface highlight so there is zero color seam under the title bar.
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.is_card_framed) == "function" and loong.is_card_framed(ft) then
    if type(loong.card_frame_needs_winbar) == "function" and not loong.card_frame_needs_winbar(ft) then
      return ""
    end
    return "%#AVimDockNormal# "
  end

  -- Left-docked sidebars: BufferLine offset owns row 0 when showtabline == 2; when BufferLine is
  -- hidden (Workflow / Agent / 0-1 file Coding), render the matching centered sidebar title on row 0.
  local sb_hdr = SIDEBAR_HEADERS[ft]
  if sb_hdr then
    if vim.o.showtabline == 2 then
      return ""
    end
    return ("%%#BufferLineOffsetTitle#%%= %s  %s %%="):format(icons.get(sb_hdr.icon), sb_hdr.title)
  end

  if vim.bo[bufnr].buftype == "" and not vim.bo[bufnr].modified and vim.api.nvim_buf_get_name(bufnr) == "" then
    return ""
  end

  -- When top bufferline cards are visible and only one non-sidebar content pane is open
  -- (no Pane Group / multi-split), avoid duplicating the filename right underneath bufferline.
  if vim.o.showtabline == 2 and vim.bo[bufnr].buftype == "" and not vim.b[bufnr].avim_review_head then
    if count_content_wins() <= 1 then
      return ""
    end
  end

  local focused = (win == vim.api.nvim_get_current_win())
  local base_hl = focused and "AVimWinbar" or "AVimWinbarNC"
  local ab_meta = agent.status(bufnr)
  if type(ab_meta) == "table" and ab_meta.profile then
    local label = esc(M.buffer_label(bufnr))
    local watched = ab_meta.status == "running" and agent.watch_status(bufnr) ~= nil
    local watch_mark = watched and (" " .. icons.get("watch")) or ""
    if focused and ab_meta.status == "running" and vim.bo[bufnr].buftype == "terminal" and vim.api.nvim_get_mode().mode ~= "t" then
      local mode = vim.api.nvim_get_mode().mode
      local is_visual = mode:sub(1, 1):lower() == "v" or mode == "\22"
      local badge = is_visual and " VISUAL " or " NORMAL · i to type "
      return ("%%#AVimWinbarAgentNormal# ● %s%s%%=%s"):format(label, watch_mark, badge)
    end
    local prefix = focused and "AVimWinbarAgent" or "AVimWinbarNC"
    local dot, dot_hl
    if ab_meta.status == "exited" then
      local failed = ab_meta.exit_code ~= nil and ab_meta.exit_code ~= 0
      dot = failed and "✕" or "✓"
      dot_hl = failed and (prefix .. "Err") or (prefix .. "Done")
    elseif ab_meta.busy == true then
      dot = "●"
      dot_hl = prefix .. "BusyBright"
    else
      dot = focused and "●" or "○"
      dot_hl = focused and "AVimWinbarAgent" or base_hl
    end
    local w_hl = focused and "AVimWinbarAccent" or base_hl
    local w_seg = watched and (" %#" .. w_hl .. "#" .. icons.get("watch") .. "%#" .. base_hl .. "#") or ""
    return ("%%#%s# %%#%s#%s %%#%s#%s%s%%="):format(base_hl, dot_hl, dot, base_hl, label, w_seg)
  end

  local icon, icon_hl
  if vim.b[bufnr].avim_review_head then
    icon = icons.get("review")
    icon_hl = focused and "AVimWinbarAccent" or base_hl
  elseif ft == "agent-powers-status" then
    icon = icons.get("workflow")
    icon_hl = focused and "AVimWinbarAccent" or base_hl
  else
    icon = icons.file_icon(vim.api.nvim_buf_get_name(bufnr), ft)
    icon_hl = focused and "AVimWinbarAccent" or base_hl
  end

  local label = esc(M.buffer_label(bufnr))
  local right = ""
  if focused and vim.bo[bufnr].buftype == "" and ft ~= "" then
    right = " " .. esc(ft) .. " "
  end
  return ("%%#%s# %s %%#%s#%s%%=%s"):format(icon_hl, icon, base_hl, label, right)
end

---@param opts? { override_winbar?: boolean }
function M.setup(opts)
  opts = type(opts) == "table" and opts or {}
  local ok_info, info = pcall(vim.api.nvim_get_option_info2, "winbar", {})
  local was_set = ok_info and type(info) == "table" and info.was_set == true
  local cur_wb = vim.o.winbar
  local user_defined = was_set and cur_wb ~= "" and cur_wb ~= AVIM_WINBAR
  if opts.override_winbar == true or (opts.override_winbar ~= false and not user_defined) then
    winbar_enabled = true
    -- Keep global winbar empty so windows opting out (`winbar = ""`) truly collapse row 0 instead of inheriting.
    vim.go.winbar = ""
    sync_all_wins()
    local group = vim.api.nvim_create_augroup("avim_winbar_sync", { clear = true })
    vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter", "WinEnter", "WinNew", "WinClosed", "BufWritePost", "BufFilePost", "FileType" }, {
      group = group,
      callback = function()
        sync_all_wins()
      end,
      desc = "Apply per-window WinBar only where content needs a header (sidebar titles kept in sync with BufferLine)",
    })
    vim.api.nvim_create_autocmd("OptionSet", {
      group = group,
      pattern = { "showtabline", "modified" },
      callback = function()
        sync_all_wins()
      end,
      desc = "Sync per-window winbar visibility whenever BufferLine or modified state flips",
    })
    vim.api.nvim_create_autocmd("ModeChanged", {
      group = group,
      callback = function()
        local cur = vim.api.nvim_get_current_buf()
        if vim.api.nvim_buf_is_valid(cur) and vim.bo[cur].buftype == "terminal" then
          pcall(vim.cmd, "redrawstatus")
        end
      end,
      desc = "Refresh Agent WinBar mode tint immediately when toggling Terminal <-> Normal mode",
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = { "AVimModeChanged", "AgentBufferOpen", "AgentBufferExit" },
      callback = function()
        if type(vim.v.exiting) == "number" then
          return
        end
        sync_all_wins()
        pcall(vim.cmd, "redrawstatus")
      end,
      desc = "Sync per-window winbar visibility when workspace mode or Agent buffers open/exit",
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = { "AgentBufferActivity", "AgentPowersWatchChanged" },
      callback = function()
        if type(vim.v.exiting) == "number" then
          return
        end
        pcall(vim.cmd, "redrawstatus")
      end,
      desc = "Redraw Agent WinBar activity and Watch badges without rescanning window layout",
    })
  else
    winbar_enabled = false
  end
end

return M
