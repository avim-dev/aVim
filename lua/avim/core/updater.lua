-- Safe asynchronous self-updater for aVim (:AVimUpdate).
-- Refuses to pull when the aVim repository has uncommitted local changes so developer work is never clobbered.

local git = require("avim.core.git")
local platform = require("avim.core.platform")

local M = {}

local updating = false
local DIRTY_REASON = "local uncommitted tracked changes detected in aVim repo — commit or stash before running :AVimUpdate"

local function is_git_dir(root)
  return vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
end

local function interpret_status(ok, stdout, stderr)
  if not ok then
    return false, stderr == git.NOT_FOUND_ERR and stderr or ("git status failed: " .. vim.trim(stderr))
  end
  if vim.trim(stdout) ~= "" then
    return false, DIRTY_REASON
  end
  return true, "clean"
end

---Check whether the given aVim config directory is a clean git repository safe to fast-forward pull.
---@param root? string
---@return boolean safe, string reason
function M.check_update_safety(root)
  root = platform.normalize(root or platform.config_root())
  if not is_git_dir(root) then
    return false, "aVim directory is not a git repository: " .. root
  end
  local ok, stdout, stderr = git.run(root, { "status", "--porcelain=v1", "--untracked-files=no" }, { timeout = 15000 })
  return interpret_status(ok, stdout, stderr)
end

---Asynchronous safety check so interactive :AVimUpdate never blocks the UI thread on git status.
---@param root? string
---@param on_done fun(safe: boolean, reason: string)
function M.check_update_safety_async(root, on_done)
  root = platform.normalize(root or platform.config_root())
  if not is_git_dir(root) then
    on_done(false, "aVim directory is not a git repository: " .. root)
    return
  end
  git.run_async(root, { "status", "--porcelain=v1", "--untracked-files=no" }, { timeout = 15000 }, function(ok, stdout, stderr)
    on_done(interpret_status(ok, stdout, stderr))
  end)
end

---Pull latest aVim commits asynchronously using `git pull --ff-only`, then optionally sync lazy.nvim plugins.
---@param opts? { root?: string, sync_plugins?: boolean, on_done?: fun(ok: boolean, detail: string) }
function M.update(opts)
  opts = opts or {}
  if updating then
    local busy = "update already in progress"
    vim.notify("aVim: " .. busy, vim.log.levels.WARN)
    if opts.on_done then
      opts.on_done(false, busy)
    end
    return
  end
  updating = true
  local function finish(ok, detail)
    updating = false
    if opts.on_done then
      opts.on_done(ok, detail)
    end
  end

  local root = platform.normalize(opts.root or platform.config_root())

  M.check_update_safety_async(root, function(safe, reason)
    if not safe then
      vim.notify("aVim update skipped: " .. reason, vim.log.levels.WARN)
      finish(false, reason)
      return
    end

    vim.notify("aVim: checking for updates...", vim.log.levels.INFO)
    git.run_async(root, { "pull", "--ff-only" }, { timeout = 120000 }, function(ok, stdout, stderr, res)
      local out = vim.trim((stdout .. "\n" .. stderr):gsub("\r\n", "\n"))
      if ok then
        local msg = out ~= "" and out or "Already up to date."
        if not msg:lower():find("already up to date", 1, true) then
          msg = msg .. "\nRestart aVim for changes to take effect."
        end
        vim.notify("aVim update succeeded:\n" .. msg, vim.log.levels.INFO)
        if opts.sync_plugins ~= false and package.loaded["lazy"] then
          local lazy_mod = package.loaded["lazy"]
          if type(lazy_mod) == "table" and type(lazy_mod.sync) == "function" then
            pcall(lazy_mod.sync, { wait = false })
          else
            pcall(vim.cmd, "Lazy sync")
          end
        end
        finish(true, msg)
      else
        local timed_out = res and (res.code == 124 or res.signal == 9 or res.signal == 15)
        local detail = timed_out and "git pull timed out after 120s" or out
        vim.notify("aVim update failed:\n" .. detail, vim.log.levels.ERROR)
        finish(false, detail)
      end
    end)
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimUpdate", function(cmd_opts)
    M.update({ sync_plugins = not cmd_opts.bang })
  end, { bang = true, desc = "Update aVim via git pull --ff-only (! = skip :Lazy sync)" })
end

return M
