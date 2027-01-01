-- lazy.nvim bootstrap and plugin spec assembly for aVim.
-- Delegates spec option merging, strict validation, and offline fallback loading to `avim.core.spec_runner`.

local platform = require("avim.core.platform")
local spec_runner = require("avim.core.spec_runner")

local M = {}

M.loaded = false

-- Re-export spec helpers so plugin specs and scripts/verify-user.lua keep a stable API
M.merge_plugin_opts = spec_runner.merge_plugin_opts
M.validate_and_run_spec = spec_runner.validate_and_run_spec

---Build lazy.nvim setup options. Interactive launches keep `install.missing = false` so
---startup never hijacks the editor with the plugin install/update UI (users trigger `<leader>L`
---or `:Lazy sync` manually); headless CI bootstrap retains `install.missing = true`.
---@param lazy_root string
---@param is_std_config boolean
---@param user_opts? table
---@param interactive? boolean
---@return table
function M.build_setup_opts(lazy_root, is_std_config, user_opts, interactive)
  if interactive == nil then
    interactive = #vim.api.nvim_list_uis() > 0
  end
  return vim.tbl_deep_extend("force", {
    root = lazy_root,
    lockfile = platform.config_root() .. "/lazy-lock.json",
    defaults = {
      lazy = false,
      version = false,
    },
    install = {
      missing = (not interactive) and (not vim.g.avim_no_bootstrap),
      colorscheme = { "loong", "habamax" },
    },
    ui = {
      border = "rounded",
      backdrop = 100,
      title = " Plugin Manager ",
      title_pos = "center",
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
end

local function notify_missing_plugins_later()
  local group = vim.api.nvim_create_augroup("avim_lazy_missing_hint", { clear = true })
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    once = true,
    callback = function()
      vim.schedule(function()
        local ok_cfg, lcfg = pcall(require, "lazy.core.config")
        if not (ok_cfg and type(lcfg) == "table" and type(lcfg.plugins) == "table") then
          return
        end
        local missing = {}
        for name, p in pairs(lcfg.plugins) do
          if type(p) == "table" and p.enabled ~= false and type(p._) == "table" and not p._.installed then
            missing[#missing + 1] = name
          end
        end
        if #missing > 0 then
          table.sort(missing)
          local preview = table.concat(missing, ", ", 1, math.min(3, #missing))
          if #missing > 3 then
            preview = preview .. (", +%d more"):format(#missing - 3)
          end
          vim.notify(
            ("aVim: %d plugin(s) not installed (%s) — press <leader>L or run :Lazy sync"):format(#missing, preview),
            vim.log.levels.INFO
          )
        end
      end)
    end,
    desc = "Show calm non-blocking hint when plugins are missing instead of auto-opening Lazy UI",
  })
end

local ui_wired = false

local function wire_lazy_ui()
  if ui_wired then
    return
  end
  ui_wired = true
  local group = vim.api.nvim_create_augroup("avim_lazy_ui", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "lazy",
    callback = function(ev)
      local buf = ev.buf
      if not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      local bopts = { buffer = buf, silent = true, nowait = true }
      vim.keymap.set("n", "<Esc>", function()
        local w = vim.api.nvim_get_current_win()
        if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then
          pcall(vim.api.nvim_win_close, w, true)
        end
      end, vim.tbl_extend("force", bopts, { desc = "Close Lazy plugin manager" }))
      for _, k in ipairs({ "<C-h>", "<C-j>", "<C-k>", "<C-l>" }) do
        vim.keymap.set("n", k, function() end, bopts)
      end

      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(buf) then
          return
        end
        local wins = vim.fn.win_findbuf(buf)
        local win = type(wins) == "table" and wins[1] or nil
        if not (win and vim.api.nvim_win_is_valid(win)) then
          return
        end
        local cfg = vim.api.nvim_win_get_config(win)
        if cfg.relative == "" then
          return
        end
        local ok_b, board = pcall(require, "avim.ui.board")
        local border = (ok_b and type(board.float_border) == "function") and board.float_border() or "rounded"
        pcall(vim.api.nvim_win_set_config, win, {
          border = border,
          title = " Plugin Manager ",
          title_pos = "center",
          footer = " q / <Esc> close · ? help ",
          footer_pos = "center",
        })
        pcall(
          vim.api.nvim_set_option_value,
          "winhighlight",
          "Normal:LazyNormal,FloatBorder:AVimFloatBorder,FloatTitle:AVimFloatTitle,FloatFooter:AVimFloatFooter",
          { scope = "local", win = win }
        )
      end)
    end,
    desc = "Add <Esc> close, consistent border, and footer hint to lazy.nvim float",
  })
end

---@param user_opts? table
---@param extras? table<string, boolean>
function M.setup(user_opts, extras)
  wire_lazy_ui()
  if M.loaded then
    return
  end
  local lazy_root = platform.resolve_lazy_root(nil, vim.g.avim_verify_lazy_root)
  local lazypath = lazy_root .. "/lazy.nvim"
  local uv = vim.uv or vim.loop

  if vim.g.avim_no_bootstrap then
    spec_runner.fallback_load_local_plugins(extras)
    M.loaded = true
    return
  end

  if not uv.fs_stat(lazypath) then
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

  local interactive = #vim.api.nvim_list_uis() > 0
  local opts = M.build_setup_opts(lazy_root, is_std_config, user_opts, interactive)

  local cs_before_lazy = vim.g.colors_name
  vim.g.avim_lazy_fallback_cs = nil
  local ok_setup, setup_err = pcall(lazy.setup, spec, opts)
  if not ok_setup then
    vim.notify("aVim: lazy.setup failed (falling back to local core plugins): " .. tostring(setup_err), vim.log.levels.ERROR)
    spec_runner.fallback_load_local_plugins(extras)
  else
    if (cs_before_lazy == nil or cs_before_lazy == "" or cs_before_lazy == "default") and vim.g.colors_name == "habamax" then
      -- lazy.nvim sets `habamax` as a temporary install-UI fallback; let avim.ui.theme still apply `loong`
      vim.g.avim_lazy_fallback_cs = true
    end
    if interactive and opts.install and opts.install.missing == false then
      notify_missing_plugins_later()
    end
  end
  M.loaded = true
end

return M
