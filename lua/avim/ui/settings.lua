-- LazyVim `:Lazy`-inspired floating Settings Center for aVim (:AVimSettings / <leader>SS / Dashboard `s`).
-- Clean upright typography, generous horizontal/vertical whitespace, 2-column summary grid,
-- right-aligned live values, instant in-place Loong/UI toggles, and unmistakable `q / <Esc>` exit.

local M = {}

local TABS = {
  { id = "overview", key = "O", num = "1", label = "Overview" },
  { id = "loong",    key = "L", num = "2", label = "Loong & UI" },
  { id = "agents",   key = "A", num = "3", label = "Agents" },
  { id = "system",   key = "S", num = "4", label = "System" },
}

local active_win = nil
local active_buf = nil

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

local function cycle_value(list, cur)
  for i, v in ipairs(list) do
    if v == cur then
      return list[(i % #list) + 1]
    end
  end
  return list[1]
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
  local out = ""
  local w = 0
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

local function build_tab_rows(tab_id, close_and_run, rerender)
  local agent = require("avim.agent")
  local roles = require("avim.agent.roles")
  local lc = loong_cfg()
  local snap = roles.snapshot()
  local runnable = agent.runnable_profiles()

  if tab_id == "overview" then
    local theme_val = vim.g.colors_name or "default"
    if lc and theme_val:match("^loong") then
      theme_val = ("%s · %s"):format(tostring(lc.theme or "loong"), tostring(lc.variant or "default"))
    end
    local border_val = lc and ("%s / %s"):format(tostring(lc.border or "meander"), tostring(lc.frame_corner or "square")) or "double"
    local mode_val = current_input_mode() == "mouse" and "Mouse" or "Vim"
    local cli_val = ("%d ready (%s)"):format(#runnable, tostring(snap.main or "auto"))
    local wf_val = ("%s · %s"):format(tostring(snap.default_workflow or "sdd"):upper(), tostring(snap.mode or "preset"))

    return {
      { section = "ENVIRONMENT" },
      {
        pair = {
          { label = "Version",  value = ("aVim %s · Nvim %s"):format(avim_version(), nvim_version_str()) },
          { label = "Theme",    value = theme_val },
        },
      },
      {
        pair = {
          { label = "Borders",  value = border_val },
          { label = "Input",    value = mode_val .. " Mode" },
        },
      },
      {
        pair = {
          { label = "Agents",   value = cli_val },
          { label = "Workflow", value = wf_val },
        },
      },
      { blank = true },
      { section = "QUICK ACTIONS" },
      {
        hotkey = "t",
        label = "Colorscheme",
        value = vim.g.colors_name or "default",
        run = function() close_and_run("AVimTheme") end,
      },
      {
        hotkey = "m",
        label = "Input Mode",
        value = mode_val .. " Mode",
        value_hl = "AVimSettingsValueAccent",
        run = function()
          local next_m = current_input_mode() == "mouse" and "vim" or "mouse"
          require("avim.core.mode").apply(next_m, { persist = true })
          rerender()
        end,
      },
      {
        hotkey = "w",
        label = "Workflow Mode",
        value = snap.mode == "simple" and "Simple (Solo)" or "Preset (Team)",
        value_hl = "AVimSettingsValueAccent",
        run = function()
          roles.toggle_mode()
          rerender()
        end,
      },
      {
        hotkey = "c",
        label = "CLI Agent Configs",
        value = ":AVimAgentConfig",
        run = function() close_and_run("AVimAgentConfig") end,
      },
      {
        hotkey = "p",
        label = "Role & Mode Presets",
        value = wf_val,
        run = function()
          close_and_run(function() require("avim.workflow").presets() end)
        end,
      },
      {
        hotkey = "P",
        label = "Plugin Manager",
        value = ":Lazy",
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
        hotkey = "h",
        label = "Health Check",
        value = ":checkhealth avim",
        run = function() close_and_run("checkhealth avim") end,
      },
    }
  end

  if tab_id == "loong" then
    local rows = {
      { section = "THEME & LOONG" },
      {
        hotkey = "t",
        label = "Colorscheme Picker",
        value = vim.g.colors_name or "default",
        run = function() close_and_run("AVimTheme") end,
      },
    }

    if lc then
      local variants = { "default", "blade", "paper" }
      local variant_names = { default = "玄墨 default", blade = "霜刃 blade", paper = "宣紙 paper" }
      local borders = { "meander", "lattice", "ice", "gap", "none" }
      local border_names = { meander = "║═ 回紋", lattice = "┃━ 格柵", ice = "│─ 冰裂", gap = "留白", none = "無" }
      local corners = { "square", "round", "meander" }
      local corner_names = { square = "┌┐ 方角", round = "╭╮ 圓角", meander = "╔╗ 回紋角" }
      local anims = { "flash", "always", "off" }
      local anim_names = { flash = "閃現 flash", always = "常駐 always", off = "關閉 off" }
      local modes_list = { "theme", "colorscheme", "components" }
      local accents = { "shichen", "cinnabar" }

      rows[#rows + 1] = {
        hotkey = "T",
        label = "Sub-theme (子主題)",
        value = tostring(lc.theme or "只此青綠"),
        value_hl = "AVimSettingsValueAccent",
        run = function()
          local nxt = cycle_value(loong_themes_list(), lc.theme)
          loong_cmd("theme " .. nxt)
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "v",
        label = "Variant (明暗)",
        value = variant_names[lc.variant] or tostring(lc.variant),
        run = function()
          loong_cmd("variant " .. cycle_value(variants, lc.variant))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "w",
        label = "Pane Border (邊線)",
        value = border_names[lc.border] or tostring(lc.border),
        run = function()
          loong_cmd("border " .. cycle_value(borders, lc.border))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "b",
        label = "Frame Corner (邊框)",
        value = corner_names[lc.frame_corner] or tostring(lc.frame_corner),
        run = function()
          loong_cmd("frame_corner " .. cycle_value(corners, lc.frame_corner))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "f",
        label = "Focus Frame (動畫)",
        value = anim_names[lc.pane_frame_mode] or tostring(lc.pane_frame_mode),
        run = function()
          loong_cmd("pane_frame_mode " .. cycle_value(anims, lc.pane_frame_mode))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "a",
        label = "Accent (配色)",
        value = lc.accent == "cinnabar" and "朱砂 cinnabar" or "時辰 shichen",
        run = function()
          loong_cmd("accent " .. cycle_value(accents, lc.accent))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "o",
        label = "Loong Mode (模式)",
        value = tostring(lc.mode or "theme"),
        run = function()
          loong_cmd("mode " .. cycle_value(modes_list, lc.mode))
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "c",
        label = "Transparent Background",
        value = lc.transparent and "ON" or "OFF",
        value_hl = lc.transparent and "AVimSettingsValueAccent" or "AVimMuted",
        run = function()
          loong_cmd("transparent")
          rerender()
        end,
      }
      rows[#rows + 1] = {
        hotkey = "R",
        label = "Reset Loong Defaults",
        value = "reset",
        run = function()
          local ok_c, lcfg = pcall(require, "loong.config")
          if ok_c and type(lcfg.reset) == "function" then
            lcfg.reset()
            pcall(vim.cmd.colorscheme, "loong")
            vim.notify("loong: 已恢復預設", vim.log.levels.INFO)
          end
          rerender()
        end,
      }
    end

    rows[#rows + 1] = { blank = true }
    rows[#rows + 1] = { section = "EDITOR UI" }
    rows[#rows + 1] = {
      hotkey = "m",
      label = "Input Mode",
      value = current_input_mode() == "mouse" and "Mouse Mode" or "Vim Mode",
      value_hl = "AVimSettingsValueAccent",
      run = function()
        local next_m = current_input_mode() == "mouse" and "vim" or "mouse"
        require("avim.core.mode").apply(next_m, { persist = true })
        rerender()
      end,
    }
    local diag_on = vim.diagnostic.is_enabled()
    rows[#rows + 1] = {
      hotkey = "d",
      label = "Diagnostics Display",
      value = diag_on and "ON" or "OFF",
      value_hl = diag_on and "AVimSettingsValueAccent" or "AVimMuted",
      run = function()
        vim.diagnostic.enable(not diag_on)
        rerender()
      end,
    }
    return rows
  end

  if tab_id == "agents" then
    local cli_names = #runnable > 0 and table.concat(runnable, ", ") or "none found"
    return {
      { section = "RUNTIME" },
      {
        pair = {
          { label = "Main Agent", value = tostring(snap.main or "auto") },
          { label = "Workflow",   value = ("%s · %s"):format(tostring(snap.default_workflow or "sdd"):upper(), tostring(snap.mode or "preset")) },
        },
      },
      { info = true, label = "Installed CLIs", value = ("%d ready  ·  %s"):format(#runnable, cli_names) },
      { blank = true },
      { section = "CONFIGURE" },
      {
        hotkey = "m",
        label = "Toggle Workflow Mode (Preset / Simple)",
        value = snap.mode == "simple" and "Simple (Solo)" or "Preset (Team)",
        value_hl = "AVimSettingsValueAccent",
        run = function()
          roles.toggle_mode()
          rerender()
        end,
      },
      {
        hotkey = "c",
        label = "Edit CLI Agent Config Files",
        value = ":AVimAgentConfig",
        run = function() close_and_run("AVimAgentConfig") end,
      },
      {
        hotkey = "p",
        label = "Workflow Role & Mode Presets",
        value = "SDD / Audit / Wiki",
        run = function()
          close_and_run(function() require("avim.workflow").presets() end)
        end,
      },
      {
        hotkey = "a",
        label = "Open Agent Workspace",
        value = "<leader>A",
        run = function()
          close_and_run(function() require("avim.ui.modes").open_agent() end)
        end,
      },
      {
        hotkey = "w",
        label = "Open Workflow Workspace",
        value = "<leader>W",
        run = function()
          close_and_run(function() require("avim.ui.modes").open_workflow() end)
        end,
      },
    }
  end

  -- System tab
  local rows = {
    { section = "PLUGINS & HEALTH" },
    {
      hotkey = "P",
      label = "Plugin Manager",
      value = ":Lazy",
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
      hotkey = "h",
      label = "aVim Health Check",
      value = ":checkhealth avim",
      run = function() close_and_run("checkhealth avim") end,
    },
  }
  if package.loaded["agent-powers"] then
    rows[#rows + 1] = {
      hotkey = "H",
      label = "agent-powers Health Check",
      value = ":checkhealth agent-powers",
      run = function() close_and_run("checkhealth agent-powers") end,
    }
  end
  rows[#rows + 1] = { blank = true }
  rows[#rows + 1] = { section = "CUSTOMIZATION & UPDATES" }
  rows[#rows + 1] = {
    hotkey = "u",
    label = "Customize aVim with AI",
    value = ":AVimCustomize",
    run = function() close_and_run("AVimCustomize") end,
  }
  rows[#rows + 1] = {
    hotkey = "e",
    label = "Edit lua/user/init.lua",
    value = ":AVimCustomizeEdit",
    run = function() close_and_run("AVimCustomizeEdit") end,
  }
  rows[#rows + 1] = {
    hotkey = "v",
    label = "Verify lua/user/ Config",
    value = ":AVimCustomizeVerify",
    run = function() close_and_run("AVimCustomizeVerify") end,
  }
  rows[#rows + 1] = {
    hotkey = "r",
    label = "Rollback lua/user/ Backup",
    value = ":AVimCustomizeRollback",
    run = function() close_and_run("AVimCustomizeRollback") end,
  }
  rows[#rows + 1] = {
    hotkey = "U",
    label = "Update aVim & Plugins",
    value = ":AVimUpdate",
    run = function() close_and_run("AVimUpdate") end,
  }
  return rows
end

---Close the Settings Center floating window if open.
function M.close()
  if active_win and vim.api.nvim_win_is_valid(active_win) then
    pcall(vim.api.nvim_win_close, active_win, true)
  end
  active_win = nil
  active_buf = nil
end

---Open the LazyVim-inspired floating Settings Center.
---@param opts? { tab?: "overview"|"loong"|"agents"|"system" }
---@return integer|nil win, integer|nil buf
function M.open(opts)
  opts = opts or {}
  M.close()

  local board = require("avim.ui.board")
  local prev_win = vim.api.nvim_get_current_win()
  local buf = board.create_scratch("avim-settings")
  local ns = vim.api.nvim_create_namespace("avim_settings")

  local tab_idx = 1
  if type(opts.tab) == "string" then
    for i, t in ipairs(TABS) do
      if t.id == opts.tab then
        tab_idx = i
        break
      end
    end
  end

  local width = math.min(88, math.max(68, vim.o.columns - 12))
  local height = math.min(28, math.max(20, vim.o.lines - 8))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(1, math.floor((vim.o.columns - width) / 2))

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "single",
    title = " aVim Settings ",
    title_pos = "center",
    footer = " Tab switch · j/k move · ↵ apply · q / Esc close ",
    footer_pos = "center",
    zindex = 75,
  })
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:AVimBorder,FloatTitle:AVimTitle,FloatFooter:AVimMuted"

  active_win = win
  active_buf = buf

  local state = {
    row_actions = {},
    nav_rows = {},
    tab_ranges = {},
    bound_hotkeys = {},
    sel_nav_idx = 1,
  }

  local function close_modal()
    M.close()
    if prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
  end

  local function close_and_run(cmd)
    close_modal()
    vim.schedule(function()
      if type(cmd) == "function" then
        cmd()
      elseif type(cmd) == "string" and cmd ~= "" then
        vim.cmd(cmd)
      end
    end)
  end

  local function clear_row_hotkeys()
    for _, hk in ipairs(state.bound_hotkeys) do
      pcall(vim.keymap.del, "n", hk, { buffer = buf })
    end
    state.bound_hotkeys = {}
  end

  local render
  render = function()
    if not (vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_win_is_valid(win)) then
      return
    end
    clear_row_hotkeys()

    local win_w = math.max(58, vim.api.nvim_win_get_width(win))
    local margin = "    " -- generous 4-cell horizontal breathing room
    local margin_w = 4
    local inner_w = win_w - margin_w * 2
    local lines = {}
    local spans_by_row = {}
    local row_actions = {}
    local nav_rows = {}
    local tab_ranges = {}

    local function push(segs)
      local l, sp = board.build_row(segs)
      lines[#lines + 1] = l
      if sp and #sp > 0 then
        spans_by_row[#lines] = sp
      end
      return #lines
    end

    -- Top breathing margin
    lines[#lines + 1] = ""

    -- Clean pill tab bar (key prefix + label, no noisy parentheses) + right-aligned [q] Close
    local tab_segs = { { margin } }
    local used_w = margin_w
    for i, t in ipairs(TABS) do
      local active = (i == tab_idx)
      local pill_txt = " " .. t.num .. " " .. t.label .. " "
      local pill_w = vim.fn.strdisplaywidth(pill_txt)
      local start_col = used_w + 1
      if active then
        tab_segs[#tab_segs + 1] = { pill_txt, "AVimSettingsTabActive" }
      else
        tab_segs[#tab_segs + 1] = { " " .. t.num .. " ", "AVimSettingsTabKey" }
        tab_segs[#tab_segs + 1] = { t.label .. " ", "AVimSettingsTab" }
      end
      tab_ranges[i] = { start_col = start_col, end_col = start_col + pill_w - 1 }
      used_w = used_w + pill_w
      if i < #TABS then
        tab_segs[#tab_segs + 1] = { "  " }
        used_w = used_w + 2
      end
    end

    local close_badge = "[q] Close"
    local close_w = vim.fn.strdisplaywidth(close_badge)
    local right_gap = math.max(1, win_w - margin_w - used_w - close_w)
    tab_segs[#tab_segs + 1] = { string.rep(" ", right_gap) }
    tab_segs[#tab_segs + 1] = { close_badge, "AVimMuted" }
    local tab_row = push(tab_segs)
    state.tab_row = tab_row
    state.close_range = { start_col = used_w + right_gap + 1, end_col = used_w + right_gap + close_w }

    -- Hairline + generous vertical gap before content
    push({ { margin }, { string.rep("─", inner_w), "AVimCardBorder" } })
    lines[#lines + 1] = ""

    local cur_tab = TABS[tab_idx]
    local entries = build_tab_rows(cur_tab.id, close_and_run, render)

    local reserved = {
      q = true, j = true, k = true, h = true, l = true,
      O = true, L = true, A = true, S = true,
      ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true,
    }

    local half_w = math.floor((inner_w - 4) / 2)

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
        lines[#lines + 1] = ""
      elseif entry.pair then
        -- 2-column scannable key-value summary row
        local p1, p2 = entry.pair[1], entry.pair[2]
        local k_w = 10
        local v_w = math.max(8, half_w - k_w - 1)
        local segs = { { margin } }
        if p1 then
          segs[#segs + 1] = { truncate_display(p1.label, k_w), "AVimMuted", k_w }
          segs[#segs + 1] = { " " }
          segs[#segs + 1] = { truncate_display(p1.value, v_w), "AVimLabel", v_w }
        end
        if p2 then
          segs[#segs + 1] = { "    " }
          segs[#segs + 1] = { truncate_display(p2.label, k_w), "AVimMuted", k_w }
          segs[#segs + 1] = { " " }
          segs[#segs + 1] = { truncate_display(p2.value, v_w), "AVimLabel" }
        end
        push(segs)
      elseif entry.info then
        local k_w = 16
        local v_w = math.max(12, inner_w - k_w - 2)
        push({
          { margin },
          { truncate_display(entry.label, k_w), "AVimMuted", k_w },
          { "  " },
          { truncate_display(entry.value or "", v_w), "AVimLabel" },
        })
      else
        -- Clean 3-column action row: quiet teal hotkey | crisp white label | right-aligned value
        local key_txt = entry.hotkey or "·"
        local val_raw = tostring(entry.value or "")
        local val_max = math.min(28, math.floor(inner_w * 0.40))
        local val_txt = truncate_display(val_raw, val_max)
        local val_w = vim.fn.strdisplaywidth(val_txt)
        local lbl_budget = math.max(14, inner_w - 4 - val_w - 2)
        local lbl_txt = truncate_display(entry.label, lbl_budget)
        local gap = math.max(2, inner_w - 4 - vim.fn.strdisplaywidth(lbl_txt) - val_w)

        local r = push({
          { margin },
          { key_txt, "AVimKey", 2 },
          { "  " },
          { lbl_txt, "AVimLabel" },
          { string.rep(" ", gap) },
          { val_txt, entry.value_hl or "AVimSettingsValue" },
        })
        row_actions[r] = entry
        nav_rows[#nav_rows + 1] = r

        if entry.hotkey and not reserved[entry.hotkey] and type(entry.run) == "function" then
          local fn = entry.run
          vim.keymap.set("n", entry.hotkey, fn, { buffer = buf, silent = true, nowait = true })
          state.bound_hotkeys[#state.bound_hotkeys + 1] = entry.hotkey
        end
      end
    end

    lines[#lines + 1] = ""
    state.row_actions = row_actions
    state.nav_rows = nav_rows
    state.tab_ranges = tab_ranges
    board.render(buf, ns, lines, spans_by_row)

    if #nav_rows > 0 then
      state.sel_nav_idx = math.max(1, math.min(#nav_rows, state.sel_nav_idx))
      pcall(vim.api.nvim_win_set_cursor, win, { nav_rows[state.sel_nav_idx], margin_w })
    end
  end

  local function switch_tab(next_idx)
    tab_idx = ((next_idx - 1) % #TABS) + 1
    state.sel_nav_idx = 1
    render()
  end

  local function move_nav(delta)
    local total = #state.nav_rows
    if total == 0 then
      return
    end
    state.sel_nav_idx = ((state.sel_nav_idx - 1 + delta) % total) + 1
    pcall(vim.api.nvim_win_set_cursor, win, { state.nav_rows[state.sel_nav_idx], 4 })
  end

  local function run_cursor()
    if not vim.api.nvim_win_is_valid(win) then
      return
    end
    local r = vim.api.nvim_win_get_cursor(win)[1]
    local item = state.row_actions[r]
    if item and type(item.run) == "function" then
      item.run()
    end
  end

  render()

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close_modal, bopts)
  vim.keymap.set("n", "<Esc>", close_modal, bopts)
  vim.keymap.set("n", "<C-c>", close_modal, bopts)

  for i, t in ipairs(TABS) do
    vim.keymap.set("n", t.key, function() switch_tab(i) end, bopts)
    vim.keymap.set("n", t.num, function() switch_tab(i) end, bopts)
  end
  vim.keymap.set("n", "<Tab>", function() switch_tab(tab_idx + 1) end, bopts)
  vim.keymap.set("n", "<S-Tab>", function() switch_tab(tab_idx - 1) end, bopts)
  vim.keymap.set("n", "l", function() switch_tab(tab_idx + 1) end, bopts)
  vim.keymap.set("n", "h", function() switch_tab(tab_idx - 1) end, bopts)
  vim.keymap.set("n", "<Right>", function() switch_tab(tab_idx + 1) end, bopts)
  vim.keymap.set("n", "<Left>", function() switch_tab(tab_idx - 1) end, bopts)

  vim.keymap.set("n", "j", function() move_nav(1) end, bopts)
  vim.keymap.set("n", "<Down>", function() move_nav(1) end, bopts)
  vim.keymap.set("n", "k", function() move_nav(-1) end, bopts)
  vim.keymap.set("n", "<Up>", function() move_nav(-1) end, bopts)
  vim.keymap.set("n", "<CR>", run_cursor, bopts)

  vim.keymap.set("n", "<LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if not (mp and mp.winid == win) then
      return
    end
    if mp.line == state.tab_row then
      if state.close_range and mp.column >= state.close_range.start_col and mp.column <= state.close_range.end_col then
        close_modal()
        return
      end
      for i, rng in ipairs(state.tab_ranges) do
        if mp.column >= rng.start_col and mp.column <= rng.end_col then
          switch_tab(i)
          return
        end
      end
      return
    end
    if state.row_actions[mp.line] then
      for i, r in ipairs(state.nav_rows) do
        if r == mp.line then
          state.sel_nav_idx = i
          break
        end
      end
      pcall(vim.api.nvim_win_set_cursor, win, { mp.line, 4 })
    end
  end, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", function()
    local mp = vim.fn.getmousepos()
    if mp and mp.winid == win and state.row_actions[mp.line] then
      local item = state.row_actions[mp.line]
      if type(item.run) == "function" then
        item.run()
      end
    end
  end, bopts)

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      if active_buf == buf then
        active_buf = nil
        active_win = nil
      end
    end,
  })

  return win, buf
end

function M.setup()
  vim.api.nvim_create_user_command("AVimSettings", function(cmd_opts)
    local arg = vim.trim(cmd_opts.args or ""):lower()
    M.open({ tab = arg ~= "" and arg or nil })
  end, {
    nargs = "?",
    complete = function()
      return { "overview", "loong", "agents", "system" }
    end,
    desc = "Open the floating aVim Settings Center",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>SS", "<cmd>AVimSettings<cr>", {
    group = "Settings",
    desc = "Settings center",
    label = "Open floating Settings Center (:AVimSettings)",
    cmd = "AVimSettings",
  })
  actions.map("n", "<leader>Sp", function()
    if package.loaded["lazy"] then
      vim.cmd("Lazy")
    else
      vim.notify("aVim: lazy.nvim is not loaded", vim.log.levels.WARN)
    end
  end, {
    group = "Settings",
    desc = "Plugin manager",
    label = "Open plugin manager (:Lazy)",
  })
end

return M
