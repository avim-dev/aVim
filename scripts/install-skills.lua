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

local ab_mod = nil
if ab_dir then
  vim.opt.rtp:prepend(ab_dir)
  local ok_ab, ab = pcall(require, "agent-buffer")
  if ok_ab and type(ab) == "table" and type(ab.setup) == "function" then
    pcall(ab.setup, {})
    ab_mod = ab
  end
end

if not ap_dir then
  io.stdout:write(vim.json.encode({
    status = "skipped",
    reason = "agent-powers.nvim not installed yet (launch aVim and press <leader>L or run :Lazy sync to install plugins, then run :AgentPowersLinkSkills)",
  }) .. "\n")
  os.exit(0)
end

vim.opt.rtp:prepend(ap_dir)
local ap = require("agent-powers")

ap.setup({
  user_workflows_dir = platform.user_dir(avim_root) .. "/workflows",
  extra_skill_dirs = { avim_root .. "/skills" },
})

local target_dirs = nil
if vim.env.AVIM_SKILL_TARGET_DIR and vim.env.AVIM_SKILL_TARGET_DIR ~= "" then
  target_dirs = { platform.normalize(vim.env.AVIM_SKILL_TARGET_DIR) }
end

local detected_clis = (ab_mod and type(ab_mod.runnable_profiles) == "function")
    and (ab_mod.runnable_profiles() or {})
  or {}

-- Keep stdout pure JSON (suppress interactive vim.notify banners during headless install)
local orig_notify = vim.notify
vim.notify = function() end
local res = ap.link_skills({
  scope = "detected",
  target_dirs = target_dirs,
  include_runtime = true,
  force = vim.env.AVIM_SKILL_FORCE == "1",
})
vim.notify = orig_notify

local failed = type(res.failed) == "table" and res.failed or {}
local has_err = #failed > 0
io.stdout:write(vim.json.encode({
  status = has_err and "error" or "ok",
  detected_clis = detected_clis,
  skills = res.skills,
  targets = res.targets,
  linked = res.linked,
  skipped = res.skipped,
  fallback_copied = res.fallback_copied,
  pruned = res.pruned or {},
  conflicts = res.conflicts,
  failed = failed,
}) .. "\n")
os.exit(has_err and 1 or 0)
