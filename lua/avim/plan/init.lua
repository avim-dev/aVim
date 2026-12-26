local keymaps = require("avim.core.keymaps")
local platform = require("avim.core.platform")
local workspace = require("avim.workspace")

local M = {}

local PLAN_TEMPLATE = {
  "# Plan",
  "",
  "## Goal",
  "",
  "- ",
  "",
  "## Steps",
  "",
  "- [ ] ",
  "",
  "## Verification",
  "",
  "- ",
}

---Open the current project's plan.md in a native buffer.
---@param opts? { root?: string, seed?: boolean }
---@return integer bufnr
function M.open(opts)
  opts = opts or {}
  local path = workspace.plan_file(opts.root)
  local existed = vim.fn.filereadable(path) == 1
  local buf = platform.open_file(path)

  if not existed and opts.seed ~= false then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines == 1 and lines[1] == "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, PLAN_TEMPLATE)
    end
  end

  return buf
end

---Open plan.md and a vertical split Planner Agent pre-seeded with the plan.md path.
---@param opts? { profile?: string, root?: string }
function M.open_with_planner(opts)
  opts = opts or {}
  M.open({ root = opts.root })
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim plan: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    return
  end
  ab.open_current_file({ profile = opts.profile })
end

function M.setup()
  vim.api.nvim_create_user_command("AVimPlan", function()
    M.open()
  end, { desc = "Open current project plan.md" })

  vim.api.nvim_create_user_command("AVimPlanner", function(cmd_opts)
    M.open_with_planner({ profile = cmd_opts.args ~= "" and cmd_opts.args or nil })
  end, {
    nargs = "?",
    desc = "Open plan.md alongside Planner Agent in a vertical split",
  })

  keymaps.map_default("n", "<leader>ap", "<cmd>AVimPlan<cr>", { desc = "Plan: open plan.md" })
  keymaps.map_default("n", "<leader>aP", "<cmd>AVimPlanner<cr>", { desc = "Plan: open plan.md + Planner Agent" })
end

return M
