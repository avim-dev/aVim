local fs = require("avim.core.fs")
local project = require("avim.core.project")

local M = {}

local SPEC_TEMPLATE = {
  "# Spec",
  "",
  "<!-- Save (:w) to open SDD Workspace (<leader>ps), co-author with Agent (:AVimSpecAgent), or return to Dashboard (<leader>qh). -->",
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

---Extract the first non-empty bullet under `## Goal` / `## Why & Goal` to pre-fill SDD request.
---@param buf integer
---@return string
local function extract_goal_from_buf(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, 40, false)
  local in_goal = false
  for _, raw in ipairs(lines) do
    local s = vim.trim(raw)
    if s:match("^#+%s*") then
      local heading = s:gsub("^#+%s*", ""):lower()
      if heading:find("goal", 1, true) then
        in_goal = true
      elseif in_goal then
        break
      end
    elseif in_goal then
      local bullet = s:match("^%-%s+(.+)$") or s:match("^%*%s+(.+)$")
      if bullet and vim.trim(bullet) ~= "" then
        return vim.trim(bullet)
      end
    end
  end
  return ""
end

local function wire_spec_save_loop(buf, root)
  local group = vim.api.nvim_create_augroup("avim_spec_loop_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = buf,
    callback = function()
      if #vim.api.nvim_list_uis() == 0 then
        return
      end
      local target_root = root or project.root()
      local choices = {}
      local ok_wf, wf = pcall(require, "avim.workflow")
      if ok_wf and type(wf.sdd) == "function" then
        choices[#choices + 1] = {
          id = "start_sdd",
          label = "Open SDD Workspace with this spec.md (<leader>ps)",
          run = function()
            local goal = extract_goal_from_buf(buf)
            wf.sdd({ root = target_root, args = goal ~= "" and goal or nil })
          end,
        }
      end
      choices[#choices + 1] = {
        id = "coauthor",
        label = "Co-author spec.md with Agent split (:AVimSpecAgent)",
        run = function() M.open_with_agent({ root = target_root }) end,
      }
      choices[#choices + 1] = {
        id = "dashboard",
        label = "Return to aVim Dashboard (<leader>qh)",
        run = function()
          local ok_d, dash = pcall(require, "avim.ui.dashboard")
          if ok_d and type(dash.open) == "function" then
            dash.open()
          end
        end,
      }
      choices[#choices + 1] = {
        id = "stay",
        label = "Keep editing spec.md",
        run = function() end,
      }

      vim.schedule(function()
        vim.ui.select(choices, {
          prompt = "spec.md saved — Next step:",
          format_item = function(item) return item.label end,
        }, function(choice)
          if choice and type(choice.run) == "function" then
            choice.run()
          end
        end)
      end)
    end,
    desc = "Offer SDD workspace launch, Agent co-authoring, or Dashboard return after saving spec.md",
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
end

---Resolve the project spec file path (`<root>/spec.md`).
---@param root? string
---@return string
function M.spec_path(root)
  return project.file("spec", root or project.root())
end

---Open the current project's spec.md in a native buffer with closed-loop save guidance.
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

  wire_spec_save_loop(buf, opts.root)
  if #vim.api.nvim_list_uis() > 0 then
    vim.notify(
      "aVim spec: save (:w) to open SDD (<leader>ps) · :AVimSpecAgent co-author · <leader>qh Dashboard",
      vim.log.levels.INFO
    )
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
  actions.register_many({
    { group = "Workflow", module = "spec", key = ":AVimSpec", label = "Open project spec.md (:AVimSpec)", cmd = "AVimSpec" },
    { group = "Workflow", module = "spec", key = ":AVimSpecAgent", label = "Edit spec.md with Agent (:AVimSpecAgent)", cmd = "AVimSpecAgent" },
  })
end

return M
