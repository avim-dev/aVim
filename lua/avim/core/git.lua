-- Shared cross-platform Git runner for aVim core modules.
-- Unifies executable resolution, `-C <root>`, `-c core.quotepath=false`, timeouts, and error messages.

local platform = require("avim.core.platform")

local M = {}

M.NOT_FOUND_ERR = "git executable not found on PATH"

local function build_cmd(git_exe, root, args)
  local cmd = { git_exe, "-C", root, "-c", "core.quotepath=false" }
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  return cmd
end

local function build_sys_opts(opts)
  opts = opts or {}
  local sys_opts = {
    text = opts.text ~= false,
  }
  if opts.stdin ~= nil then
    sys_opts.stdin = opts.stdin
  end
  if opts.timeout ~= nil then
    sys_opts.timeout = opts.timeout
  end
  return sys_opts
end

---Run a git subcommand synchronously in `root`.
---@param root string
---@param args string[]
---@param opts? { text?: boolean, stdin?: string, timeout?: integer }
---@return boolean ok, string stdout, string stderr, table|nil res
function M.run(root, args, opts)
  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    return false, "", M.NOT_FOUND_ERR, nil
  end
  local ok_run, proc_or_err = pcall(vim.system, build_cmd(git_exe, root, args), build_sys_opts(opts))
  if not ok_run or not proc_or_err then
    return false, "", tostring(proc_or_err), nil
  end
  local res = proc_or_err:wait()
  return res.code == 0, res.stdout or "", res.stderr or "", res
end

---Run a git subcommand asynchronously in `root`.
---By default schedules `cb` onto the main loop (`opts.schedule ~= false`).
---@param root string
---@param args string[]
---@param opts? { text?: boolean, stdin?: string, timeout?: integer, schedule?: boolean }
---@param cb fun(ok: boolean, stdout: string, stderr: string, res: table|nil)
function M.run_async(root, args, opts, cb)
  opts = opts or {}
  local schedule = opts.schedule ~= false
  local function deliver(ok, stdout, stderr, res)
    if schedule then
      vim.schedule(function()
        cb(ok, stdout, stderr, res)
      end)
    else
      cb(ok, stdout, stderr, res)
    end
  end

  local git_exe = platform.resolve_executable("git")
  if not git_exe then
    deliver(false, "", M.NOT_FOUND_ERR, nil)
    return
  end

  local ok_run, err = pcall(vim.system, build_cmd(git_exe, root, args), build_sys_opts(opts), function(res)
    deliver(res.code == 0, res.stdout or "", res.stderr or "", res)
  end)
  if not ok_run then
    deliver(false, "", tostring(err), nil)
  end
end

---Single dispatch helper: invokes `run_async` when `cb` is given, or `run` synchronously when `cb` is nil.
---Lets upper layers write business logic once instead of maintaining sync/async twin implementations.
---@param root string
---@param args string[]
---@param opts? { text?: boolean, stdin?: string, timeout?: integer, schedule?: boolean }
---@param cb? fun(ok: boolean, stdout: string, stderr: string, res: table|nil)
---@return boolean|nil ok, string|nil stdout, string|nil stderr, table|nil res
function M.dispatch(root, args, opts, cb)
  if type(cb) == "function" then
    M.run_async(root, args, opts, cb)
    return nil
  end
  return M.run(root, args, opts)
end

---Parse `git status --porcelain=v1 -z -uall` output safely (UTF-8/Chinese, spaces, renames/copies).
---Single canonical parser shared across Review and Customize core-integrity checks.
---@param out string|nil
---@return { status: string, path: string, old_path?: string, untracked: boolean, xy: string }[]
function M.parse_porcelain_z(out)
  if type(out) ~= "string" or out == "" then
    return {}
  end

  local entries = {}
  local pos = 1
  local len = #out
  while pos <= len do
    local nul = out:find("\0", pos, true)
    if not nul then
      break
    end
    local token = out:sub(pos, nul - 1)
    pos = nul + 1
    if #token >= 4 then
      local xy = token:sub(1, 2)
      local path = token:sub(4)
      local old_path = nil
      local x, y = xy:sub(1, 1), xy:sub(2, 2)
      if x == "R" or y == "R" or x == "C" or y == "C" then
        local next_nul = out:find("\0", pos, true)
        if next_nul then
          old_path = out:sub(pos, next_nul - 1)
          pos = next_nul + 1
        end
      end
      local untracked = xy == "??"
      local tag = untracked and "??" or xy:gsub(" ", "")
      if tag == "" then
        tag = "M"
      end
      entries[#entries + 1] = {
        status = tag,
        xy = xy,
        path = path,
        old_path = old_path,
        untracked = untracked,
      }
    end
  end
  return entries
end

return M
