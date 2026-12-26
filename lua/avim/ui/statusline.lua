local agent = require("avim.agent")

local M = {}

local function project_name()
  local ws = package.loaded["avim.workspace"]
  if ws and type(ws.cached_name) == "function" then
    return ws.cached_name()
  end
  local cwd = vim.fn.getcwd()
  local base = vim.fn.fnamemodify(cwd, ":t")
  return base ~= "" and base or cwd
end

local MODE_LABELS = {
  n = "NORMAL",
  no = "OP-PENDING",
  v = "VISUAL",
  V = "V-LINE",
  ["\22"] = "V-BLOCK",
  i = "INSERT",
  ic = "INSERT",
  R = "REPLACE",
  c = "COMMAND",
  t = "TERMINAL",
  nt = "TERM-NORMAL",
}

local function mode_segment()
  local m = vim.api.nvim_get_mode().mode
  return " " .. (MODE_LABELS[m] or m:upper()) .. " "
end

local function buffer_segment()
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype == "avim-dashboard" then
    return "aVim Dashboard"
  end

  local ab_meta = vim.b[bufnr].agent_buffer
  if type(ab_meta) == "table" and ab_meta.profile then
    local status = ab_meta.status or "running"
    if status == "exited" and ab_meta.exit_code ~= nil then
      status = "exited:" .. tostring(ab_meta.exit_code)
    end
    return ("agent:%s@%d [%s]"):format(ab_meta.profile, bufnr, status)
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return "[No Name]"
  end
  local rel = vim.fn.fnamemodify(name, ":~:.")
  local flags = ""
  if vim.bo[bufnr].modified then
    flags = flags .. " [+]"
  end
  if vim.bo[bufnr].readonly then
    flags = flags .. " [RO]"
  end
  return rel .. flags
end

local AVIM_STATUSLINE = "%!v:lua.require('avim.ui.statusline').render()"

local function esc_stl(str)
  return (tostring(str or ""):gsub("%%", "%%%%"))
end

function M.render()
  local project = esc_stl(project_name())
  local ft = esc_stl(vim.bo.filetype ~= "" and vim.bo.filetype or "plain")
  local wf = agent.workflow_summary()
  local agents_txt = esc_stl(agent.status_summary())
  local has_active_agent = agents_txt ~= "Agents: 0" and agents_txt ~= "Agents: n/a"
  local parts = {
    "%#AVimStatusMode#",
    mode_segment(),
    "%#StatusLine# ",
    "%#AVimStatusProject#",
    project,
    "%#AVimStatusMuted# · %#StatusLine#",
    esc_stl(buffer_segment()),
    "%=",
  }
  if wf then
    parts[#parts + 1] = "%#AVimStatusWorkflow#WF:" .. esc_stl(wf)
    parts[#parts + 1] = "%#AVimStatusMuted# · "
  end
  parts[#parts + 1] = has_active_agent and "%#AVimStatusAgent#" or "%#AVimStatusMuted#"
  parts[#parts + 1] = agents_txt
  parts[#parts + 1] = "%#AVimStatusMuted# · "
  parts[#parts + 1] = ft
  parts[#parts + 1] = " · %l:%c %p%% %#StatusLine#"
  return table.concat(parts)
end

---@param opts? { showmode?: boolean, override_statusline?: boolean }
function M.setup(opts)
  opts = type(opts) == "table" and opts or {}
  local cur_stl = vim.o.statusline
  local user_defined_stl = cur_stl ~= "" and cur_stl ~= AVIM_STATUSLINE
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
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      local ws = package.loaded["avim.workspace"]
      if ws and type(ws.invalidate_cache) == "function" then
        ws.invalidate_cache()
      end
      pcall(vim.cmd.redrawstatus)
    end,
    desc = "Refresh aVim statusline and project name when cwd changes",
  })
end

return M
