local fs = require("avim.core.fs")
local git = require("avim.core.git")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local MAX_RECENT = 20

local cached_cwd = nil
local cached_root = nil
local cached_name = nil
local branch_cache = {}

local function projects_file_readonly()
  return platform.state_dir_path() .. "/projects.json"
end

local function projects_file()
  return platform.state_dir() .. "/projects.json"
end

local function refresh_cache(cwd)
  cwd = platform.normalize(cwd or vim.fn.getcwd())
  if cached_cwd == cwd and cached_root then
    return cached_root
  end
  cached_cwd = cwd
  cached_root = project.find_git_root(cwd)
  cached_name = project.display_name(cached_root)
  return cached_root
end

---Resolve project root (nearest .git directory or file, falling back to cwd).
---Uses an in-memory cache for the current cwd to avoid repeated upward scans.
---@param start_path? string
---@return string
function M.root(start_path)
  if not start_path then
    return refresh_cache(vim.fn.getcwd())
  end
  local base = platform.normalize(start_path)
  if base == cached_cwd and cached_root then
    return cached_root
  end
  return project.find_git_root(base)
end

---Short display name for a project root.
---@param root_dir? string
---@return string
function M.name(root_dir)
  if not root_dir then
    refresh_cache(vim.fn.getcwd())
    return cached_name
  end
  return project.display_name(root_dir)
end

---Zero-I/O cached name for high-frequency callers such as statusline.
---@return string
function M.cached_name()
  if not cached_name then
    refresh_cache(vim.fn.getcwd())
  end
  return cached_name
end

---Invalidate the in-memory cwd/root/name cache (used on DirChanged even when workspace module is disabled).
function M.invalidate_cache()
  cached_cwd = nil
  cached_root = nil
  cached_name = nil
end

---Path to project's spec.md.
---@param root_dir? string
---@return string
function M.spec_file(root_dir)
  return project.file("spec", root_dir or M.root())
end

---Path to project's uat.md.
---@param root_dir? string
---@return string
function M.uat_file(root_dir)
  return project.file("uat", root_dir or M.root())
end

---Read recent projects list from Neovim state dir (strictly read-only, never creates dirs or touches git tree).
---@return { path: string, name: string, last_opened: integer }[]
function M.recent_projects()
  local file = projects_file_readonly()
  if vim.fn.filereadable(file) == 0 then
    return {}
  end
  local ok_read, lines = pcall(vim.fn.readfile, file)
  if not ok_read or not lines or #lines == 0 then
    return {}
  end
  local ok_json, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_json or type(decoded) ~= "table" then
    return {}
  end
  local valid = {}
  for _, entry in ipairs(decoded) do
    if type(entry) == "table" and type(entry.path) == "string" and vim.fn.isdirectory(entry.path) == 1 then
      valid[#valid + 1] = entry
    end
  end
  return valid
end

---Record a project root in the recent list (skips redundant disk writes when already top entry within 60s).
---@param root_dir? string
---@param opts? { force?: boolean }
function M.record_project(root_dir, opts)
  opts = opts or {}
  local dir = platform.normalize(root_dir or M.root())
  if vim.fn.isdirectory(dir) == 0 then
    return
  end
  local list = M.recent_projects()
  local now = os.time()
  if not opts.force and list[1] and platform.normalize(list[1].path) == dir and (now - (list[1].last_opened or 0)) < 60 then
    return
  end
  local updated = {
    {
      path = dir,
      name = M.name(dir),
      last_opened = now,
    },
  }
  for _, item in ipairs(list) do
    if platform.normalize(item.path) ~= dir and #updated < MAX_RECENT then
      updated[#updated + 1] = item
    end
  end
  local ok_enc, encoded = pcall(vim.json.encode, updated)
  if ok_enc then
    local target = projects_file()
    if not fs.write_file_atomic(target, { encoded }) then
      vim.notify("aVim workspace: failed to persist recent projects to " .. target, vim.log.levels.WARN)
    end
  end
end

---Switch active working directory to another project root.
---@param dir string
---@return boolean
function M.switch(dir)
  local target = platform.normalize(vim.fn.expand(dir))
  if vim.fn.isdirectory(target) == 0 then
    vim.notify("aVim: directory does not exist: " .. target, vim.log.levels.WARN)
    return false
  end
  vim.cmd.cd(vim.fn.fnameescape(target))
  cached_cwd = nil
  branch_cache[M.root(target)] = nil
  M.record_project(M.root(target))
  vim.notify("aVim: switched project to " .. M.name(target), vim.log.levels.INFO)
  return true
end

local BRANCH_HIT_TTL_SEC = 5
local BRANCH_MISS_TTL_SEC = 10

local function cached_branch_lookup(dir)
  local entry = branch_cache[dir]
  if not entry then
    return false, nil
  end
  local ttl = entry.branch == false and BRANCH_MISS_TTL_SEC or BRANCH_HIT_TTL_SEC
  if (os.time() - entry.ts) >= ttl then
    branch_cache[dir] = nil
    return false, nil
  end
  return true, entry.branch or nil
end

local function store_branch(dir, ok, out)
  local branch = nil
  if ok then
    local trimmed = vim.trim(out or "")
    if trimmed ~= "" then
      branch = trimmed
    end
  end
  branch_cache[dir] = { branch = branch or false, ts = os.time() }
  return branch
end

local function query_git_branch(root_dir, opts, cb)
  opts = opts or {}
  local dir = platform.normalize(root_dir or M.root())
  if not opts.refresh then
    local hit, val = cached_branch_lookup(dir)
    if hit then
      if cb then
        cb(val)
        return nil
      end
      return val
    end
  end
  local args = { "rev-parse", "--abbrev-ref", "HEAD" }
  if cb then
    git.dispatch(dir, args, { timeout = 5000 }, function(ok, out)
      cb(store_branch(dir, ok, out))
    end)
    return nil
  end
  local ok, out = git.dispatch(dir, args, { timeout = 5000 })
  return store_branch(dir, ok, out)
end

---Non-blocking git branch lookup (primary API so UI surfaces never stall on git).
---@param root_dir? string
---@param cb fun(branch: string|nil)
---@param opts? { refresh?: boolean }
function M.git_branch_async(root_dir, cb, opts)
  query_git_branch(root_dir, opts, cb)
end

---Thin synchronous wrapper over `query_git_branch` (cached per project root).
---@param root_dir? string
---@param opts? { refresh?: boolean }
---@return string|nil
function M.git_branch(root_dir, opts)
  return query_git_branch(root_dir, opts)
end

---Active native-Skill workflow session associated with a project root (or nil).
---@param root_dir? string
---@return { workflow: string, mode?: string, role?: string, bufnr: integer, profile: string }|nil
function M.active_workflow(root_dir)
  local ok_ag, agent = pcall(require, "avim.agent")
  if not ok_ag or type(agent.running_for) ~= "function" then
    return nil
  end
  local root = platform.normalize(root_dir or M.root())
  for _, item in ipairs(agent.running_for(root)) do
    if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
      local wf = vim.b[item.bufnr].avim_workflow
      if type(wf) == "string" and wf ~= "" then
        return {
          workflow = wf,
          mode = vim.b[item.bufnr].avim_workflow_mode,
          role = vim.b[item.bufnr].avim_agent_role,
          bufnr = item.bufnr,
          profile = item.profile,
        }
      end
    end
  end
  return nil
end

---Aggregate lightweight project context (root, artifacts, running agents, active workflow).
---@param root_dir? string
---@return table
function M.context(root_dir)
  local root = platform.normalize(root_dir or M.root())
  local agent_ok, agent = pcall(require, "avim.agent")
  local agents = agent_ok and agent.running_for(root) or {}
  return {
    root = root,
    name = M.name(root),
    spec_exists = vim.fn.filereadable(M.spec_file(root)) == 1,
    uat_exists = vim.fn.filereadable(M.uat_file(root)) == 1,
    agents = agents,
    workflow = M.active_workflow(root),
  }
end

---Interactive project switcher (also exposed as :AVimProject).
---@param on_switch? fun()
function M.pick_project(on_switch)
  local recent = M.recent_projects()
  local items = {}
  for _, item in ipairs(recent) do
    items[#items + 1] = { kind = "recent", label = ("%s  (%s)"):format(item.name, item.path), path = item.path }
  end
  items[#items + 1] = { kind = "input", label = "+ Open another directory..." }

  vim.ui.select(items, {
    prompt = "Switch Project (current: " .. M.name() .. "):",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.kind == "recent" then
      if M.switch(choice.path) and on_switch then
        on_switch()
      end
      return
    end
    vim.ui.input({ prompt = "Project directory: ", completion = "dir", default = M.root() }, function(input)
      if input and input ~= "" and M.switch(input) and on_switch then
        on_switch()
      end
    end)
  end)
end

function M.setup()
  cached_cwd = nil
  refresh_cache(vim.fn.getcwd())
  if #vim.api.nvim_list_uis() > 0 then
    vim.schedule(function()
      M.record_project(cached_root)
    end)
  else
    M.record_project(cached_root)
  end

  vim.api.nvim_create_user_command("AVimProject", function(cmd_opts)
    if cmd_opts.args ~= "" then
      M.switch(cmd_opts.args)
    else
      M.pick_project()
    end
  end, { nargs = "?", complete = "dir", desc = "Switch active aVim project workspace" })

  require("avim.core.actions").map("n", "<leader>fp", "<cmd>AVimProject<cr>", {
    group = "Project",
    module = "workspace",
    desc = "Project: switch workspace",
    label = "Switch project workspace (:AVimProject)",
    cmd = "AVimProject",
  })

  local group = vim.api.nvim_create_augroup("avim_workspace", { clear = true })
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    callback = function()
      local prev_root = cached_root
      cached_cwd = nil
      local r = refresh_cache(vim.fn.getcwd())
      if r ~= prev_root then
        branch_cache[r] = nil
        M.record_project(r)
      end
    end,
    desc = "Refresh cached project root and record when switching projects",
  })

  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      branch_cache = {}
    end,
    desc = "Invalidate cached git branch when returning to Neovim",
  })
end

return M
