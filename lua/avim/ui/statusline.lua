local agent = require("avim.agent")
local workspace = require("avim.workspace")

local M = {}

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

function M.render()
  local project = workspace.cached_name()
  local ft = vim.bo.filetype ~= "" and vim.bo.filetype or "plain"
  local wf = agent.workflow_summary()
  local parts = {
    "%#StatusLine#",
    mode_segment(),
    "│ ",
    project,
    " │ ",
    buffer_segment(),
    "%=",
  }
  if wf then
    parts[#parts + 1] = "WF:" .. wf
    parts[#parts + 1] = " │ "
  end
  parts[#parts + 1] = agent.status_summary()
  parts[#parts + 1] = " │ "
  parts[#parts + 1] = ft
  parts[#parts + 1] = " │ %l:%c %p%% "
  return table.concat(parts)
end

function M.setup()
  vim.opt.showmode = false -- mode indicator is rendered in aVim statusline
  vim.o.statusline = "%!v:lua.require('avim.ui.statusline').render()"

  local group = vim.api.nvim_create_augroup("avim_statusline", { clear = true })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      pcall(vim.cmd.redrawstatus)
    end,
    desc = "Refresh aVim statusline when project root changes",
  })
end

return M
