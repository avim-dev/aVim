-- Standalone headless verifier for aVim lua/user/ customizations.
-- Run with `-l` so any syntax, spec, plugin config(), or startup error exits with non-zero code (1):
--   nvim --headless -u NONE -l <AVIM_ROOT>/scripts/verify-user.lua

local function normalize(p)
  return (p:gsub("\\", "/"):gsub("/+", "/"):gsub("/+$", ""))
end

local script = normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local inferred_root = script:match("^(.*)/scripts/verify%-user%.lua$")
local root = (vim.env.AVIM_VERIFY_ROOT and vim.env.AVIM_VERIFY_ROOT ~= "")
    and normalize(vim.env.AVIM_VERIFY_ROOT)
  or inferred_root
assert(root and root ~= "", "failed to resolve aVim root")

local udir = (vim.env.AVIM_VERIFY_USER_DIR and vim.env.AVIM_VERIFY_USER_DIR ~= "")
    and normalize(vim.env.AVIM_VERIFY_USER_DIR)
  or (root .. "/lua/user")

local tmp_state = vim.fn.tempname()
vim.g.avim_state_dir = tmp_state
vim.g.avim_config_root = root
vim.g.avim_user_dir = udir
vim.g.avim_no_bootstrap = true
vim.go.loadplugins = true
vim.opt.rtp:prepend(root)

-- Capture ERROR notifications (including lazy.nvim 'Failed to run config' messages)
local captured_errors = {}
local orig_notify = vim.notify
vim.notify = function(msg, level, ...)
  local text = tostring(msg or "")
  if level == vim.log.levels.ERROR or text:find("Failed to run config", 1, true) then
    captured_errors[#captured_errors + 1] = text
  end
  return orig_notify(msg, level, ...)
end

local function scan_lua_recursive(dir)
  local uv = vim.uv or vim.loop
  local out = {}
  local function walk(d)
    local h = uv.fs_scandir(d)
    if not h then return end
    while true do
      local name, typ = uv.fs_scandir_next(h)
      if not name then break end
      local abs = d .. "/" .. name
      if typ == "directory" then
        walk(abs)
      elseif typ == "file" and name:lower():match("%.lua$") then
        out[#out + 1] = abs
      end
    end
  end
  if vim.fn.isdirectory(dir) == 1 then
    walk(dir)
  end
  table.sort(out)
  return out
end

local function is_remote_uninstalled(spec)
  if type(spec.dir) == "string" and spec.dir ~= "" then
    return false
  end
  if type(spec[1]) == "string" and spec[1]:find("/", 1, true) then
    local repo_name = spec.name or spec[1]:match("/([^/]+)$")
    if repo_name then
      local lazy_dir = normalize(vim.fn.stdpath("data") .. "/lazy/" .. repo_name)
      if vim.fn.isdirectory(lazy_dir) == 1 then
        return false
      end
    end
    return true
  end
  return false
end

local function validate_and_run_spec(file, spec)
  if type(spec) ~= "table" then
    error(("invalid plugin spec in %s: expected table, got %s"):format(file, type(spec)))
  end
  if type(spec[1]) == "table" then
    for _, child in ipairs(spec) do
      validate_and_run_spec(file, child)
    end
    return
  end
  if spec.enabled == false then
    return
  end
  if spec.config ~= nil and type(spec.config) ~= "function" and type(spec.config) ~= "boolean" then
    error(("invalid plugin spec in %s: config must be function or boolean, got %s"):format(file, type(spec.config)))
  end
  if type(spec.dir) == "string" and vim.fn.isdirectory(spec.dir) == 1 then
    vim.opt.rtp:prepend(spec.dir)
  end
  -- Remote community plugin specs (e.g. "folke/tokyonight.nvim") are not cloned in offline verification:
  -- validate syntax & spec contract, and skip executing config() until lazy.nvim installs the repo.
  if is_remote_uninstalled(spec) then
    return
  end
  if type(spec.config) == "function" then
    local ok, err = pcall(spec.config, spec, spec.opts or {})
    if not ok then
      error(("plugin config error in %s: %s"):format(file, tostring(err)))
    end
  end
end

local ok_all, err_all = pcall(function()
  -- 1. Syntax check ALL lua/user/**/*.lua recursively
  for _, f in ipairs(scan_lua_recursive(udir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      error(("syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
  end

  -- 2. Recursively validate & test-execute config() of every lua/user/plugins/**/*.lua spec
  local pdir = udir .. "/plugins"
  for _, f in ipairs(scan_lua_recursive(pdir)) do
    local fn, syn_err = loadfile(f)
    if not fn then
      error(("plugin syntax error in %s: %s"):format(f, tostring(syn_err)))
    end
    local ok_r, spec = pcall(fn)
    if not ok_r then
      error(("plugin load error in %s: %s"):format(f, tostring(spec)))
    end
    validate_and_run_spec(f, spec)
  end

  -- 3. Execute real aVim startup (avim.setup() already respects vim.g.avim_user_dir and loads udir/init.lua once)
  local avim = require("avim")
  avim.setup()
  if avim.user_load_error then
    error("lua/user/ startup error: " .. tostring(avim.user_load_error))
  end

  if #captured_errors > 0 then
    error("startup error(s) detected:\n" .. table.concat(captured_errors, "\n"))
  end
end)

vim.fn.delete(tmp_state, "rf")

if not ok_all then
  error(err_all)
end

print("AVIM_USER_VERIFY_OK")
print("AVIM_VERIFY_DATA=" .. normalize(vim.fn.stdpath("data")))
print("AVIM_VERIFY_STATE=" .. normalize(vim.fn.stdpath("state")))
