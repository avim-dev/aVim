local platform = require("avim.core.platform")

local M = {}

M.loaded = false

local function is_remote_uninstalled(spec)
  if type(spec.dir) == "string" and spec.dir ~= "" then
    return false
  end
  return type(spec[1]) == "string" and spec[1]:find("/", 1, true) ~= nil
end

local function apply_fallback_spec(spec)
  if type(spec) ~= "table" then
    return
  end
  if type(spec[1]) == "table" then
    for _, child in ipairs(spec) do
      apply_fallback_spec(child)
    end
    return
  end
  if spec.enabled == false then
    return
  end
  if type(spec.dir) == "string" and vim.fn.isdirectory(spec.dir) == 1 then
    vim.opt.rtp:prepend(spec.dir)
  end
  if is_remote_uninstalled(spec) then
    return
  end
  if type(spec.config) == "function" then
    spec.config(spec, spec.opts or {})
  end
end

---Fallback loader when lazy.nvim is unavailable (e.g. offline first run or isolated tests).
---Loads sibling core plugins AND user plugin specs from lua/user/plugins/*.lua, respecting enabled/opts.
---@param extras? table<string, boolean>
local function fallback_load_local_plugins(extras)
  local local_plugins = {
    { dir_name = "agent-buffer.nvim", spec = "avim.plugins.agent-buffer" },
    { dir_name = "agent-powers.nvim", spec = "avim.plugins.agent-powers" },
  }
  for _, entry in ipairs(local_plugins) do
    local dir = platform.sibling_dir(entry.dir_name)
    if dir then
      vim.opt.rtp:prepend(dir)
      local ok_s, spec_mod = pcall(require, entry.spec)
      if ok_s then
        apply_fallback_spec(spec_mod)
      end
    end
  end

  -- Load user plugin specs in fallback mode too
  local user_pdir = platform.user_dir() .. "/plugins"
  if vim.fn.isdirectory(user_pdir) == 1 then
    local files = vim.fn.glob(user_pdir .. "/*.lua", false, true)
    table.sort(files)
    for _, file in ipairs(files) do
      local fn, err = loadfile(file)
      if not fn then
        vim.notify("aVim fallback: syntax error in " .. file .. ": " .. tostring(err), vim.log.levels.ERROR)
      else
        local ok_r, res = pcall(fn)
        if not ok_r then
          vim.notify("aVim fallback: error loading " .. file .. ": " .. tostring(res), vim.log.levels.ERROR)
        elseif type(res) ~= "table" then
          vim.notify("aVim fallback: invalid spec in " .. file .. " (expected table, got " .. type(res) .. ")", vim.log.levels.ERROR)
        else
          apply_fallback_spec(res)
        end
      end
    end
  end

  if type(extras) == "table" then
    local requested = {}
    for name, on in pairs(extras) do
      if on then
        requested[#requested + 1] = name
      end
    end
    if #requested > 0 then
      vim.notify(
        "aVim fallback: lazy.nvim is unavailable; requested extras (" .. table.concat(requested, ", ") .. ") require lazy.nvim",
        vim.log.levels.WARN
      )
    end
  end
end

---@param user_opts? table
---@param extras? table<string, boolean>
function M.setup(user_opts, extras)
  if M.loaded then
    return
  end
  local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
  local uv = vim.uv or vim.loop

  if not uv.fs_stat(lazypath) then
    if vim.g.avim_no_bootstrap then
      fallback_load_local_plugins(extras)
      M.loaded = true
      return
    end
    local out = vim.fn.system({
      "git",
      "clone",
      "--filter=blob:none",
      "--branch=stable",
      "https://github.com/folke/lazy.nvim.git",
      lazypath,
    })
    if vim.v.shell_error ~= 0 then
      vim.notify(
        "aVim: failed to bootstrap lazy.nvim (offline fallback active):\n" .. out,
        vim.log.levels.WARN
      )
      fallback_load_local_plugins(extras)
      M.loaded = true
      return
    end
  end

  vim.opt.rtp:prepend(lazypath)

  local ok, lazy = pcall(require, "lazy")
  if not ok then
    vim.notify("aVim: failed to load lazy.nvim: " .. tostring(lazy), vim.log.levels.ERROR)
    fallback_load_local_plugins(extras)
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
        if is_std_config then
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
  if vim.fn.isdirectory(user_plugins_dir) == 1 then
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
    defaults = {
      lazy = false,
      version = false,
    },
    install = {
      missing = not vim.g.avim_no_bootstrap,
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
          "tarPlugin",
          "tohtml",
          "tutor",
          "zipPlugin",
        },
      },
    },
  }, user_opts or {})

  lazy.setup(spec, opts)
  M.loaded = true
end

return M
