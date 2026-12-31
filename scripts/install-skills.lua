-- Standalone skill installer for aVim Setup Kit (avim-setup.md).
-- Scans installed CLI coding Agents and live-links mandatory bundled skills
-- (`avim` from aVim, `sdd`, `audit`, `wiki`, `workflow`, `engineering-principles`
-- from agent-powers.nvim, `buffer` from agent-buffer.nvim, plus any user workflows
-- under `lua/user/workflows/`) into every detected CLI Agent skill directory.
-- Run: nvim --headless -u NONE -l <AVIM_ROOT>/scripts/install-skills.lua

local raw_script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = raw_script:match("^(.*)/scripts/install%-skills%.lua$")
if not avim_root then
  io.stderr:write("aVim install-skills: failed to resolve repository root\n")
  os.exit(1)
end

vim.opt.rtp:prepend(avim_root)

local platform = require("avim.core.platform")
local lazy_root = platform.resolve_lazy_root(avim_root, vim.env.AVIM_VERIFY_LAZY_ROOT)

local function resolve_plugin(dir_name)
  local sibling = platform.sibling_dir(dir_name)
  if sibling then
    return sibling
  end
  local installed = lazy_root .. "/" .. dir_name
  if vim.fn.isdirectory(installed .. "/lua") == 1 then
    return installed
  end
  return nil
end

local ab_dir = resolve_plugin("agent-buffer.nvim")
local ap_dir = resolve_plugin("agent-powers.nvim")

if ab_dir then
  vim.opt.rtp:prepend(ab_dir)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.setup) == "function" then
    pcall(ab.setup, {})
  end
end

if not ap_dir then
  io.stdout:write(vim.json.encode({
    status = "skipped",
    reason = "agent-powers.nvim not installed yet (launch aVim once to bootstrap plugins, then run :AgentPowersLinkSkills)",
  }) .. "\n")
  os.exit(0)
end

vim.opt.rtp:prepend(ap_dir)
local ap_cfg = require("agent-powers.config")
local skills = require("agent-powers.skills")
local runtime = require("agent-powers.runtime")

ap_cfg.setup({
  user_workflows_dir = platform.user_dir(avim_root) .. "/workflows",
  extra_skill_dirs = { avim_root .. "/skills" },
})

local target_dirs = nil
if vim.env.AVIM_SKILL_TARGET_DIR and vim.env.AVIM_SKILL_TARGET_DIR ~= "" then
  target_dirs = { platform.normalize(vim.env.AVIM_SKILL_TARGET_DIR) }
end

local detected_clis = runtime.available_profiles() or {}
local res = skills.link({
  scope = "detected",
  target_dirs = target_dirs,
  include_runtime = true,
  force = vim.env.AVIM_SKILL_FORCE == "1",
})

io.stdout:write(vim.json.encode({
  status = "ok",
  detected_clis = detected_clis,
  skills = res.skills,
  targets = res.targets,
  linked = res.linked,
  skipped = res.skipped,
  fallback_copied = res.fallback_copied,
  conflicts = res.conflicts,
}) .. "\n")
os.exit(0)
