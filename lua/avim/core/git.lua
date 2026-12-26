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

return M
