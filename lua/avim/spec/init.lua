local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local SPEC_TEMPLATE = {
  "# Spec",
  "",
  "## Goal",
  "",
  "- ",
  "",
  "## Requirements",
  "",
  "- [ ] ",
  "",
  "## Verification",
  "",
  "- ",
}

---Resolve the active spec artifact path (active workflow's spec artifact when running, else `<root>/spec.md`).
---@param root? string
---@return string
function M.spec_path(root)
  local target_root = root or project.root()
  local ap = package.loaded["agent-powers"]
  if type(ap) == "table" and type(ap.current) == "function" and type(ap.artifact_path) == "function" then
    local run = ap.current(target_root)
    if type(run) == "table" and type(run.stages) == "table" and run.stages.spec ~= nil then
      local p = ap.artifact_path("spec", target_root, run)
      if type(p) == "string" and p ~= "" then
        return platform.normalize(p)
      end
    end
  end
  return project.file("spec", target_root)
end

---Open the current project's spec.md in a native buffer.
---@param opts? { root?: string, seed?: boolean }
---@return integer bufnr
function M.open(opts)
  opts = opts or {}
  local path = M.spec_path(opts.root)
  local existed = vim.fn.filereadable(path) == 1
  local buf = fs.open_file(path)

  if not existed and opts.seed ~= false then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines == 1 and lines[1] == "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, SPEC_TEMPLATE)
    end
  end

  return buf
end

---Open spec.md and a vertical split Agent pre-seeded with the spec.md path.
---@param opts? { profile?: string, root?: string }
function M.open_with_agent(opts)
  opts = opts or {}
  M.open({ root = opts.root })
  local ok, ab = pcall(require, "agent-buffer")
  if not ok then
    vim.notify("aVim spec: agent-buffer.nvim is not loaded", vim.log.levels.ERROR)
    return
  end
  ab.open_current_file({ profile = opts.profile })
end

function M.setup()
  vim.api.nvim_create_user_command("AVimSpec", function()
    M.open()
  end, { desc = "Open current project spec.md" })

  vim.api.nvim_create_user_command("AVimSpecAgent", function(cmd_opts)
    M.open_with_agent({ profile = cmd_opts.args ~= "" and cmd_opts.args or nil })
  end, {
    nargs = "?",
    desc = "Open spec.md alongside an Agent in a vertical split",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>awe", "<cmd>AVimSpec<cr>", { group = "Workflow", module = "spec", desc = "Spec: open spec.md", label = "Edit project spec.md (:AVimSpec)", cmd = "AVimSpec" })
  actions.map("n", "<leader>awE", "<cmd>AVimSpecAgent<cr>", { group = "Workflow", module = "spec", desc = "Spec: open spec.md + Agent", label = "Co-author spec.md + Agent (:AVimSpecAgent)", cmd = "AVimSpecAgent" })
end

return M
