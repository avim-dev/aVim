-- macOS / iOS System Settings-style 2-pane floating Settings Center for aVim (:AVimSettings / <leader>S / Dashboard `s`).
-- Architecture:
--   Left Pane  (NormalSB)    : Category Navigation Rail (Appearance, Editor & UI, Agents & Workflows,
--                              Plugins, Updates & Health, Customization) — moving j/k live-switches the right pane.
--   Right Pane (NormalFloat) : Interactive Controls — iOS-style switches (`──● On` / `○── Off`),
--                              inline segmented pills (`[ A │ B │ C ]`), live Plugin & Update views, and actions.
--   Controls                 : `<Space>` or `<CR>` activates/toggles everywhere; `h`/`l` cycles segments or switches panes;
--                              mouse click works on both panes; `q` / `<Esc>` closes cleanly.

local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")

local M = {}

local CATEGORIES = {
  { id = "appearance", num = "1", icon = "󰏘", icon_uni = "◈", label = "Appearance" },
  { id = "editor",     num = "2", icon = "󰌌", icon_uni = "⌨", label = "Editor & UI" },
  { id = "agents",     num = "3", icon = "󰚩", icon_uni = "◆", label = "Agents" },
  { id = "plugins",    num = "4", icon = "󰏖", icon_uni = "▣", label = "Plugins" },
  { id = "updates",    num = "5", icon = "󰚰", icon_uni = "↻", label = "Updates" },
  { id = "customize",  num = "6", icon = "󰒓", icon_uni = "⚙", label = "Customize" },
}

local TAB_ALIASES = {
  overview = "appearance",
  loong = "appearance",
  ui = "editor",
  agent = "agents",
  workflows = "agents",
  plugin = "plugins",
  lazy = "plugins",
  system = "updates",
  health = "updates",
  update = "updates",
  user = "customize",
}

local active_session = nil

local function cat_icon(cat)
  return icons.use_nerd() and cat.icon or cat.icon_uni
end

local function loong_cfg()
  local ok, cfg = pcall(require, "loong.config")
  if ok and type(cfg) == "table" and type(cfg.get) == "function" then
    return cfg.get()
  end
  return nil
end

local function loong_cmd(subcmd)
  if vim.fn.exists(":Loong") == 2 then
    pcall(vim.cmd, "Loong " .. subcmd)
    return true
  end
  vim.notify("aVim: loong.nvim is not active", vim.log.levels.WARN)
  return false
end

local function step_option(options, cur, delta)
  local n = #options
  if n == 0 then
    return nil
  end
  delta = delta or 1
  for i, opt in ipairs(options) do
    local val = type(opt) == "table" and opt.id or opt
    if val == cur then
      local nxt = options[((i - 1 + delta) % n) + 1]
      return type(nxt) == "table" and nxt.id or nxt
    end
  end
  local first = options[1]
  return type(first) == "table" and first.id or first
end

local function current_input_mode()
  local ok, mode_mod = pcall(require, "avim.core.mode")
  if ok and type(mode_mod) == "table" and type(mode_mod.current) == "function" then
    return mode_mod.current()
  end
  return "vim"
end

local function avim_version()
  local ok, av = pcall(require, "avim")
  if ok and type(av) == "table" and type(av.VERSION) == "string" then
    return av.VERSION
  end
  return "0.2.0"
end

local function nvim_version_str()
  local v = vim.version()
  return ("%d.%d.%d"):format(v.major or 0, v.minor or 0, v.patch or 0)
end

local function loong_themes_list()
  local ok, th = pcall(require, "loong.themes")
  if ok and type(th) == "table" and type(th.ORDER) == "table" and #th.ORDER > 0 then
    return th.ORDER
  end
  return { "封狼居胥", "只此青綠", "昭昭日月" }
end

local function truncate_display(text, max_w)
  local s = tostring(text or "")
  if vim.fn.strdisplaywidth(s) <= max_w then
    return s
  end
  if max_w <= 1 then
    return "…"
  end
  local out, w = "", 0
  local n = vim.fn.strchars(s)
  for i = 0, n - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if w + cw + 1 > max_w then
      break
    end
    out = out .. ch
    w = w + cw
  end
  return out .. "…"
end

local function apply_editor_win_opt(name, value)
  vim.go[name] = value
  for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tp)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if vim.bo[b].buftype == "" and ft ~= "avim-dashboard" and ft ~= "NvimTree"
          and ft ~= "snacks_picker_list" and ft ~= "snacks_picker_input" and ft ~= "snacks_layout_box"
          and ft ~= "avim-agent-dock" and ft ~= "avim-workflow-dock" and ft ~= "avim-review-files"
        then
          pcall(vim.api.nvim_set_option_value, name, value, { scope = "local", win = w })
        end
      end
    end
  end
end

local function collect_lazy_plugins()
  local cfg = package.loaded["lazy.core.config"]
  if type(cfg) ~= "table" or type(cfg.plugins) ~= "table" then
    return nil
  end
  local list = {}
  local loaded_cnt = 0
  for name, p in pairs(cfg.plugins) do
    local is_loaded = type(p._) == "table" and p._.loaded ~= nil
    if is_loaded then
      loaded_cnt = loaded_cnt + 1
    end
    local is_local = type(p.dir) == "string" and p._.is_local == true
    list[#list + 1] = {
      name = name,
      loaded = is_loaded,
      is_local = is_local,
      branch = type(p.branch) == "string" and p.branch or nil,
    }
  end
  table.sort(list, function(a, b)
    if a.loaded ~= b.loaded then
      return a.loaded
    end
    return a.name:lower() < b.name:lower()
  end)
  return { items = list, total = #list, loaded = loaded_cnt, lazy = #list - loaded_cnt }
end

local function build_category_rows(cat_id, ctx)
  local close_and_run = ctx.close_and_run
  local rerender = ctx.rerender
  local lc = loong_cfg()

  if cat_id == "appearance" then
    local rows = {
      { section = "Theme & Colorscheme" },
      {
        kind = "action",
        label = "Colorscheme",
        value = vim.g.colors_name or "default",
        run = function() close_and_run("AVimTheme") end,
      },
    }

    if lc then
      local theme_opts = {}
      for _, name in ipairs(loong_themes_list()) do
        theme_opts[#theme_opts + 1] = { id = name, label = name }
      end
      rows[#rows + 1] = {
        kind = "segment",
        label = "Sub-theme",
        value = tostring(lc.theme or "只此青綠"),
        options = theme_opts,
        on_change = function(v)
          loong_cmd("theme " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Variant",
        value = tostring(lc.variant or "default"),
        options = {
          { id = "default", label = "玄墨" },
          { id = "blade", label = "霜刃" },
          { id = "paper", label = "宣紙" },
        },
        on_change = function(v)
          loong_cmd("variant " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Accent",
        value = tostring(lc.accent or "shichen"),
        options = {
          { id = "shichen", label = "時辰" },
          { id = "cinnabar", label = "朱砂" },
        },
        on_change = function(v)
          loong_cmd("accent " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Loong Mode",
        value = tostring(lc.mode or "theme"),
        options = {
          { id = "theme", label = "Theme" },
          { id = "colorscheme", label = "Color" },
          { id = "components", label = "UI Only" },
        },
        on_change = function(v)
          loong_cmd("mode " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = { section = "Borders & Chrome" }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Pane Border",
        value = tostring(lc.border or "meander"),
        options = {
          { id = "meander", label = "回紋" },
          { id = "lattice", label = "格柵" },
          { id = "ice", label = "冰裂" },
          { id = "gap", label = "留白" },
          { id = "none", label = "無" },
        },
        on_change = function(v)
          loong_cmd("border " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Frame Corner",
        value = tostring(lc.frame_corner or "square"),
        options = {
          { id = "square", label = "方角" },
          { id = "round", label = "圓角" },
          { id = "meander", label = "回紋" },
        },
        on_change = function(v)
          loong_cmd("frame_corner " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Focus Frame",
        value = tostring(lc.pane_frame_mode or "flash"),
        options = {
          { id = "flash", label = "閃現" },
          { id = "always", label = "常駐" },
          { id = "off", label = "關閉" },
        },
        on_change = function(v)
          loong_cmd("pane_frame_mode " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Statusline Flag",
        value = tostring(lc.flag or "arrow"),
        options = {
          { id = "arrow", label = "箭頭" },
          { id = "round", label = "圓弧" },
          { id = "slant", label = "斜切" },
          { id = "none", label = "無" },
        },
        on_change = function(v)
          loong_cmd("flag " .. v)
          rerender()
        end,
      }
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = { section = "Visual Switches" }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Transparent Background",
        value = lc.transparent == true,
        toggle = function()
          loong_cmd("transparent")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Dim Inactive Panes",
        value = lc.dim_inactive ~= false,
        toggle = function()
          loong_cmd("dim_inactive")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Sidebar Card Frame",
        value = lc.card_frame ~= false,
        toggle = function()
          loong_cmd("card_frame")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Mode Seal (印章)",
        value = lc.seal ~= false,
        toggle = function()
          loong_cmd("seal")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Chinese Hour Clock (時辰)",
        value = lc.clock ~= false,
        toggle = function()
          loong_cmd("clock")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Italic Comments",
        value = lc.italic_comments ~= false,
        toggle = function()
          loong_cmd("italic_comments")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Bold Keywords",
        value = lc.bold_keywords == true,
        toggle = function()
          loong_cmd("bold_keywords")
          rerender()
        end,
      }
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = {
        kind = "action",
        label = "Reset Loong Defaults",
        value = "reset",
        run = function()
          local ok_c, lcfg = pcall(require, "loong.config")
          if ok_c and type(lcfg.reset) == "function" then
            lcfg.reset()
            pcall(vim.cmd.colorscheme, "loong")
            vim.notify("loong: defaults restored", vim.log.levels.INFO)
          end
          rerender()
        end,
      }
    end
    return rows
  end

  if cat_id == "editor" then
    local line_num_mode = not vim.go.number and "off" or (vim.go.relativenumber and "relative" or "absolute")
    local rows = {
      { section = "Input & Editing" },
      {
        kind = "segment",
        label = "Input Mode",
        value = current_input_mode(),
        options = {
          { id = "vim", label = "Vim" },
          { id = "mouse", label = "Mouse" },
        },
        on_change = function(v)
          require("avim.core.mode").apply(v, { persist = true })
          rerender()
        end,
      },
      {
        kind = "segment",
        label = "Line Numbers",
        value = line_num_mode,
        options = {
          { id = "relative", label = "Relative" },
          { id = "absolute", label = "Absolute" },
          { id = "off", label = "Off" },
        },
        on_change = function(v)
          if v == "relative" then
            apply_editor_win_opt("number", true)
            apply_editor_win_opt("relativenumber", true)
          elseif v == "absolute" then
            apply_editor_win_opt("number", true)
            apply_editor_win_opt("relativenumber", false)
          else
            apply_editor_win_opt("number", false)
            apply_editor_win_opt("relativenumber", false)
          end
          rerender()
        end,
      },
      {
        kind = "switch",
        label = "Word Wrap",
        value = vim.go.wrap == true,
        toggle = function()
          apply_editor_win_opt("wrap", not vim.go.wrap)
          rerender()
        end,
      },
      {
        kind = "switch",
        label = "Cursor Line Highlight",
        value = vim.go.cursorline == true,
        toggle = function()
          apply_editor_win_opt("cursorline", not vim.go.cursorline)
          rerender()
        end,
      },
      {
        kind = "switch",
        label = "System Clipboard Sync",
        value = tostring(vim.o.clipboard or ""):find("unnamed", 1, true) ~= nil,
        toggle = function()
          if tostring(vim.o.clipboard or ""):find("unnamed", 1, true) then
            vim.o.clipboard = ""
          else
            vim.o.clipboard = "unnamedplus"
          end
          rerender()
        end,
      },
      { blank = true },
      { section = "Workspace Surfaces" },
      {
        kind = "switch",
        label = "Top Buffer Cards (bufferline)",
        value = vim.o.showtabline == 2,
        toggle = function()
          vim.o.showtabline = vim.o.showtabline == 2 and 0 or 2
          rerender()
        end,
      },
      {
        kind = "switch",
        label = "Diagnostics Display",
        value = vim.diagnostic.is_enabled(),
        toggle = function()
          vim.diagnostic.enable(not vim.diagnostic.is_enabled())
          rerender()
        end,
      },
    }

    if vim.fn.exists(":Noice") == 2 then
      local ok_nc, ncfg = pcall(require, "noice.config")
      local noice_on = ok_nc and type(ncfg) == "table" and ncfg._running == true
      rows[#rows + 1] = {
        kind = "switch",
        label = "Floating Cmdline (noice)",
        value = noice_on,
        toggle = function()
          pcall(vim.cmd, noice_on and "Noice disable" or "Noice enable")
          rerender()
        end,
      }
    end

    local md_mod = package.loaded["avim.markdown"]
    if type(md_mod) == "table" and type(md_mod.is_enabled) == "function" then
      rows[#rows + 1] = {
        kind = "switch",
        label = "Markdown Reading Render",
        value = md_mod.is_enabled(),
        toggle = function()
          md_mod.toggle()
          rerender()
        end,
      }
    end

    local ok_gs, gs_cfg = pcall(require, "gitsigns.config")
    if ok_gs and type(gs_cfg) == "table" and type(gs_cfg.config) == "table" then
      rows[#rows + 1] = {
        kind = "switch",
        label = "Inline Git Blame (gitsigns)",
        value = gs_cfg.config.current_line_blame == true,
        toggle = function()
          local ok_g, gs = pcall(require, "gitsigns")
          if ok_g and type(gs.toggle_current_line_blame) == "function" then
            gs.toggle_current_line_blame()
          end
          rerender()
        end,
      }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "Quick Utilities" }
    rows[#rows + 1] = {
      kind = "action",
      label = "Open Persistent Scratchpad",
      value = "<leader>.",
      run = function() close_and_run("AVimScratch") end,
    }
    rows[#rows + 1] = {
      kind = "action",
      label = "Open Floating LazyGit",
      value = "<leader>gg",
      run = function() close_and_run("LazyGit") end,
    }
    return rows
  end

  if cat_id == "agents" then
    local agent = require("avim.agent")
    local roles = require("avim.agent.roles")
    local snap = roles.snapshot()
    local runnable = agent.runnable_profiles()
    local cli_names = #runnable > 0 and table.concat(runnable, ", ") or "none detected"

    local rows = {
      { section = "Installed CLIs" },
      { info = true, label = "Detected", value = ("%d ready  ·  %s"):format(#runnable, cli_names) },
      { blank = true },
      { section = "Workflow Defaults" },
    }

    if #runnable > 0 then
      local cli_opts = {}
      for _, name in ipairs(runnable) do
        cli_opts[#cli_opts + 1] = { id = name, label = name }
      end
      rows[#rows + 1] = {
        kind = "segment",
        label = "Main Agent",
        value = tostring(snap.main or runnable[1]),
        options = cli_opts,
        on_change = function(v)
          roles.set_main(v)
          rerender()
        end,
      }
    end

    rows[#rows + 1] = {
      kind = "segment",
      label = "Default Workflow",
      value = tostring(snap.default_workflow or "sdd"),
      options = {
        { id = "sdd", label = "SDD" },
        { id = "audit", label = "Audit" },
        { id = "wiki", label = "Wiki" },
      },
      on_change = function(v)
        roles.apply_preset_change("workflow", "default_workflow", v)
        rerender()
      end,
    }
    rows[#rows + 1] = {
      kind = "segment",
      label = "Workflow Mode",
      value = tostring(snap.mode or "preset"),
      options = {
        { id = "preset", label = "Preset (Team)" },
        { id = "simple", label = "Simple (Solo)" },
      },
      on_change = function(v)
        roles.apply_preset_change("mode", "mode", v)
        rerender()
      end,
    }

    local ok_ap, ap = pcall(require, "agent-powers")
    if ok_ap and type(ap) == "table" and type(ap.configure) == "function" then
      local ap_cfg = ap.configure()
      rows[#rows + 1] = {
        kind = "segment",
        label = "Audit Storage",
        value = tostring(ap_cfg.audit_storage or "state"),
        options = {
          { id = "state", label = "State (Isolated)" },
          { id = "project", label = "Project" },
        },
        on_change = function(v)
          ap.configure({ audit_storage = v })
          rerender()
        end,
      }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "Configuration & Skills" }
    rows[#rows + 1] = {
      kind = "action",
      label = "Workflow Role & Mode Presets",
      value = "<leader>pp",
      run = function()
        close_and_run(function() require("avim.workflow").presets() end)
      end,
    }
    rows[#rows + 1] = {
      kind = "action",
      label = "Edit CLI Agent Config Files",
      value = ":AVimAgentConfig",
      run = function() close_and_run("AVimAgentConfig") end,
    }
    if vim.fn.exists(":AgentPowersLinkSkills") == 2 then
      rows[#rows + 1] = {
        kind = "action",
        label = "Live-Link Global Skills (All CLIs)",
        value = ":AgentPowersLinkSkills",
        run = function() close_and_run("AgentPowersLinkSkills") end,
      }
      rows[#rows + 1] = {
        kind = "action",
        label = "Copy-Sync Global Skills",
        value = ":AgentPowersSyncSkills",
        run = function() close_and_run("AgentPowersSyncSkills") end,
      }
    end
    return rows
  end

  if cat_id == "plugins" then
    local pinfo = collect_lazy_plugins()
    local rows = {
      { section = "Plugin Manager (lazy.nvim)" },
    }
    if pinfo then
      rows[#rows + 1] = {
        info = true,
        label = "Summary",
        value = ("%d total  ·  %d loaded  ·  %d lazy"):format(pinfo.total, pinfo.loaded, pinfo.lazy),
      }
    else
      rows[#rows + 1] = { info = true, label = "Status", value = "lazy.nvim not loaded (offline fallback)" }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "Quick Actions" }
    local function lazy_action(subcmd)
      return function()
        close_and_run(function()
          if package.loaded["lazy"] then
            vim.cmd(subcmd)
          else
            vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
          end
        end)
      end
    end
    rows[#rows + 1] = { kind = "action", label = "Sync All Plugins (Install + Clean + Update)", value = ":Lazy sync", run = lazy_action("Lazy sync") }
    rows[#rows + 1] = { kind = "action", label = "Update Plugins", value = ":Lazy update", run = lazy_action("Lazy update") }
    rows[#rows + 1] = { kind = "action", label = "Install Missing Plugins", value = ":Lazy install", run = lazy_action("Lazy install") }
    rows[#rows + 1] = { kind = "action", label = "Clean Unused Plugins", value = ":Lazy clean", run = lazy_action("Lazy clean") }
    rows[#rows + 1] = { kind = "action", label = "Open Full :Lazy Console", value = ":Lazy", run = lazy_action("Lazy") }

    if pinfo and #pinfo.items > 0 then
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = { section = "Installed Plugins (" .. tostring(#pinfo.items) .. ")" }
      for _, p in ipairs(pinfo.items) do
        local tag = p.loaded and "● loaded" or "○ lazy"
        if p.is_local then
          tag = tag .. " · local"
        end
        rows[#rows + 1] = {
          kind = "action",
          label = p.name,
          value = tag,
          value_hl = p.loaded and "AVimSettingsValueAccent" or "AVimMuted",
          run = function()
            if not p.loaded and package.loaded["lazy"] then
              pcall(require("lazy").load, { plugins = { p.name } })
              vim.notify("aVim: loaded plugin " .. p.name, vim.log.levels.INFO)
              rerender()
            else
              close_and_run("Lazy")
            end
          end,
        }
      end
    end
    return rows
  end

  if cat_id == "updates" then
    local git_ok = platform.resolve_executable("git") ~= nil
    local lg_ok = platform.resolve_executable("lazygit") ~= nil
    local appname = vim.env.NVIM_APPNAME or "nvim"
    local rows = {
      { section = "Environment" },
      { info = true, label = "aVim / Neovim", value = ("aVim %s  ·  Neovim %s"):format(avim_version(), nvim_version_str()) },
      { info = true, label = "App Isolation", value = "NVIM_APPNAME=" .. appname },
      { info = true, label = "Tools", value = ("git: %s  ·  lazygit: %s"):format(git_ok and "ready" or "missing", lg_ok and "ready" or "missing") },
      { info = true, label = "Config Dir", value = platform.config_root() },
      { info = true, label = "Repo State", value = ctx.repo_status or "checking..." },
      { blank = true },
      { section = "Software Update" },
      {
        kind = "action",
        label = "Update aVim & Sync All Plugins",
        value = ":AVimUpdate",
        run = function() close_and_run("AVimUpdate") end,
      },
      {
        kind = "action",
        label = "Update aVim Repo Only (Skip Plugins)",
        value = ":AVimUpdate!",
        run = function() close_and_run("AVimUpdate!") end,
      },
      { blank = true },
      { section = "System Health Checks" },
      {
        kind = "action",
        label = "Run aVim Health Check",
        value = ":checkhealth avim",
        run = function() close_and_run("checkhealth avim") end,
      },
      {
        kind = "action",
        label = "Run Loong Theme Health Check",
        value = ":checkhealth loong",
        run = function() close_and_run("checkhealth loong") end,
      },
    }
    if package.loaded["agent-powers"] then
      rows[#rows + 1] = {
        kind = "action",
        label = "Run agent-powers Health Check",
        value = ":checkhealth agent-powers",
        run = function() close_and_run("checkhealth agent-powers") end,
      }
    end
    return rows
  end

  -- Customization tab
  local udir = platform.user_dir()
  local has_cfg = vim.fn.filereadable(udir .. "/config.lua") == 1
  local has_init = vim.fn.filereadable(udir .. "/init.lua") == 1
  local u_plugins = vim.fn.glob(udir .. "/plugins/*.lua", false, true)
  local u_wfs = vim.fn.glob(udir .. "/workflows/*/workflow.json", false, true)

  return {
    { section = "Personal Layer (lua/user/)" },
    { info = true, label = "Directory", value = udir },
    { info = true, label = "Files", value = ("config.lua: %s  ·  init.lua: %s"):format(has_cfg and "yes" or "none", has_init and "yes" or "none") },
    { info = true, label = "Extensions", value = ("%d plugin spec(s)  ·  %d user workflow(s)"):format(#u_plugins, #u_wfs) },
    { blank = true },
    { section = "AI & Manual Customization" },
    {
      kind = "action",
      label = "Customize aVim with AI Agent",
      value = ":AVimCustomize",
      run = function() close_and_run("AVimCustomize") end,
    },
    {
      kind = "action",
      label = "Edit Declarative Config (lua/user/config.lua)",
      value = "config.lua",
      run = function()
        close_and_run(function()
          vim.fn.mkdir(udir, "p")
          require("avim.core.fs").open_file(udir .. "/config.lua")
        end)
      end,
    },
    {
      kind = "action",
      label = "Edit Imperative Entry (lua/user/init.lua)",
      value = ":AVimCustomizeEdit",
      run = function() close_and_run("AVimCustomizeEdit") end,
    },
    {
      kind = "action",
      label = "Verify lua/user/ Syntax & Startup",
      value = ":AVimCustomizeVerify",
      run = function() close_and_run("AVimCustomizeVerify") end,
    },
    {
      kind = "action",
      label = "Rollback Previous lua/user/ Backup",
      value = ":AVimCustomizeRollback",
      run = function() close_and_run("AVimCustomizeRollback") end,
    },
    {
      kind = "action",
      label = "Browse aVim Config Files",
      value = ":AVimConfigFiles",
      run = function() close_and_run("AVimConfigFiles") end,
    },
  }
end

---Close the Settings Center floating windows if open.
function M.close()
  local s = active_session
  if not s then
    return
  end
  active_session = nil
  s.closing = true
  if s.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, s.augroup)
  end
  for _, w in ipairs({ s.wins.right, s.wins.left, s.wins.footer }) do
    if w and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  if s.prev_win and vim.api.nvim_win_is_valid(s.prev_win) then
    pcall(vim.api.nvim_set_current_win, s.prev_win)
  end
end

---Open the macOS / iPhone-style 2-pane floating Settings Center.
---@param opts? { tab?: string }
---@return integer|nil right_win, integer|nil right_buf
function M.open(opts)
  opts = opts or {}
  M.close()

  local board = require("avim.ui.board")
  local prev_win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(prev_win) and vim.api.nvim_win_get_config(prev_win).relative ~= "" then
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        prev_win = w
        break
      end
    end
  end

  local cat_idx = 1
  if type(opts.tab) == "string" and opts.tab ~= "" then
    local target = TAB_ALIASES[opts.tab:lower()] or opts.tab:lower()
    for i, c in ipairs(CATEGORIES) do
      if c.id == target then
        cat_idx = i
        break
      end
    end
  end

  local cols = math.max(76, vim.o.columns)
  local rows = math.max(22, vim.o.lines)
  local total_w = math.min(104, math.max(74, cols - 10))
  local panel_h = math.min(30, math.max(20, rows - 8))
  local left_w = 24
  local gap = 1
  local right_w = math.max(46, total_w - left_w - gap - 4) -- subtract borders (2 each)
  local full_span = (left_w + 2) + gap + (right_w + 2)
  local origin_col = math.max(1, math.floor((cols - full_span) / 2))
  local origin_row = math.max(1, math.floor((rows - (panel_h + 3)) / 2))

  local left_buf = board.create_scratch("avim-settings-nav")
  local right_buf = board.create_scratch("avim-settings")
  local footer_buf = board.create_scratch("avim-settings-footer")
  local ns_left = vim.api.nvim_create_namespace("avim_settings_left")
  local ns_right = vim.api.nvim_create_namespace("avim_settings_right")
  local ns_foot = vim.api.nvim_create_namespace("avim_settings_foot")

  local left_win = vim.api.nvim_open_win(left_buf, false, {
    relative = "editor",
    row = origin_row,
    col = origin_col,
    width = left_w,
    height = panel_h,
    style = "minimal",
    border = "solid",
    title = " Settings ",
    title_pos = "center",
    zindex = 75,
  })
  vim.wo[left_win].cursorline = false
  vim.wo[left_win].wrap = false

  local right_win = vim.api.nvim_open_win(right_buf, true, {
    relative = "editor",
    row = origin_row,
    col = origin_col + left_w + 2 + gap,
    width = right_w,
    height = panel_h,
    style = "minimal",
    border = "solid",
    title = " " .. CATEGORIES[cat_idx].label .. " ",
    title_pos = "left",
    zindex = 76,
  })
  vim.wo[right_win].cursorline = true
  vim.wo[right_win].wrap = false

  local footer_win = vim.api.nvim_open_win(footer_buf, false, {
    relative = "editor",
    row = origin_row + panel_h + 2,
    col = origin_col,
    width = full_span,
    height = 1,
    style = "minimal",
    border = "none",
    focusable = false,
    zindex = 75,
  })
  vim.wo[footer_win].cursorline = false
  vim.wo[footer_win].wrap = false
  vim.wo[footer_win].winhighlight = "Normal:AVimStatusBar,NormalFloat:AVimStatusBar"

  local session = {
    prev_win = prev_win,
    wins = { left = left_win, right = right_win, footer = footer_win },
    bufs = { left = left_buf, right = right_buf, footer = footer_buf },
    cat_idx = cat_idx,
    focus = "right", -- "left" | "right"
    sel_nav_idx = 1,
    left_row_to_cat = {},
    right_row_entries = {},
    right_nav_rows = {},
    repo_status = "checking...",
    closing = false,
  }
  active_session = session

  local function close_and_run(cmd)
    M.close()
    vim.schedule(function()
      if type(cmd) == "function" then
        cmd()
      elseif type(cmd) == "string" and cmd ~= "" then
        vim.cmd(cmd)
      end
    end)
  end

  local function update_pane_chrome()
    local cur = vim.api.nvim_get_current_win()
    if cur == left_win then
      session.focus = "left"
    elseif cur == right_win then
      session.focus = "right"
    end
    local l_border = session.focus == "left" and "AVimFloatBorderActive" or "AVimFloatBorder"
    local r_border = session.focus == "right" and "AVimFloatBorderActive" or "AVimFloatBorder"
    if vim.api.nvim_win_is_valid(left_win) then
      local l_title = session.focus == "left" and "AVimFloatTitle" or "AVimFloatFooter"
      vim.wo[left_win].winhighlight = ("Normal:AVimDockNormal,NormalFloat:AVimDockNormal,FloatBorder:AVimDockNormal,FloatTitle:%s"):format(l_title)
    end
    if vim.api.nvim_win_is_valid(right_win) then
      local r_title = session.focus == "right" and "AVimFloatTitle" or "AVimFloatFooter"
      vim.wo[right_win].winhighlight = ("Normal:NormalFloat,FloatBorder:%s,FloatTitle:%s,CursorLine:AVimSelectBg"):format(r_border, r_title)
    end
  end

  local function render_left()
    if not (vim.api.nvim_buf_is_valid(left_buf) and vim.api.nvim_win_is_valid(left_win)) then
      return
    end
    local lw = vim.api.nvim_win_get_width(left_win)
    local lines = { "" }
    local spans_by_row = {}
    local row_map = {}

    local hdr, hdr_sp = board.build_row({ { "  " }, { "SYSTEM", "AVimSettingsNavMuted" } })
    lines[#lines + 1] = hdr
    spans_by_row[#lines] = hdr_sp
    lines[#lines + 1] = ""

    for i, cat in ipairs(CATEGORIES) do
      local active = (i == session.cat_idx)
      local ptr = active and "▸" or " "
      local ic = cat_icon(cat)
      local prefix = (" %s %s  "):format(ptr, ic)
      local lbl = truncate_display(cat.label, math.max(8, lw - vim.fn.strdisplaywidth(prefix) - 4))
      local used = vim.fn.strdisplaywidth(prefix) + vim.fn.strdisplaywidth(lbl)
      local pad_r = math.max(1, lw - used - 2)
      local row_hl = active and "AVimSettingsNavSel" or "AVimSettingsNavItem"
      local num_hl = active and "AVimSettingsNavSel" or "AVimSettingsNavMuted"
      local l, sp = board.build_row({
        { prefix, row_hl },
        { lbl, row_hl },
        { string.rep(" ", pad_r), row_hl },
        { cat.num .. " ", num_hl },
      })
      lines[#lines + 1] = l
      spans_by_row[#lines] = sp
      row_map[#lines] = i
      lines[#lines + 1] = ""
    end

    session.left_row_to_cat = row_map
    board.render(left_buf, ns_left, lines, spans_by_row)
    for r, idx in pairs(row_map) do
      if idx == session.cat_idx then
        pcall(vim.api.nvim_win_set_cursor, left_win, { r, 2 })
        break
      end
    end
  end

  local render_all

  local function render_right()
    if not (vim.api.nvim_buf_is_valid(right_buf) and vim.api.nvim_win_is_valid(right_win)) then
      return
    end
    local cat = CATEGORIES[session.cat_idx]
    pcall(vim.api.nvim_win_set_config, right_win, {
      title = (" %s %s "):format(cat_icon(cat), cat.label),
      title_pos = "left",
    })

    local rw = math.max(44, vim.api.nvim_win_get_width(right_win))
    local margin = "   "
    local margin_w = 3
    local inner_w = rw - margin_w * 2
    local lines = { "" }
    local spans_by_row = {}
    local row_entries = {}
    local nav_rows = {}

    local function push(segs)
      local l, sp = board.build_row(segs)
      lines[#lines + 1] = l
      if sp and #sp > 0 then
        spans_by_row[#lines] = sp
      end
      return #lines
    end

    local entries = build_category_rows(cat.id, {
      close_and_run = close_and_run,
      rerender = function() render_all() end,
      repo_status = session.repo_status,
    })

    for _, entry in ipairs(entries) do
      if entry.blank then
        lines[#lines + 1] = ""
      elseif entry.section then
        local title_txt = entry.section
        local rule_len = math.max(4, inner_w - vim.fn.strdisplaywidth(title_txt) - 2)
        push({
          { margin },
          { title_txt, "AVimSection" },
          { "  " },
          { string.rep("─", rule_len), "AVimSubtle" },
        })
      elseif entry.info then
        local k_w = 14
        local v_w = math.max(12, inner_w - k_w - 2)
        push({
          { margin },
          { truncate_display(entry.label, k_w), "AVimMuted", k_w },
          { "  " },
          { truncate_display(entry.value or "", v_w), "AVimLabel" },
        })
      elseif entry.kind == "switch" then
        local is_on = entry.value == true
        local pill_txt = is_on and "──●  On " or "○──  Off"
        local pill_w = vim.fn.strdisplaywidth(pill_txt)
        local lbl_budget = math.max(14, inner_w - pill_w - 4)
        local lbl_txt = truncate_display(entry.label, lbl_budget)
        local gap = math.max(2, inner_w - vim.fn.strdisplaywidth(lbl_txt) - pill_w)
        local r = push({
          { margin },
          { lbl_txt, "AVimLabel" },
          { string.rep(" ", gap) },
          { pill_txt, is_on and "AVimSettingsSwitchOn" or "AVimSettingsSwitchOff" },
        })
        row_entries[r] = entry
        nav_rows[#nav_rows + 1] = r
      elseif entry.kind == "segment" then
        local active_label = tostring(entry.value or "")
        for _, opt in ipairs(entry.options or {}) do
          if opt.id == entry.value then
            active_label = opt.label
            break
          end
        end
        local pill_txt = " " .. active_label .. " "
        local seg_w = 2 + vim.fn.strdisplaywidth(pill_txt) + 2 -- "‹ " + pill + " ›"
        local lbl_budget = math.max(14, inner_w - seg_w - 2)
        local lbl_txt = truncate_display(entry.label, lbl_budget)
        local gap = math.max(2, inner_w - vim.fn.strdisplaywidth(lbl_txt) - seg_w)
        local r = push({
          { margin },
          { lbl_txt, "AVimLabel" },
          { string.rep(" ", gap) },
          { "‹ ", "AVimMuted" },
          { pill_txt, "AVimSettingsTabActive" },
          { " ›", "AVimMuted" },
        })
        row_entries[r] = entry
        nav_rows[#nav_rows + 1] = r
      else
        -- Action row with right-aligned value + macOS chevron `›`
        local val_raw = tostring(entry.value or "")
        local val_max = math.min(24, math.floor(inner_w * 0.38))
        local val_txt = val_raw ~= "" and (truncate_display(val_raw, val_max) .. "  ›") or "›"
        local val_w = vim.fn.strdisplaywidth(val_txt)
        local lbl_budget = math.max(14, inner_w - val_w - 2)
        local lbl_txt = truncate_display(entry.label, lbl_budget)
        local gap = math.max(2, inner_w - vim.fn.strdisplaywidth(lbl_txt) - val_w)
        local r = push({
          { margin },
          { lbl_txt, "AVimLabel" },
          { string.rep(" ", gap) },
          { val_txt, entry.value_hl or "AVimSettingsValue" },
        })
        row_entries[r] = entry
        nav_rows[#nav_rows + 1] = r
      end
    end

    lines[#lines + 1] = ""
    session.right_row_entries = row_entries
    session.right_nav_rows = nav_rows
    board.render(right_buf, ns_right, lines, spans_by_row)

    if #nav_rows > 0 then
      session.sel_nav_idx = math.max(1, math.min(#nav_rows, session.sel_nav_idx))
      pcall(vim.api.nvim_win_set_cursor, right_win, { nav_rows[session.sel_nav_idx], margin_w })
    end
  end

  local function render_footer()
    if not vim.api.nvim_buf_is_valid(footer_buf) then
      return
    end
    local segs = session.focus == "left"
        and {
          { "  " },
          { "j/k", "AVimKey" }, { " category   ", "AVimMuted" },
          { "␣ / ↵ / l", "AVimKey" }, { " enter pane   ", "AVimMuted" },
          { "1-6", "AVimKey" }, { " jump   ", "AVimMuted" },
          { "q / ⎋", "AVimKey" }, { " close", "AVimMuted" },
        }
      or {
          { "  " },
          { "j/k", "AVimKey" }, { " move   ", "AVimMuted" },
          { "␣ / ↵", "AVimKey" }, { " toggle / run   ", "AVimMuted" },
          { "h/l", "AVimKey" }, { " prev/next or pane   ", "AVimMuted" },
          { "Tab", "AVimKey" }, { " switch pane   ", "AVimMuted" },
          { "q / ⎋", "AVimKey" }, { " close", "AVimMuted" },
        }
    local l, sp = board.build_row(segs)
    board.render(footer_buf, ns_foot, { l }, { [1] = sp })
  end

  render_all = function()
    if session.closing then
      return
    end
    update_pane_chrome()
    render_left()
    render_right()
    render_footer()
  end

  local function select_category(next_idx, focus_right)
    session.cat_idx = ((next_idx - 1) % #CATEGORIES) + 1
    session.sel_nav_idx = 1
    if focus_right and vim.api.nvim_win_is_valid(right_win) then
      vim.api.nvim_set_current_win(right_win)
    end
    render_all()
  end

  local function focus_pane(which)
    local target = which == "left" and left_win or right_win
    if target and vim.api.nvim_win_is_valid(target) then
      vim.api.nvim_set_current_win(target)
      render_all()
    end
  end

  local function move_right(delta)
    local total = #session.right_nav_rows
    if total == 0 then
      return
    end
    session.sel_nav_idx = ((session.sel_nav_idx - 1 + delta) % total) + 1
    pcall(vim.api.nvim_win_set_cursor, right_win, { session.right_nav_rows[session.sel_nav_idx], 3 })
  end

  local function activate_right(delta)
    if not vim.api.nvim_win_is_valid(right_win) then
      return
    end
    local r = vim.api.nvim_win_get_cursor(right_win)[1]
    local entry = session.right_row_entries[r]
    if not entry then
      return
    end
    if entry.kind == "switch" and type(entry.toggle) == "function" then
      entry.toggle()
    elseif entry.kind == "segment" and type(entry.on_change) == "function" then
      local nxt = step_option(entry.options, entry.value, delta or 1)
      if nxt ~= nil then
        entry.on_change(nxt)
      end
    elseif type(entry.run) == "function" then
      entry.run()
    end
  end

  render_all()

  -- Populate async git repo clean/dirty status for Updates category without blocking open
  local ok_upd, updater = pcall(require, "avim.core.updater")
  if ok_upd and type(updater.check_update_safety_async) == "function" then
    updater.check_update_safety_async(nil, function(safe, reason)
      if session.closing then
        return
      end
      session.repo_status = safe and "clean (ready to update)" or tostring(reason)
      if CATEGORIES[session.cat_idx].id == "updates" then
        render_right()
      end
    end)
  end

  -- Shared bindings for both panes (`nowait = true` so `<Space>` activates immediately without which-key delay)
  local function bind_common(buf)
    local bopts = { buffer = buf, silent = true, nowait = true }
    vim.keymap.set("n", "q", M.close, bopts)
    vim.keymap.set("n", "<Esc>", M.close, bopts)
    vim.keymap.set("n", "<C-c>", M.close, bopts)
    for i = 1, #CATEGORIES do
      vim.keymap.set("n", tostring(i), function()
        select_category(i, true)
      end, bopts)
    end
    vim.keymap.set("n", "<Tab>", function()
      focus_pane(session.focus == "left" and "right" or "left")
    end, bopts)
    vim.keymap.set("n", "<S-Tab>", function()
      focus_pane(session.focus == "left" and "right" or "left")
    end, bopts)
  end

  bind_common(left_buf)
  bind_common(right_buf)

  -- Left Rail bindings: j/k live-switches categories, Space/Enter/l enters the right pane
  local lopts = { buffer = left_buf, silent = true, nowait = true }
  vim.keymap.set("n", "j", function() select_category(session.cat_idx + 1, false) end, lopts)
  vim.keymap.set("n", "<Down>", function() select_category(session.cat_idx + 1, false) end, lopts)
  vim.keymap.set("n", "k", function() select_category(session.cat_idx - 1, false) end, lopts)
  vim.keymap.set("n", "<Up>", function() select_category(session.cat_idx - 1, false) end, lopts)
  vim.keymap.set("n", "<Space>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<CR>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "l", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<Right>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if mp and mp.winid == left_win and session.left_row_to_cat[mp.line] then
      select_category(session.left_row_to_cat[mp.line], false)
    end
  end, lopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if mp and mp.winid == left_win and session.left_row_to_cat[mp.line] then
      select_category(session.left_row_to_cat[mp.line], true)
    end
  end, lopts)

  -- Right Pane bindings: Space/Enter toggles or triggers, h/l cycles segments (or h returns to left rail)
  local ropts = { buffer = right_buf, silent = true, nowait = true }
  vim.keymap.set("n", "j", function() move_right(1) end, ropts)
  vim.keymap.set("n", "<Down>", function() move_right(1) end, ropts)
  vim.keymap.set("n", "k", function() move_right(-1) end, ropts)
  vim.keymap.set("n", "<Up>", function() move_right(-1) end, ropts)
  vim.keymap.set("n", "<Space>", function() activate_right(1) end, ropts)
  vim.keymap.set("n", "<CR>", function() activate_right(1) end, ropts)
  vim.keymap.set("n", "l", function()
    local r = vim.api.nvim_win_get_cursor(right_win)[1]
    local entry = session.right_row_entries[r]
    if entry and (entry.kind == "segment" or entry.kind == "switch") then
      activate_right(1)
    end
  end, ropts)
  vim.keymap.set("n", "<Right>", function()
    local r = vim.api.nvim_win_get_cursor(right_win)[1]
    local entry = session.right_row_entries[r]
    if entry and (entry.kind == "segment" or entry.kind == "switch") then
      activate_right(1)
    end
  end, ropts)
  vim.keymap.set("n", "h", function()
    local r = vim.api.nvim_win_get_cursor(right_win)[1]
    local entry = session.right_row_entries[r]
    if entry and entry.kind == "segment" then
      activate_right(-1)
    else
      focus_pane("left")
    end
  end, ropts)
  vim.keymap.set("n", "<Left>", function()
    local r = vim.api.nvim_win_get_cursor(right_win)[1]
    local entry = session.right_row_entries[r]
    if entry and entry.kind == "segment" then
      activate_right(-1)
    else
      focus_pane("left")
    end
  end, ropts)
  vim.keymap.set("n", "<BS>", function() focus_pane("left") end, ropts)
  vim.keymap.set("n", "<LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if mp and mp.winid == right_win and session.right_row_entries[mp.line] then
      for i, nr in ipairs(session.right_nav_rows) do
        if nr == mp.line then
          session.sel_nav_idx = i
          break
        end
      end
      pcall(vim.api.nvim_win_set_cursor, right_win, { mp.line, 3 })
      local entry = session.right_row_entries[mp.line]
      if entry and (entry.kind == "switch" or entry.kind == "segment") then
        activate_right(1)
      end
    end
  end, ropts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if mp and mp.winid == right_win and session.right_row_entries[mp.line] then
      pcall(vim.api.nvim_win_set_cursor, right_win, { mp.line, 3 })
      activate_right(1)
    end
  end, ropts)

  session.augroup = vim.api.nvim_create_augroup("avim_settings_" .. right_buf, { clear = true })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = session.augroup,
    callback = function()
      if session.closing then
        return
      end
      local cur = vim.api.nvim_get_current_win()
      if cur == left_win or cur == right_win then
        update_pane_chrome()
        render_footer()
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = session.augroup,
    callback = function(ev)
      if session.closing then
        return
      end
      local cw = tonumber(ev.match)
      if cw == left_win or cw == right_win then
        vim.schedule(M.close)
      end
    end,
  })

  return right_win, right_buf
end

function M.setup()
  vim.api.nvim_create_user_command("AVimSettings", function(cmd_opts)
    local arg = vim.trim(cmd_opts.args or ""):lower()
    M.open({ tab = arg ~= "" and arg or nil })
  end, {
    nargs = "?",
    complete = function()
      return { "appearance", "editor", "agents", "plugins", "updates", "customize" }
    end,
    desc = "Open the macOS-style 2-pane aVim Settings Center",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>S", "<cmd>AVimSettings<cr>", {
    group = "Settings",
    desc = "Settings",
    label = "Open unified Settings Center (:AVimSettings)",
    cmd = "AVimSettings",
  })
  actions.register({
    group = "Settings",
    key = ":Lazy",
    label = "Open plugin manager (:Lazy)",
    cmd = function()
      if package.loaded["lazy"] then
        vim.cmd("Lazy")
      else
        vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
      end
    end,
  })
end

return M
