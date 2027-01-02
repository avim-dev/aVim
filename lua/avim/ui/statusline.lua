-- Grounded, theme-harmonized global statusline for aVim (`modules.statusline = false` to disable).
-- Respects explicit user statuslines (e.g. lualine) via Neovim 0.13 `was_set`, consumes `avim.ui.icons`,
-- and integrates loong.nvim's mode seal & Chinese hour (时辰) natively when loong is active.

local agent = require("avim.agent")
local icons = require("avim.ui.icons")
local project = require("avim.core.project")
local winbar = require("avim.ui.winbar")

local M = {}

local function project_name()
  return project.cached_name()
end

local MODE_FALLBACK = {
  n = { label = "NORMAL", hl = "AVimStatusMode" },
  no = { label = "OP-PENDING", hl = "AVimStatusMode" },
  v = { label = "VISUAL", hl = "AVimStatusModeVisual" },
  V = { label = "V-LINE", hl = "AVimStatusModeVisual" },
  ["\22"] = { label = "V-BLOCK", hl = "AVimStatusModeVisual" },
  i = { label = "INSERT", hl = "AVimStatusModeInsert" },
  ic = { label = "INSERT", hl = "AVimStatusModeInsert" },
  R = { label = "REPLACE", hl = "AVimStatusModeReplace" },
  c = { label = "COMMAND", hl = "AVimStatusModeCommand" },
  t = { label = "TERMINAL", hl = "AVimStatusModeTerminal" },
  nt = { label = "TERM-NORMAL", hl = "AVimStatusModeTerminal" },
}

local function loong_stl()
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.statusline) == "function" then
    return loong.statusline()
  end
  return nil
end

local function mode_segment(lstl)
  if lstl and type(lstl.mode_flag) == "function" then
    return lstl.mode_flag()
  end
  local m = vim.api.nvim_get_mode().mode
  local info = MODE_FALLBACK[m] or { label = m:upper(), hl = "AVimStatusMode" }
  return ("%%#%s# %s "):format(info.hl, info.label)
end

local function clock_segment(lstl)
  if lstl and type(lstl.clock_flag) == "function" then
    local shichen = lstl.clock_flag()
    if shichen then
      return shichen
    end
  end
  local time_str = os.date("%H:%M")
  local glyph = icons.get("clock")
  local label = glyph ~= "" and (glyph .. " " .. time_str) or time_str
  if lstl and type(lstl.flag_chars) == "function" then
    local ch = lstl.flag_chars().right
    if ch ~= "" then
      return ("%%#LoongFlagClockSep#%s%%#LoongFlagClock# %s "):format(ch, label)
    end
    return ("%%#LoongFlagClock# %s "):format(label)
  end
  return ("%%#AVimStatusMode# %s "):format(label)
end

local function buffer_segment(bufnr)
  local label = winbar.buffer_label(bufnr)
  local ft = vim.bo[bufnr].filetype
  if vim.bo[bufnr].buftype == "" and ft ~= "avim-dashboard" and not require("avim.ui.board").is_sidebar_ft(ft) then
    local glyph = icons.file_icon(vim.api.nvim_buf_get_name(bufnr), ft)
    if glyph ~= "" then
      return glyph .. " " .. label
    end
  end
  return label
end

local cached_branch = nil
local cached_branch_root = nil

local function refresh_branch_async()
  local ws = project.workspace()
  local root = project.root()
  if not (ws and type(ws.git_branch_async) == "function") then
    cached_branch = nil
    cached_branch_root = root
    return
  end
  cached_branch_root = root
  ws.git_branch_async(root, function(branch)
    if cached_branch_root == root then
      cached_branch = branch
      pcall(vim.cmd.redrawstatus)
    end
  end)
end

local function git_diff_segment(bufnr)
  local gs = vim.b[bufnr].gitsigns_status_dict
  if type(gs) ~= "table" then
    return nil
  end
  local parts = {}
  if (gs.added or 0) > 0 then
    parts[#parts + 1] = "%#AVimStatusDiffAdd#" .. icons.get("diff_add") .. " " .. tostring(gs.added)
  end
  if (gs.changed or 0) > 0 then
    parts[#parts + 1] = "%#AVimStatusDiffMod#" .. icons.get("diff_mod") .. " " .. tostring(gs.changed)
  end
  if (gs.removed or 0) > 0 then
    parts[#parts + 1] = "%#AVimStatusDiffDel#" .. icons.get("diff_del") .. " " .. tostring(gs.removed)
  end
  return #parts > 0 and table.concat(parts, " ") or nil
end

local function lsp_segment(bufnr)
  if vim.bo[bufnr].buftype ~= "" then
    return nil
  end
  local ok_c, clients = pcall(vim.lsp.get_clients, { bufnr = bufnr })
  if not ok_c or type(clients) ~= "table" or #clients == 0 then
    return nil
  end
  local names = {}
  for _, c in ipairs(clients) do
    if type(c.name) == "string" and c.name ~= "" then
      names[#names + 1] = c.name
    end
  end
  return #names > 0 and (icons.get("lsp") .. " " .. table.concat(names, ",")) or nil
end

local function diagnostics_segment(bufnr)
  if vim.bo[bufnr].buftype ~= "" then
    return nil
  end
  local ok_d, counts = pcall(vim.diagnostic.count, bufnr)
  if not ok_d or type(counts) ~= "table" then
    return nil
  end
  local errs = counts[vim.diagnostic.severity.ERROR] or 0
  local warns = counts[vim.diagnostic.severity.WARN] or 0
  local segs = {}
  if errs > 0 then
    segs[#segs + 1] = "%#AVimStatusErrBar#" .. icons.get("err") .. " " .. tostring(errs)
  end
  if warns > 0 then
    segs[#segs + 1] = "%#AVimStatusWarnBar#" .. icons.get("warn") .. " " .. tostring(warns)
  end
  return #segs > 0 and table.concat(segs, " ") or nil
end

local AVIM_STATUSLINE = "%!v:lua.require('avim.ui.statusline').render()"

local function esc_stl(str)
  return (tostring(str or ""):gsub("%%", "%%%%"))
end

function M.render()
  local bufnr = vim.api.nvim_get_current_buf()
  local lstl = loong_stl()
  local proj = esc_stl(project_name())
  local ft = esc_stl(vim.bo[bufnr].filetype ~= "" and vim.bo[bufnr].filetype or "plain")
  local enc = vim.bo[bufnr].fileencoding
  enc = esc_stl((type(enc) == "string" and enc ~= "") and enc or vim.o.encoding or "utf-8")
  local wf = agent.workflow_summary()
  local agents_txt = esc_stl(agent.status_summary())
  local act = type(agent.activity_summary) == "function" and agent.activity_summary()
    or { running = agent.running_count(), busy = 0, dialog = 0, watched = 0 }
  local has_active_agent = (act.running or 0) > 0 or (act.busy or 0) > 0 or (act.dialog or 0) > 0
  local has_dialog = (act.dialog or 0) > 0
  if has_dialog then
    agents_txt = agents_txt .. (" · %d wait"):format(act.dialog)
  end
  if (act.watched or 0) > 0 then
    agents_txt = agents_txt .. (" · %s %d"):format(icons.get("watch"), act.watched)
  end
  local diag = diagnostics_segment(bufnr)
  local gdiff = git_diff_segment(bufnr)
  local lsp = lsp_segment(bufnr)
  local clock_flag = clock_segment(lstl)
  local sep = "%#AVimStatusBarSep# │ "

  local parts = {
    mode_segment(lstl),
    "%#AVimStatusProjBar# " .. icons.get("project") .. " " .. proj .. " ",
  }
  if cached_branch and cached_branch ~= "" then
    parts[#parts + 1] = "%#AVimStatusBranch#" .. icons.get("branch") .. " " .. esc_stl(cached_branch) .. " "
  end
  if lstl and type(lstl.tier_right_sep) == "function" then
    parts[#parts + 1] = lstl.tier_right_sep()
  end
  parts[#parts + 1] = "%#AVimStatusBar# "
  if gdiff then
    parts[#parts + 1] = gdiff .. sep
  end
  parts[#parts + 1] = "%#AVimStatusBar#" .. esc_stl(buffer_segment(bufnr))
  parts[#parts + 1] = "%#AVimStatusBar#%="

  if diag then
    parts[#parts + 1] = diag .. sep
  end
  if lsp then
    parts[#parts + 1] = "%#AVimStatusLsp#" .. esc_stl(lsp) .. sep
  end
  if wf then
    parts[#parts + 1] = "%#AVimStatusWfBar#" .. icons.get("workflow") .. " WF:" .. esc_stl(wf) .. sep
  end
  local agent_hl = has_dialog and "AVimStatusWarnBar"
    or (has_active_agent and "AVimStatusAgentBar" or "AVimStatusBarMuted")
  local agent_icon = has_active_agent and icons.get("agent_on") or icons.get("agent_off")
  parts[#parts + 1] = ("%%#%s#%s %s"):format(
    agent_hl,
    agent_icon,
    agents_txt
  ) .. sep
  if vim.bo[bufnr].buftype == "" then
    parts[#parts + 1] = "%#AVimStatusBarMuted#" .. enc .. " · "
  else
    parts[#parts + 1] = "%#AVimStatusBarMuted#"
  end
  parts[#parts + 1] = ft .. " "
  if lstl and type(lstl.tier_left_sep) == "function" then
    parts[#parts + 1] = lstl.tier_left_sep()
  end
  parts[#parts + 1] = "%#AVimStatusPos# %l:%c · %p%% "
  if clock_flag then
    parts[#parts + 1] = clock_flag
  end
  parts[#parts + 1] = "%#AVimStatusBar#"
  return table.concat(parts)
end

---@param opts? { showmode?: boolean, override_statusline?: boolean }
function M.setup(opts)
  opts = type(opts) == "table" and opts or {}
  -- Neovim 0.13 populates a non-empty built-in default 'statusline', so inspect `was_set`
  -- rather than `vim.o.statusline ~= ""` to distinguish user plugins (e.g. lualine) from stock defaults.
  local ok_info, info = pcall(vim.api.nvim_get_option_info2, "statusline", {})
  local was_set = ok_info and type(info) == "table" and info.was_set == true
  local cur_stl = vim.o.statusline
  local user_defined_stl = was_set and cur_stl ~= "" and cur_stl ~= AVIM_STATUSLINE
  local take_over = opts.override_statusline == true
    or (opts.override_statusline ~= false and not user_defined_stl)

  if take_over then
    vim.o.statusline = AVIM_STATUSLINE
    if opts.showmode == false then
      vim.opt.showmode = false
    elseif opts.showmode == nil then
      local ok_sm, sm_info = pcall(vim.api.nvim_get_option_info2, "showmode", {})
      if not (ok_sm and type(sm_info) == "table" and sm_info.was_set) then
        vim.opt.showmode = false -- mode indicator is rendered in aVim statusline
      end
    end
  elseif opts.showmode == false then
    vim.opt.showmode = false
  end

  local group = vim.api.nvim_create_augroup("avim_statusline", { clear = true })
  vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained", "BufEnter" }, {
    group = group,
    callback = function(ev)
      if ev.event == "DirChanged" then
        project.invalidate_cache()
      end
      if #vim.api.nvim_list_uis() > 0 then
        refresh_branch_async()
      end
      pcall(vim.cmd.redrawstatus)
    end,
    desc = "Refresh aVim statusline, project name, and git branch cache",
  })
  if #vim.api.nvim_list_uis() > 0 then
    vim.schedule(refresh_branch_async)
  end
end

return M
