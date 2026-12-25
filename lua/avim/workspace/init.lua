local platform = require("avim.core.platform")

local M = {}

local MAX_RECENT = 20

local cached_cwd = nil
local cached_root = nil
local cached_name = nil
local branch_cache = {}

local function projects_file()
  return platform.state_dir() .. "/projects.json"
end

local function refresh_cache(cwd)
  cwd = platform.normalize(cwd or vim.fn.getcwd())
  if cached_cwd == cwd and cached_root then
    return cached_root
  end
  cached_cwd = cwd
  local found = vim.fs.find(".git", { path = cwd, upward = true })
  if found and found[1] then
    cached_root = platform.normalize(vim.fs.dirname(found[1]))
  else
    cached_root = cwd
  end
  cached_name = vim.fs.basename(cached_root) or cached_root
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
  local found = vim.fs.find(".git", { path = base, upward = true })
  if found and found[1] then
    return platform.normalize(vim.fs.dirname(found[1]))
  end
  return base
end

---Short display name for a project root.
---@param root_dir? string
---@return string
function M.name(root_dir)
  if not root_dir then
    refresh_cache(vim.fn.getcwd())
    return cached_name
  end
  return vim.fs.basename(root_dir) or root_dir
end

---Zero-I/O cached name for high-frequency callers such as statusline.
---@return string
function M.cached_name()
  if not cached_name then
    refresh_cache(vim.fn.getcwd())
  end
  return cached_name
end

---Path to project's plan.md.
---@param root_dir? string
---@return string
function M.plan_file(root_dir)
  return (root_dir or M.root()) .. "/plan.md"
end

---Path to project's uat.md.
---@param root_dir? string
---@return string
function M.uat_file(root_dir)
  return (root_dir or M.root()) .. "/uat.md"
end

---Read recent projects list from Neovim state dir (never touches git working tree).
---@return { path: string, name: string, last_opened: integer }[]
function M.recent_projects()
  local file = projects_file()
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
    pcall(vim.fn.writefile, { encoded }, projects_file())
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

---Synchronous git branch lookup (cached per project root).
---@param root_dir? string
---@param opts? { refresh?: boolean }
---@return string|nil
function M.git_branch(root_dir, opts)
  opts = opts or {}
  local dir = platform.normalize(root_dir or M.root())
  if not opts.refresh and branch_cache[dir] ~= nil then
    return branch_cache[dir] or nil
  end
  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    branch_cache[dir] = false
    return nil
  end
  local ok_run, proc = pcall(vim.system, { git_exe, "-C", dir, "rev-parse", "--abbrev-ref", "HEAD" }, { text = true })
  if not ok_run or not proc then
    branch_cache[dir] = false
    return nil
  end
  local res = proc:wait()
  if res.code ~= 0 or not res.stdout then
    branch_cache[dir] = false
    return nil
  end
  local branch = vim.trim(res.stdout)
  branch_cache[dir] = branch ~= "" and branch or false
  return branch_cache[dir] or nil
end

---Non-blocking git branch lookup so startup UI (e.g. Dashboard) never stalls on git.
---@param root_dir? string
---@param cb fun(branch: string|nil)
function M.git_branch_async(root_dir, cb)
  local dir = platform.normalize(root_dir or M.root())
  if branch_cache[dir] ~= nil then
    cb(branch_cache[dir] or nil)
    return
  end
  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    branch_cache[dir] = false
    cb(nil)
    return
  end
  local ok_run = pcall(vim.system, { git_exe, "-C", dir, "rev-parse", "--abbrev-ref", "HEAD" }, { text = true }, function(res)
    local branch = nil
    if res.code == 0 and res.stdout then
      local trimmed = vim.trim(res.stdout)
      if trimmed ~= "" then
        branch = trimmed
      end
    end
    branch_cache[dir] = branch or false
    vim.schedule(function()
      cb(branch)
    end)
  end)
  if not ok_run then
    branch_cache[dir] = false
    cb(nil)
  end
end

---Active agent-powers workflow run associated with a project root (or nil).
---@param root_dir? string
---@return table|nil
function M.active_workflow(root_dir)
  local ok, ap = pcall(require, "agent-powers")
  if not ok or type(ap.current) ~= "function" then
    return nil
  end
  local run = ap.current(root_dir or M.root())
  if run and (run.status == "active" or run.status == "paused") then
    return run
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
    plan_exists = vim.fn.filereadable(M.plan_file(root)) == 1,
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
end

return M
