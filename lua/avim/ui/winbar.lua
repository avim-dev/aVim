-- Independent, toggleable per-pane header bar (`modules.winbar = false` to disable).
-- Gives every split (Explorer / Code / Agent / Diff Review) a crisp boundary, filetype icon,
-- and active-focus cue without coupling to `avim.ui.statusline`.

local agent = require("avim.agent")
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
  if ft == "NvimTree" then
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

  local ab_meta = agent.status(bufnr)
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
    flags = flags .. " " .. icons.get("modified")
  end
  if vim.bo[bufnr].readonly then
    flags = flags .. " " .. icons.get("readonly")
  end
  return rel .. flags
end

---Render the current window's minimal pane header bar (hidden on Dashboard and floats).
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
  if ft == "avim-dashboard" or ft == "avim-help" or ft == "avim-spacer"
    or ft == "snacks_picker_list" or ft == "snacks_picker_input" or ft == "snacks_layout_box"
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

  -- When loong.card_frame draws a titled card border on row 0 (top/full anchors), reserve row 0
  -- using the sidebar's elevated surface highlight so there is zero color seam under the title bar.
  local cf = package.loaded["loong.card_frame"]
  if type(cf) == "table" and type(cf.is_framed_ft) == "function" and cf.is_framed_ft(ft) then
    if type(cf.needs_winbar_spacer) == "function" and not cf.needs_winbar_spacer(ft) then
      return ""
    end
    return "%#AVimDockNormal# "
  end

  -- Left-docked sidebars already own the top BufferLine offset header bar; never stack a duplicate WinBar below it.
  if ft == "avim-agent-dock" or ft == "avim-workflow-dock" or ft == "avim-review-files" or ft == "NvimTree" then
    return ""
  end

  -- When top bufferline cards are visible and only one non-sidebar content pane is open
  -- (no Pane Group / multi-split), avoid duplicating the filename right underneath bufferline.
  if vim.o.showtabline == 2 then
    local content_count = 0
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local wb = vim.api.nvim_win_get_buf(w)
        local wft = vim.api.nvim_buf_is_valid(wb) and vim.bo[wb].filetype or ""
        if wft ~= "NvimTree" and wft ~= "neo-tree" and wft ~= "snacks_picker_list" and wft ~= "snacks_picker_input" and wft ~= "snacks_layout_box" and wft ~= "avim-agent-dock" and wft ~= "avim-workflow-dock" and wft ~= "avim-review-files" and wft ~= "avim-spacer" then
          content_count = content_count + 1
        end
      end
    end
    if content_count <= 1 and vim.bo[bufnr].buftype == "" and not vim.b[bufnr].avim_review_head then
      return ""
    end
  end

  local focused = (win == vim.api.nvim_get_current_win())
  local base_hl = focused and "AVimWinbar" or "AVimWinbarNC"
  local ab_meta = agent.status(bufnr)
  local icon, icon_hl
  if type(ab_meta) == "table" and ab_meta.profile then
    icon = icons.get("agent_on")
    icon_hl = focused and "AVimWinbarAgent" or base_hl
  elseif ft == "NvimTree" then
    icon = icons.get("explorer")
    icon_hl = focused and "AVimWinbarAccent" or base_hl
  elseif ft == "avim-agent-dock" then
    icon = icons.get("agent_on")
    icon_hl = focused and "AVimWinbarAgent" or base_hl
  elseif ft == "avim-workflow-dock" then
    icon = icons.get("workflow")
    icon_hl = focused and "AVimWinbarAccent" or base_hl
  elseif ft == "avim-review-files" or vim.b[bufnr].avim_review_head then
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
  if focused then
    local wf = agent.workflow_summary()
    local is_spec_buf = vim.fs.basename(vim.api.nvim_buf_get_name(bufnr)):lower() == "spec.md"
    if wf and (type(ab_meta) == "table" or is_spec_buf) then
      right = (" %s %s · <leader>pp Workflow "):format(icons.get("workflow"), esc(wf))
    elseif vim.bo[bufnr].buftype == "" and ft ~= "" then
      right = " " .. esc(ft) .. " "
    end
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
    vim.o.winbar = AVIM_WINBAR
  end
end

return M
