-- lazy.nvim bootstrap and plugin spec assembly for aVim.
-- Delegates spec option merging, strict validation, and offline fallback loading to `avim.core.spec_runner`.

local platform = require("avim.core.platform")
local spec_runner = require("avim.core.spec_runner")

local M = {}

M.loaded = false

-- Re-export spec helpers so plugin specs and scripts/verify-user.lua keep a stable API
M.merge_plugin_opts = spec_runner.merge_plugin_opts
M.validate_and_run_spec = spec_runner.validate_and_run_spec

---@param user_opts? table
---@param extras? table<string, boolean>
function M.setup(user_opts, extras)
  if M.loaded then
    return
  end
  local lazy_root = platform.resolve_lazy_root(nil, vim.g.avim_verify_lazy_root)
  local lazypath = lazy_root .. "/lazy.nvim"
  local uv = vim.uv or vim.loop

  if not uv.fs_stat(lazypath) then
    if vim.g.avim_no_bootstrap then
      spec_runner.fallback_load_local_plugins(extras)
      M.loaded = true
      return
    end
    local git_exe = platform.resolve_executable("git")
    if not git_exe then
      vim.notify("aVim: git not found on PATH; cannot bootstrap lazy.nvim (offline fallback active)", vim.log.levels.WARN)
      spec_runner.fallback_load_local_plugins(extras)
      M.loaded = true
      return
    end
    vim.notify("aVim: bootstrapping lazy.nvim (first-time clone)...", vim.log.levels.INFO)
    pcall(vim.cmd, "redraw")
    local ok_clone, proc_or_err = pcall(vim.system, {
      git_exe,
      "clone",
      "--filter=blob:none",
      "--branch=stable",
      "https://github.com/folke/lazy.nvim.git",
      lazypath,
    }, { text = true, timeout = 30000 })
    local res = (ok_clone and proc_or_err) and proc_or_err:wait() or nil
    if not res or res.code ~= 0 then
      local detail = res and vim.trim((res.stderr or "") .. "\n" .. (res.stdout or "")) or tostring(proc_or_err)
      vim.notify(
        "aVim: failed to bootstrap lazy.nvim (offline fallback active):\n" .. detail,
        vim.log.levels.WARN
      )
      spec_runner.fallback_load_local_plugins(extras)
      M.loaded = true
      return
    end
  end

  vim.opt.rtp:prepend(lazypath)

  local ok, lazy = pcall(require, "lazy")
  if not ok then
    vim.notify("aVim: failed to load lazy.nvim: " .. tostring(lazy), vim.log.levels.ERROR)
    spec_runner.fallback_load_local_plugins(extras)
    M.loaded = true
    return
  end

  local spec = {}
  local is_std_config = platform.config_root() == platform.normalize(vim.fn.stdpath("config"))

  if is_std_config then
    table.insert(spec, { import = "avim.plugins" })
  else
    local plugin_files = vim.fn.glob(platform.config_root() .. "/lua/avim/plugins/*.lua", false, true)
    table.sort(plugin_files)
    for _, file in ipairs(plugin_files) do
      local mod = vim.fn.fnamemodify(file, ":t:r")
      local mod_ok, mod_spec = pcall(require, "avim.plugins." .. mod)
      if mod_ok and type(mod_spec) == "table" then
        table.insert(spec, mod_spec)
      end
    end
  end

  if type(extras) == "table" then
    for name, enabled in pairs(extras) do
      if enabled then
        local ex_file = platform.config_root() .. "/lua/avim/extras/" .. tostring(name) .. ".lua"
        if vim.fn.filereadable(ex_file) ~= 1 then
          vim.notify(("aVim: unknown extra '%s' in extras config; skipped"):format(tostring(name)), vim.log.levels.WARN)
        elseif is_std_config then
          table.insert(spec, { import = "avim.extras." .. name })
        else
          local ex_ok, ex_spec = pcall(require, "avim.extras." .. name)
          if ex_ok and type(ex_spec) == "table" then
            table.insert(spec, ex_spec)
          end
        end
      end
    end
  end

  local user_plugins_dir = platform.user_dir() .. "/plugins"
  if not vim.g.avim_verify_skip_user_plugins and vim.fn.isdirectory(user_plugins_dir) == 1 then
    if user_plugins_dir == (platform.config_root() .. "/lua/user/plugins") and is_std_config then
      table.insert(spec, { import = "user.plugins" })
    else
      local ufiles = vim.fn.glob(user_plugins_dir .. "/*.lua", false, true)
      table.sort(ufiles)
      for _, ufile in ipairs(ufiles) do
        local fn, syn_err = loadfile(ufile)
        if fn then
          local ok_u, uspec = pcall(fn)
          if ok_u and type(uspec) == "table" then
            table.insert(spec, uspec)
          end
        else
          vim.notify("aVim: syntax error in " .. ufile .. ": " .. tostring(syn_err), vim.log.levels.ERROR)
        end
      end
    end
  end

  local opts = vim.tbl_deep_extend("force", {
    root = lazy_root,
    lockfile = platform.config_root() .. "/lazy-lock.json",
    defaults = {
      lazy = false,
      version = false,
    },
    install = {
      missing = not vim.g.avim_no_bootstrap,
      colorscheme = { "loong", "habamax" },
    },
    checker = {
      enabled = false,
    },
    change_detection = {
      notify = false,
    },
    performance = {
      rtp = {
        reset = is_std_config,
        paths = { platform.config_root() },
        disabled_plugins = {
          "gzip",
          "netrwPlugin",
          "tarPlugin",
          "tohtml",
          "tutor",
          "zipPlugin",
        },
      },
    },
  }, type(user_opts) == "table" and user_opts or {})

  local cs_before_lazy = vim.g.colors_name
  vim.g.avim_lazy_fallback_cs = nil
  local ok_setup, setup_err = pcall(lazy.setup, spec, opts)
  if not ok_setup then
    vim.notify("aVim: lazy.setup failed (falling back to local core plugins): " .. tostring(setup_err), vim.log.levels.ERROR)
    spec_runner.fallback_load_local_plugins(extras)
  elseif (cs_before_lazy == nil or cs_before_lazy == "" or cs_before_lazy == "default") and vim.g.colors_name == "habamax" then
    -- lazy.nvim sets `habamax` as a temporary install-UI fallback; let avim.ui.theme still apply `loong`
    vim.g.avim_lazy_fallback_cs = true
  end
  M.loaded = true
end

return M
