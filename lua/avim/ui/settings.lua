-- Compact 2-pane floating Settings Center for aVim (:AVimSettings / <leader>S / Dashboard `s`).
-- Architecture:
--   Left Pane  (NormalFloat) : 4-category Navigation Rail (Appearance, Editor, Agents, System)
--                              — moving j/k live-switches the right pane.
--   Right Pane (NormalFloat) : Interactive Controls — switches (`──● On` / `○── Off`),
--                              inline segments (`‹ Value ›`), and system actions.
--   Controls                 : `<Space>` or `<CR>` activates/toggles; `h`/`l` cycles segments or switches panes;
--                              `1-4` jumps categories; `Tab` swaps panes; `q` / `<Esc>` closes cleanly.

local board = require("avim.ui.board")
local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")

local M = {}

local CATEGORIES = {
  { id = "appearance", num = "1", icon = "󰏘", icon_uni = "◈", label = "Appearance" },
  { id = "editor",     num = "2", icon = "󰌌", icon_uni = "⌨", label = "Editor" },
  { id = "agents",     num = "3", icon = "󰚩", icon_uni = "◆", label = "Agents" },
  { id = "system",     num = "4", icon = "󰒓", icon_uni = "⚙", label = "System" },
}

local TAB_ALIASES = {
  overview = "appearance",
  loong = "appearance",
  theme = "appearance",
  ui = "editor",
  agent = "agents",
  workflows = "agents",
  workflow = "agents",
  roles = "agents",
  presets = "agents",
  plugin = "system",
  plugins = "system",
  lazy = "system",
  updates = "system",
  update = "system",
  health = "system",
  customize = "system",
  user = "system",
}

local active_session = nil

local function cat_icon(cat)
  return icons.use_nerd() and cat.icon or cat.icon_uni
end

local function loong_cfg()
  local ok, loong = pcall(require, "loong")
  if ok and type(loong) == "table" and type(loong.opts) == "function" then
    return loong.opts()
  end
  return nil
end

local function loong_cmd(subcmd, pref_key, pref_val)
  if vim.fn.exists(":Loong") == 2 then
    pcall(vim.cmd, "Loong " .. subcmd)
    if type(pref_key) == "string" and pref_key ~= "" then
      local val = pref_val
      if val == nil then
        local lc = loong_cfg()
        if type(lc) == "table" then
          val = lc[pref_key]
        end
      end
      if val ~= nil then
        local ok_t, theme = pcall(require, "avim.ui.theme")
        if ok_t and type(theme) == "table" and type(theme.save_loong_pref) == "function" then
          pcall(theme.save_loong_pref, pref_key, val)
        end
      end
    end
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
  local ok, loong = pcall(require, "loong")
  if ok and type(loong) == "table" and type(loong.themes) == "function" then
    local list = loong.themes()
    if type(list) == "table" and #list > 0 then
      return list
    end
  end
  return { "封狼居胥", "只此青綠", "昭昭日月" }
end

local truncate_display = board.truncate_display

local function apply_editor_win_opt(name, value)
  vim.go[name] = value
  for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tp)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
        local b = vim.api.nvim_win_get_buf(w)
        local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
        if vim.bo[b].buftype == "" and ft ~= "avim-dashboard" and ft ~= "avim-review-files" and not board.is_sidebar_ft(ft) then
          pcall(vim.api.nvim_set_option_value, name, value, { scope = "local", win = w })
        end
      end
    end
  end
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
        run = function()
          close_and_run(function()
            require("avim.ui.theme").pick({
              on_done = function()
                M.open({ tab = "appearance" })
              end,
            })
          end)
        end,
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
          loong_cmd("theme " .. v, "theme", v)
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
          loong_cmd("variant " .. v, "variant", v)
          local cs_name = v == "default" and "loong" or ("loong-" .. v)
          local ok_t, theme_mod = pcall(require, "avim.ui.theme")
          if ok_t and type(theme_mod) == "table" and type(theme_mod.save_theme) == "function" then
            theme_mod.save_theme(cs_name)
          end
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
          loong_cmd("accent " .. v, "accent", v)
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
          loong_cmd("mode " .. v, "mode", v)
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
          loong_cmd("border " .. v, "border", v)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Frame Corner",
        value = tostring(lc.frame_corner or "round"),
        options = {
          { id = "round", label = "圓角" },
          { id = "square", label = "方角" },
          { id = "meander", label = "回紋" },
        },
        on_change = function(v)
          local wb_map = { square = "single", round = "rounded", meander = "double" }
          loong_cmd("frame_corner " .. v, "frame_corner", v)
          if wb_map[v] then
            loong_cmd("winborder " .. wb_map[v], "winborder", wb_map[v])
          end
          board.sync_float_borders()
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
          loong_cmd("pane_frame_mode " .. v, "pane_frame_mode", v)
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
          loong_cmd("flag " .. v, "flag", v)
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
          loong_cmd("transparent", "transparent")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Dim Inactive Panes",
        value = lc.dim_inactive ~= false,
        toggle = function()
          loong_cmd("dim_inactive", "dim_inactive")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Sidebar Card Frame",
        value = lc.card_frame ~= false,
        toggle = function()
          loong_cmd("card_frame", "card_frame")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Mode Seal (印章)",
        value = lc.seal ~= false,
        toggle = function()
          loong_cmd("seal", "seal")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Chinese Hour Clock (時辰)",
        value = lc.clock ~= false,
        toggle = function()
          loong_cmd("clock", "clock")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Italic Comments",
        value = lc.italic_comments ~= false,
        toggle = function()
          loong_cmd("italic_comments", "italic_comments")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "switch",
        label = "Bold Keywords",
        value = lc.bold_keywords == true,
        toggle = function()
          loong_cmd("bold_keywords", "bold_keywords")
          rerender()
        end,
      }
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = {
        kind = "action",
        label = "Reset Loong Defaults",
        value = "reset",
        run = function()
          local ok_t, theme = pcall(require, "avim.ui.theme")
          if ok_t and type(theme) == "table" and type(theme.clear_loong_prefs) == "function" then
            pcall(theme.clear_loong_prefs)
          end
          local ok_l, loong = pcall(require, "loong")
          if ok_l and type(loong) == "table" and type(loong.reset) == "function" then
            local ok_sp, lspec = pcall(require, "avim.plugins.loong")
            local defaults = (ok_sp and type(lspec) == "table" and type(lspec.opts) == "function")
                and lspec.opts(lspec, {})
              or nil
            loong.reset(defaults)
            if ok_t and type(theme) == "table" and type(theme.save_theme) == "function" then
              pcall(theme.save_theme, "loong")
            end
            vim.notify("aVim: Loong theme defaults restored", vim.log.levels.INFO)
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
        value = vim.g.avim_tabline_override == true or (vim.g.avim_tabline_override == nil and vim.o.showtabline == 2),
        toggle = function()
          local cur_on = vim.g.avim_tabline_override == true or (vim.g.avim_tabline_override == nil and vim.o.showtabline == 2)
          local next_on = not cur_on
          vim.g.avim_tabline_override = next_on
          vim.o.showtabline = next_on and 2 or 0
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

    return rows
  end

  if cat_id == "agents" then
    local agent = require("avim.agent")
    local custom_agents = require("avim.agent.custom")
    local roles = require("avim.agent.roles")
    local snap = roles.snapshot()
    local runnable = agent.runnable_profiles()
    local cli_names = #runnable > 0 and table.concat(runnable, ", ") or "none detected"

    local rows = {
      { section = "Installed CLIs" },
      { info = true, label = "Detected", value = ("%d ready  ·  %s"):format(#runnable, cli_names) },
      {
        kind = "action",
        label = "Rescan Installed CLIs (PATH)",
        value = "rescan",
        run = function()
          local found = agent.rescan()
          vim.notify(("aVim: detected %d CLI Agent(s) on PATH"):format(#found), vim.log.levels.INFO)
          rerender()
        end,
      },
      {
        kind = "action",
        label = "Add Custom CLI Agent",
        value = "+ import",
        run = function()
          close_and_run(function()
            custom_agents.prompt_add(function()
              vim.schedule(function()
                M.open({ tab = "agents" })
              end)
            end)
          end)
        end,
      },
    }

    if #runnable > 0 then
      local cli_opts = {}
      local role_opts = { { id = "", label = "Auto" } }
      for _, name in ipairs(runnable) do
        cli_opts[#cli_opts + 1] = { id = name, label = name }
        role_opts[#role_opts + 1] = { id = name, label = name }
      end
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = { section = "Team Roles" }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Main (Plan & lead)",
        value = tostring(snap.main or runnable[1]),
        options = cli_opts,
        on_change = function(v)
          roles.set_main(v)
          rerender()
        end,
      }
      for _, rdef in ipairs({
        { key = "worker", label = "Worker (Execute & code)" },
        { key = "helper", label = "Helper (Search & assist)" },
        { key = "auditor", label = "Auditor (Review & guard)" },
        { key = "wiki", label = "Wiki (Vault & sync)" },
      }) do
        local cur_val = type(snap.roles[rdef.key]) == "string" and snap.roles[rdef.key] or ""
        rows[#rows + 1] = {
          kind = "segment",
          label = rdef.label,
          value = cur_val,
          options = role_opts,
          on_change = function(v)
            roles.set_role(rdef.key, v ~= "" and v or nil)
            rerender()
          end,
        }
      end

      local w_snap = type(snap.watch) == "table" and snap.watch or {}
      local watch_cli_opts = { { id = "", label = "Auto" } }
      for _, name in ipairs(runnable) do
        watch_cli_opts[#watch_cli_opts + 1] = { id = name, label = name }
      end
      rows[#rows + 1] = { blank = true }
      rows[#rows + 1] = { section = "Dialog Watch (1-to-1)" }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Watcher CLI",
        value = type(w_snap.watcher) == "string" and w_snap.watcher or "",
        options = watch_cli_opts,
        on_change = function(v)
          roles.set_watch("watcher", v ~= "" and v or nil)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        kind = "segment",
        label = "Default Policy",
        value = tostring(w_snap.policy or "auto"),
        options = {
          { id = "auto", label = "Auto" },
          { id = "allow_all", label = "Allow All" },
        },
        on_change = function(v)
          roles.set_watch("policy", v)
          rerender()
        end,
      }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "Workflow Defaults" }

    local wf_opts = {}
    local ok_ap_wf, ap_wf = pcall(require, "agent-powers")
    if ok_ap_wf and type(ap_wf) == "table" and type(ap_wf.workflows) == "function" then
      local builtin_rank = { sdd = 1, audit = 2, wiki = 3 }
      local wfs = ap_wf.workflows()
      table.sort(wfs, function(a, b)
        local ab, bb = a.builtin ~= false, b.builtin ~= false
        if ab ~= bb then return ab end
        local ra, rb = builtin_rank[a.name] or 99, builtin_rank[b.name] or 99
        if ra ~= rb then return ra < rb end
        return a.name < b.name
      end)
      for _, wf in ipairs(wfs) do
        wf_opts[#wf_opts + 1] = { id = wf.name, label = wf.label or wf.name }
      end
    end
    if #wf_opts == 0 then
      wf_opts = {
        { id = "sdd", label = "SDD" },
        { id = "audit", label = "Audit" },
        { id = "wiki", label = "Wiki" },
      }
    end
    rows[#rows + 1] = {
      kind = "segment",
      label = "Default Workflow",
      value = tostring(snap.default_workflow or "sdd"),
      options = wf_opts,
      on_change = function(v)
        roles.set_default_workflow(v)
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
        roles.set_mode(v)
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
          roles.set_audit_storage(v)
          rerender()
        end,
      }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "Configuration & Skills" }
    rows[#rows + 1] = {
      kind = "action",
      label = "Edit CLI Agent Configs",
      value = ":AVimAgentConfig",
      run = function() close_and_run("AVimAgentConfig") end,
    }
    if vim.fn.exists(":AgentPowersLinkSkills") == 2 then
      rows[#rows + 1] = {
        kind = "action",
        label = "Link Global Skills (All CLIs)",
        value = ":AgentPowersLinkSkills",
        run = function() close_and_run("AgentPowersLinkSkills") end,
      }
    end
    return rows
  end

  -- System tab (Plugins, Updates, Health & Personal Customization)
  local lazy_ready = package.loaded["lazy"] ~= nil
  local git_ok = platform.resolve_executable("git") ~= nil
  local lg_ok = platform.resolve_executable("lazygit") ~= nil
  local appname = vim.env.NVIM_APPNAME or "nvim"
  local udir = platform.user_dir()

  return {
    { section = "Environment" },
    { info = true, label = "aVim / Neovim", value = ("aVim %s  ·  Neovim %s"):format(avim_version(), nvim_version_str()) },
    { info = true, label = "App / Tools", value = ("%s  ·  git %s  ·  lazygit %s"):format(appname, git_ok and "✓" or "✕", lg_ok and "✓" or "✕") },
    { blank = true },
    { section = "Plugins & Maintenance" },
    {
      kind = "action",
      label = "Plugin Manager",
      value = lazy_ready and "<leader>L / :Lazy" or "offline fallback",
      run = function()
        close_and_run(function()
          if package.loaded["lazy"] then
            vim.cmd("Lazy")
          else
            vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
          end
        end)
      end,
    },
    {
      kind = "action",
      label = "Update aVim & Sync Plugins",
      value = ":AVimUpdate",
      run = function() close_and_run("AVimUpdate") end,
    },
    {
      kind = "action",
      label = "Run Health Check",
      value = ":checkhealth avim",
      run = function() close_and_run("checkhealth avim") end,
    },
    { blank = true },
    { section = "Personal Layer (lua/user/)" },
    {
      kind = "action",
      label = "Customize aVim with AI Agent",
      value = ":AVimCustomize",
      run = function() close_and_run("AVimCustomize") end,
    },
    {
      kind = "action",
      label = "Edit Declarative Config",
      value = "lua/user/config.lua",
      run = function()
        close_and_run(function()
          vim.fn.mkdir(udir, "p")
          require("avim.core.fs").open_file(udir .. "/config.lua")
        end)
      end,
    },
    {
      kind = "action",
      label = "Edit Imperative Entry",
      value = "lua/user/init.lua",
      run = function() close_and_run("AVimCustomizeEdit") end,
    },
    {
      kind = "action",
      label = "Verify lua/user/ Startup",
      value = ":AVimCustomizeVerify",
      run = function() close_and_run("AVimCustomizeVerify") end,
    },
    {
      kind = "action",
      label = "Rollback Previous Backup",
      value = ":AVimCustomizeRollback",
      run = function() close_and_run("AVimCustomizeRollback") end,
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
  local cur_win = vim.api.nvim_get_current_win()
  local was_inside = (cur_win == s.wins.right or cur_win == s.wins.left or cur_win == s.wins.footer)
  for _, w in ipairs({ s.wins.right, s.wins.left, s.wins.footer }) do
    if w and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  if was_inside and s.prev_win and vim.api.nvim_win_is_valid(s.prev_win) then
    pcall(vim.api.nvim_set_current_win, s.prev_win)
  end
end

---Open the macOS / iPhone-style 2-pane floating Settings Center.
---@param opts? { tab?: string }
---@return integer|nil right_win, integer|nil right_buf
function M.open(opts)
  opts = opts or {}
  M.close()

  local prev_win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(prev_win) and vim.api.nvim_win_get_config(prev_win).relative ~= "" then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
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

  local function compute_layout()
    local cols = vim.o.columns
    local rows = vim.o.lines
    local gap = 1
    local max_span = math.max(36, cols - 4)
    local left_w = math.min(22, math.max(14, math.floor(max_span * 0.28)))
    local target_span = math.min(98, math.max(48, cols - 10))
    local clamped_span = math.min(max_span, target_span)
    local right_w = math.max(20, clamped_span - left_w - gap - 4) -- subtract borders (2 each)
    local full_span = (left_w + 2) + gap + (right_w + 2)
    local max_panel_h = math.max(10, rows - 6)
    local panel_h = math.min(34, max_panel_h)
    local origin_col = math.max(0, math.floor((cols - full_span) / 2))
    local origin_row = math.max(0, math.floor((rows - (panel_h + 3)) / 2))
    return {
      gap = gap,
      left_w = left_w,
      right_w = right_w,
      full_span = full_span,
      panel_h = panel_h,
      origin_col = origin_col,
      origin_row = origin_row,
    }
  end

  local geo = compute_layout()
  local left_buf = board.create_scratch("avim-settings-nav")
  local right_buf = board.create_scratch("avim-settings")
  local footer_buf = board.create_scratch("avim-settings-footer")
  local ns_left = vim.api.nvim_create_namespace("avim_settings_left")
  local ns_right = vim.api.nvim_create_namespace("avim_settings_right")
  local ns_foot = vim.api.nvim_create_namespace("avim_settings_foot")

  local card_border = board.float_border()

  local left_win = vim.api.nvim_open_win(left_buf, false, {
    relative = "editor",
    row = geo.origin_row,
    col = geo.origin_col,
    width = geo.left_w,
    height = geo.panel_h,
    style = "minimal",
    border = card_border,
    title = " Settings ",
    title_pos = "center",
    zindex = 75,
  })
  vim.wo[left_win].cursorline = false
  vim.wo[left_win].wrap = false

  local right_win = vim.api.nvim_open_win(right_buf, true, {
    relative = "editor",
    row = geo.origin_row,
    col = geo.origin_col + geo.left_w + 2 + geo.gap,
    width = geo.right_w,
    height = geo.panel_h,
    style = "minimal",
    border = card_border,
    title = " " .. CATEGORIES[cat_idx].label .. " ",
    title_pos = "left",
    zindex = 76,
  })
  vim.wo[right_win].cursorline = true
  vim.wo[right_win].wrap = false
  vim.wo[right_win].scrolloff = 3

  local footer_win = vim.api.nvim_open_win(footer_buf, false, {
    relative = "editor",
    row = geo.origin_row + geo.panel_h + 2,
    col = geo.origin_col,
    width = geo.full_span,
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
    local cur_border = board.float_border()
    if vim.api.nvim_win_is_valid(left_win) then
      local l_title = session.focus == "left" and "AVimFloatTitle" or "AVimFloatFooter"
      pcall(vim.api.nvim_win_set_config, left_win, { border = cur_border })
      vim.wo[left_win].winhighlight = ("Normal:NormalFloat,NormalFloat:NormalFloat,FloatBorder:%s,FloatTitle:%s"):format(l_border, l_title)
    end
    if vim.api.nvim_win_is_valid(right_win) then
      local r_title = session.focus == "right" and "AVimFloatTitle" or "AVimFloatFooter"
      pcall(vim.api.nvim_win_set_config, right_win, { border = cur_border })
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

    local rw = math.max(20, vim.api.nvim_win_get_width(right_win))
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
    })

    local function push_blank_once()
      if lines[#lines] ~= "" then
        lines[#lines + 1] = ""
      end
    end

    for _, entry in ipairs(entries) do
      if entry.blank then
        push_blank_once()
      elseif entry.section then
        local title_txt = entry.section
        local rule_len = math.max(4, inner_w - vim.fn.strdisplaywidth(title_txt) - 2)
        push({
          { margin },
          { title_txt, "AVimSection" },
          { "  " },
          { string.rep("─", rule_len), "AVimSubtle" },
        })
        lines[#lines + 1] = ""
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
        local seg_w = 2 + vim.fn.strdisplaywidth(active_label) + 2 -- "‹ " + label + " ›"
        local lbl_budget = math.max(14, inner_w - seg_w - 2)
        local lbl_txt = truncate_display(entry.label, lbl_budget)
        local gap = math.max(2, inner_w - vim.fn.strdisplaywidth(lbl_txt) - seg_w)
        local r = push({
          { margin },
          { lbl_txt, "AVimLabel" },
          { string.rep(" ", gap) },
          { "‹ ", "AVimMuted" },
          { active_label, "AVimSettingsTabActive" },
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

    push_blank_once()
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
          { "1-4", "AVimKey" }, { " jump   ", "AVimMuted" },
          { "q / ⎋", "AVimKey" }, { " close", "AVimMuted" },
        }
      or {
          { "  " },
          { "j/k", "AVimKey" }, { " move   ", "AVimMuted" },
          { "␣ / ↵", "AVimKey" }, { " toggle / run   ", "AVimMuted" },
          { "h/l", "AVimKey" }, { " prev/next or pane   ", "AVimMuted" },
          { "⇥", "AVimKey" }, { " switch pane   ", "AVimMuted" },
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

  -- Shared bindings for both panes (`nowait = true` so `<Space>` activates immediately without which-key delay)
  local function bind_common(buf)
    board.bind_modal_keys(buf, M.close, { trap_nav = false })
    local bopts = { buffer = buf, silent = true, nowait = true }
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

  -- Left Rail bindings: j/k live-switches categories, Space/Enter/l/<C-l> enters the right pane;
  -- trap <C-h/j/k/l> so global window-navigation mappings never escape the modal to the background.
  local lopts = { buffer = left_buf, silent = true, nowait = true }
  vim.keymap.set("n", "j", function() select_category(session.cat_idx + 1, false) end, lopts)
  vim.keymap.set("n", "<Down>", function() select_category(session.cat_idx + 1, false) end, lopts)
  vim.keymap.set("n", "<C-j>", function() select_category(session.cat_idx + 1, false) end, lopts)
  vim.keymap.set("n", "k", function() select_category(session.cat_idx - 1, false) end, lopts)
  vim.keymap.set("n", "<Up>", function() select_category(session.cat_idx - 1, false) end, lopts)
  vim.keymap.set("n", "<C-k>", function() select_category(session.cat_idx - 1, false) end, lopts)
  vim.keymap.set("n", "<Space>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<CR>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "l", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<Right>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<C-l>", function() focus_pane("right") end, lopts)
  vim.keymap.set("n", "<C-h>", function() end, lopts)
  local function handle_mouse(is_double)
    local mp = vim.fn.getmousepos()
    if not mp or not mp.winid then
      return
    end
    if mp.winid == left_win then
      if vim.api.nvim_get_current_win() ~= left_win then
        focus_pane("left")
      end
      if session.left_row_to_cat[mp.line] then
        select_category(session.left_row_to_cat[mp.line], is_double)
      end
    elseif mp.winid == right_win then
      if vim.api.nvim_get_current_win() ~= right_win then
        focus_pane("right")
      end
      if session.right_row_entries[mp.line] then
        for i, nr in ipairs(session.right_nav_rows) do
          if nr == mp.line then
            session.sel_nav_idx = i
            break
          end
        end
        pcall(vim.api.nvim_win_set_cursor, right_win, { mp.line, 3 })
        local entry = session.right_row_entries[mp.line]
        local is_toggle = entry and (entry.kind == "switch" or entry.kind == "segment")
        if (not is_double and is_toggle) or (is_double and entry and not is_toggle) then
          activate_right(1)
        end
      end
    else
      local target_w = mp.winid
      M.close()
      if target_w ~= 0 and vim.api.nvim_win_is_valid(target_w) then
        pcall(vim.api.nvim_set_current_win, target_w)
      end
    end
  end

  vim.keymap.set("n", "<LeftMouse>", function() handle_mouse(false) end, lopts)
  vim.keymap.set("n", "<2-LeftMouse>", function() handle_mouse(true) end, lopts)

  -- Right Pane bindings: Space/Enter toggles or triggers, h/l cycles segments (or h/<C-h> returns to left rail);
  -- trap <C-h/j/k/l> so global window-navigation mappings stay cleanly inside the modal.
  local ropts = { buffer = right_buf, silent = true, nowait = true }
  vim.keymap.set("n", "j", function() move_right(1) end, ropts)
  vim.keymap.set("n", "<Down>", function() move_right(1) end, ropts)
  vim.keymap.set("n", "<C-j>", function() move_right(1) end, ropts)
  vim.keymap.set("n", "k", function() move_right(-1) end, ropts)
  vim.keymap.set("n", "<Up>", function() move_right(-1) end, ropts)
  vim.keymap.set("n", "<C-k>", function() move_right(-1) end, ropts)
  vim.keymap.set("n", "<C-h>", function() focus_pane("left") end, ropts)
  vim.keymap.set("n", "<C-l>", function() end, ropts)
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
  vim.keymap.set("n", "<LeftMouse>", function() handle_mouse(false) end, ropts)
  vim.keymap.set("n", "<2-LeftMouse>", function() handle_mouse(true) end, ropts)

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
      else
        vim.schedule(M.close)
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
  vim.api.nvim_create_autocmd("VimResized", {
    group = session.augroup,
    callback = function()
      if session.closing then
        return
      end
      local g = compute_layout()
      if vim.api.nvim_win_is_valid(left_win) then
        pcall(vim.api.nvim_win_set_config, left_win, {
          relative = "editor",
          row = g.origin_row,
          col = g.origin_col,
          width = g.left_w,
          height = g.panel_h,
        })
      end
      if vim.api.nvim_win_is_valid(right_win) then
        pcall(vim.api.nvim_win_set_config, right_win, {
          relative = "editor",
          row = g.origin_row,
          col = g.origin_col + g.left_w + 2 + g.gap,
          width = g.right_w,
          height = g.panel_h,
        })
      end
      if vim.api.nvim_win_is_valid(footer_win) then
        pcall(vim.api.nvim_win_set_config, footer_win, {
          relative = "editor",
          row = g.origin_row + g.panel_h + 2,
          col = g.origin_col,
          width = g.full_span,
          height = 1,
        })
      end
      render_all()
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
      return { "appearance", "editor", "agents", "system" }
    end,
    desc = "Open the compact 2-pane aVim Settings Center",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>S", "<cmd>AVimSettings<cr>", {
    group = "Settings",
    desc = "Settings",
    label = "Open unified Settings Center (:AVimSettings)",
    cmd = "AVimSettings",
  })
  actions.map("n", "<leader>L", function()
    if package.loaded["lazy"] then
      vim.cmd("Lazy")
    else
      vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
    end
  end, {
    group = "Settings",
    desc = "Lazy plugins",
    label = "Open plugin manager (:Lazy)",
  })
end

return M
