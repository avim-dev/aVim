-- Signature curated theme for aVim (dusk1644/loong.nvim).
-- Defaults to full `mode = "theme"` with the `只此青綠` (song) sub-theme (meander pane borders,
-- focused-pane frame, shichen accent, dim inactive panes) while keeping `logo = false` (aVim renders
-- its own Dashboard wordmark) and `seal = false` / `clock = false` (standard English mode & HH:MM clock
-- in the statusline by default; opt in to Chinese seal/shichen via Settings or `:Loong seal|clock`).
-- Customize via `lua/user/config.lua`: `core_plugin_opts = { loong = { theme = "封狼居胥", mode = "colorscheme" } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.theme == true
end

-- Only override aVim's own curated defaults; all other options inherit directly from loong.nvim's defaults.
local DEFAULT_LOONG_OPTS = {
  theme = "只此青綠",
  logo = false,
  seal = false,
  clock = false,
  border = "meander",
  card_frame = false,
  frame_corner = "round",
}

local wrapped_on_highlights = setmetatable({}, { __mode = "k" })

---Derive aVim semantic UI highlights from loong.nvim's resolved palette via its public `on_highlights` hook.
---Zero hardcoded hex colors: every group automatically tracks sub-themes, variants, and transparent mode.
---@param hl table<string, table>
---@param p table
local function apply_avim_highlights(hl, p)
  local ui_primary = p.ui_primary or p.gold
  local ui_secondary = p.ui_secondary or p.gold_soft
  local ui_emblem = p.ui_emblem or p.red_bright
  local float_bg = (type(hl.NormalFloat) == "table" and hl.NormalFloat.bg) or p.bg
  local float_border_fg = (type(hl.FloatBorder) == "table" and hl.FloatBorder.fg) or p.float_border or p.border
  local sb_bg = (type(hl.NormalSB) == "table" and hl.NormalSB.bg) or p.bg_alt

  local avim_groups = {
    AVimCardBorder = { fg = p.border },
    AVimFloatBorder = { fg = float_border_fg, bg = float_bg },
    AVimFloatBorderActive = { fg = ui_primary, bg = float_bg },
    AVimFloatTitle = { fg = ui_primary, bg = float_bg, bold = true },
    AVimFloatFooter = { fg = p.muted, bg = float_bg },
    AVimDialogBtnSel = { fg = ui_primary, bold = true },
    AVimDialogBtnSelDanger = { fg = p.red, bold = true },
    AVimDialogBtnSelOk = { fg = p.green_bright, bold = true },
    AVimDialogKey = { fg = ui_secondary, bold = true },
    AVimDialogKeyDanger = { fg = p.red, bold = true },
    AVimDialogKeyOk = { fg = p.green_bright, bold = true },
    AVimDialogCursor = { fg = float_bg, bg = float_bg, blend = 100 },
    AVimSection = { fg = ui_primary, bold = true, italic = false },
    AVimKey = { fg = ui_primary, bold = true, italic = false },
    AVimMuted = { fg = p.muted, italic = false },
    AVimSubtle = { fg = p.muted2, italic = false },
    AVimBrandAccent = { fg = ui_primary, bold = true },
    AVimBrandShadow = { fg = p.muted2 },
    AVimBrandWord = { fg = p.fg, bold = true },
    AVimSubtitleWord = { fg = p.fg, bold = true, italic = true },
    AVimSubtitleSlash = { fg = p.muted2, italic = true },
    AVimSelectBorder = { fg = ui_primary },
    AVimSelectBg = { bg = sb_bg },
    AVimSelectKey = { fg = p.green_bright, bg = sb_bg, bold = true },
    AVimSelectSep = { fg = ui_primary, bg = sb_bg },
    AVimSelectLabel = { fg = ui_secondary, bg = sb_bg, bold = true },
    AVimSelectDesc = { fg = p.muted, bg = sb_bg },
    AVimTimelineTitle = { fg = ui_secondary, bold = true },
    AVimTimelineLine = { fg = p.border },
    AVimTimelineDot = { fg = ui_primary },
    AVimTimelineYear = { fg = ui_secondary, bold = true },
    AVimTimelineFuture = { fg = p.purple, bold = true },
    AVimTimelineFutureItalic = { fg = p.purple, italic = true },
    AVimQuoteMuted = { fg = p.muted, italic = true },
    AVimQuoteAccent = { fg = ui_secondary, italic = true },
    AVimCatMuted = { fg = p.muted },
    AVimCatZzz = { fg = p.muted2, italic = true },
    AVimSettingsTabActive = { fg = ui_primary, bold = true, italic = false },
    AVimSettingsTab = { fg = p.muted, bg = p.surface, italic = false },
    AVimSettingsTabKey = { fg = ui_primary, bg = p.surface, bold = true, italic = false },
    AVimSettingsNavSel = { fg = ui_primary, bg = p.dousha, bold = true, italic = false },
    AVimSettingsNavItem = { fg = p.fg, bg = float_bg, italic = false },
    AVimSettingsNavMuted = { fg = p.muted, bg = float_bg, italic = false },
    AVimSettingsSwitchOn = { fg = p.green_bright, bold = true, italic = false },
    AVimSettingsSwitchOff = { fg = p.muted, italic = false },
    AVimSettingsValue = { fg = p.fg_cool or p.fg, italic = false },
    AVimSettingsValueAccent = { fg = p.green_bright, bold = true, italic = false },
    AVimStatusBar = { fg = p.fg, bg = p.bg_alt },
    AVimStatusBarMuted = { fg = p.muted, bg = p.bg_alt },
    AVimStatusBarSep = { fg = p.border, bg = p.bg_alt },
    AVimStatusProjBar = { fg = ui_primary, bg = p.surface, bold = true },
    AVimStatusBranch = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimStatusDiffAdd = { fg = p.green_bright, bg = p.bg_alt },
    AVimStatusDiffMod = { fg = p.amber, bg = p.bg_alt },
    AVimStatusDiffDel = { fg = p.red, bg = p.bg_alt },
    AVimStatusLsp = { fg = p.blue, bg = p.bg_alt },
    AVimStatusPos = { fg = p.fg, bg = p.surface, bold = true },
    AVimStatusAgentBar = { fg = p.green_bright, bg = p.bg_alt, bold = true },
    AVimStatusWfBar = { fg = p.gold, bg = p.bg_alt, bold = true },
    AVimStatusErrBar = { fg = p.red, bg = p.bg_alt, bold = true },
    AVimStatusWarnBar = { fg = p.amber, bg = p.bg_alt, bold = true },
    AVimStatusMode = { fg = p.bg, bg = ui_emblem, bold = true },
    AVimStatusModeInsert = { fg = p.bg, bg = p.green_bright, bold = true },
    AVimStatusModeVisual = { fg = p.bg, bg = p.ui_visual or p.gold, bold = true },
    AVimStatusModeTerminal = { fg = p.bg, bg = p.ui_terminal or p.cyan, bold = true },
    AVimStatusModeCommand = { fg = p.bg, bg = p.blue, bold = true },
    AVimStatusModeReplace = { fg = p.bg, bg = p.red, bold = true },
    AVimWinbar = { fg = p.fg, bg = p.surface, bold = true },
    AVimWinbarNC = { fg = p.muted, bg = p.bg_alt },
    AVimWinbarAccent = { fg = ui_primary, bg = p.surface, bold = true },
    AVimWinbarAgent = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimWinbarAgentNormal = { fg = p.bg, bg = ui_emblem, bold = true },
    AVimWinbarAgentSpawn = { fg = ui_primary, bg = p.surface, bold = true },
    AVimWinbarAgentBusyBright = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimWinbarAgentBusyDim = { fg = p.green, bg = p.surface },
    AVimWinbarAgentDone = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimWinbarAgentErr = { fg = p.red, bg = p.surface, bold = true },
    AVimWinbarPillSpawn = { fg = ui_primary, bg = p.surface, bold = true },
    AVimWinbarPillBusyBright = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimWinbarPillBusyDim = { fg = p.green, bg = p.surface },
    AVimWinbarPillDone = { fg = p.green_bright, bg = p.surface, bold = true },
    AVimWinbarPillErr = { fg = p.red, bg = p.surface, bold = true },
    AVimWinbarNCSpawn = { fg = ui_primary, bg = p.bg_alt, bold = true },
    AVimWinbarNCBusyBright = { fg = p.green_bright, bg = p.bg_alt, bold = true },
    AVimWinbarNCBusyDim = { fg = p.green, bg = p.bg_alt },
    AVimWinbarNCDone = { fg = p.green_bright, bg = p.bg_alt },
    AVimWinbarNCErr = { fg = p.red, bg = p.bg_alt },
    AVimDockNormal = { fg = p.fg, bg = sb_bg },
    AVimDockNormalNC = { fg = p.muted, bg = sb_bg },
    AVimDockEndOfBuffer = { fg = sb_bg, bg = sb_bg },
    AVimAgentBusyBright = { fg = p.green_bright, bold = true },
    AVimAgentBusyDim = { fg = p.green },
    AVimDockBorder = { fg = p.border, bg = sb_bg },
    AVimDockBorderActive = { fg = ui_primary, bg = sb_bg },
    AVimDockTitle = { fg = ui_primary, bg = sb_bg, bold = true },
    AVimDockTitleDim = { fg = p.muted, bg = sb_bg },
    AVimCardTitleExplorer = { fg = p.cyan, bg = sb_bg, bold = true },
    AVimCardTitleAgent = { fg = p.green_bright, bg = sb_bg, bold = true },
    AVimCardTitleWorkflow = { fg = ui_primary, bg = sb_bg, bold = true },
  }

  for name, spec in pairs(avim_groups) do
    hl[name] = spec
  end
end

local function resolve_opts(base)
  local base_tbl = type(base) == "function" and base() or base
  local merged = require("avim.core.lazy").merge_plugin_opts("loong", DEFAULT_LOONG_OPTS, base_tbl)
  local user_on_hl = merged.on_highlights
  if user_on_hl ~= false and not wrapped_on_highlights[user_on_hl] then
    local chained = function(hl, p)
      apply_avim_highlights(hl, p)
      if type(user_on_hl) == "function" then
        user_on_hl(hl, p)
      end
    end
    wrapped_on_highlights[chained] = true
    merged.on_highlights = chained
  end
  return merged
end

return {
  "dusk1644/loong.nvim",
  name = "loong.nvim",
  priority = 1000,
  lazy = false,
  enabled = function()
    return not is_disabled()
  end,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local merged = resolve_opts(opts)
    local ok_l, loong = pcall(require, "loong")
    if ok_l and type(loong) == "table" and type(loong.configure) == "function" then
      loong.configure(merged)
    end
    -- Register aVim's custom sidebar docks through loong's public facade for opt-in `card_frame` users.
    if ok_l and type(loong) == "table" and type(loong.register_card_frame) == "function" then
      loong.register_card_frame("avim-workflow-dock", {
        title = "Workflows",
        icon = "󰣪",
        icon_unicode = "◈",
        anchor = "full",
        min_height = 10,
        title_hl = "AVimCardTitleWorkflow",
        reserve_left_gutter = false,
      })
      loong.register_card_frame("avim-agent-dock", {
        title = "CLI Agents",
        icon = "󰚩",
        icon_unicode = "◆",
        anchor = "full",
        min_height = 10,
        title_hl = "AVimCardTitleAgent",
        reserve_left_gutter = false,
      })
    end
    -- Only activate components-only mode eagerly here; colorscheme application itself is
    -- coordinated by `avim.ui.theme` so explicit `options.colorscheme` and persisted `:AVimTheme` always win.
    if merged.mode == "components" and ok_l and type(loong) == "table" and type(loong.setup) == "function" then
      loong.setup(merged)
    end
  end,
}
