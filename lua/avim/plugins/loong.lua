-- Signature curated theme for aVim (dusk1644/loong.nvim).
-- Defaults to full `mode = "theme"` with the `只此青綠` (song) sub-theme (meander pane borders,
-- focused-pane frame, shichen accent, dim inactive panes) while keeping `logo = false` so aVim
-- renders its own Dashboard wordmark.
-- Customize via `lua/user/config.lua`: `core_plugin_opts = { loong = { theme = "封狼居胥", mode = "colorscheme" } }`.

local platform = require("avim.core.platform")

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.theme == true
end

local local_dir = platform.sibling_dir("loong.nvim")

-- Only override aVim's own curated defaults; all other options inherit directly from loong.nvim's defaults.
local DEFAULT_LOONG_OPTS = {
  theme = "只此青綠",
  logo = false,
  border = "meander",
  winborder = "solid",
  card_frame = false,
  frame_corner = "square",
}

---Wire `<leader>ul*` Loong appearance submenu (respecting user overrides via map_default).
local function wire_loong_keymaps()
  local keymaps = require("avim.core.keymaps")
  local function lcmd(...)
    for _, c in ipairs({ ... }) do
      pcall(vim.cmd, "Loong " .. c)
    end
  end
  local function reset_loong()
    local ok_c, lcfg = pcall(require, "loong.config")
    if ok_c and type(lcfg.reset) == "function" then
      lcfg.reset()
      pcall(vim.cmd.colorscheme, "loong")
      vim.notify("loong: 已恢復預設", vim.log.levels.INFO)
    end
  end

  local menu = {
    { "r", "重載配色", run = function() lcmd("reload") end },
    { "R", "恢復預設", run = reset_loong },
    { "?", "當前配置", run = function() lcmd("info") end },
    {
      "o",
      "模式",
      options = {
        { "t", "整體", "mode theme" },
        { "c", "純配色", "mode colorscheme" },
        { "p", "純組件", "mode components" },
      },
    },
    {
      "c",
      "組件",
      options = {
        { "s", "印章", "seal" },
        { "c", "時辰", "clock" },
        { "l", "盤龍", "logo" },
      },
    },
    {
      "a",
      "配色",
      options = {
        { "s", "時辰", "accent shichen" },
        { "c", "朱砂", "accent cinnabar" },
      },
    },
    {
      "w",
      "邊線",
      options = {
        { "m", "回紋", "border meander" },
        { "l", "格柵", "border lattice" },
        { "i", "冰裂", "border ice" },
        { "g", "留白", "border gap" },
        { "n", "無", "border none" },
      },
    },
    {
      "b",
      "邊框",
      options = {
        { "m", "回紋角", "frame_corner meander" },
        { "r", "圓角", "frame_corner round" },
        { "s", "方角", "frame_corner square" },
      },
    },
    {
      "m",
      "明暗",
      options = {
        { "d", "玄墨", "variant default" },
        { "b", "霜刃", "variant blade" },
        { "p", "宣紙", "variant paper" },
      },
    },
    {
      "f",
      "動畫",
      options = {
        { "f", "閃現", "pane_frame_mode flash" },
        { "a", "常駐", "pane_frame_mode always" },
        { "o", "關閉", "pane_frame_mode off" },
      },
    },
  }

  for _, item in ipairs(menu) do
    local prefix = "<leader>ul" .. item[1]
    if item.run then
      keymaps.map_default("n", prefix, item.run, { desc = item[2] })
    else
      for _, opt in ipairs(item.options) do
        local subcmds = { unpack(opt, 3) }
        keymaps.map_default("n", prefix .. opt[1], function()
          lcmd(unpack(subcmds))
        end, { desc = opt[2] })
      end
    end
  end
end

local function resolve_opts(base)
  local base_tbl = type(base) == "function" and base() or base
  return require("avim.core.lazy").merge_plugin_opts("loong", DEFAULT_LOONG_OPTS, base_tbl)
end

local spec = {
  name = "loong.nvim",
  priority = 1000,
  lazy = false,
  enabled = function()
    if is_disabled() then
      return false
    end
    return local_dir ~= nil or not vim.g.avim_no_bootstrap
  end,
  opts = function(_, base)
    return resolve_opts(base)
  end,
  config = function(_, opts)
    local merged = resolve_opts(opts)
    local ok_cfg, loong_cfg = pcall(require, "loong.config")
    local ok_cmd, loong_cmd = pcall(require, "loong.command")
    if ok_cfg and type(loong_cfg.setup) == "function" then
      loong_cfg.setup(merged)
    end
    if ok_cmd and type(loong_cmd.setup) == "function" then
      loong_cmd.setup()
    end
    wire_loong_keymaps()
    -- Register aVim's 3 parallel right-hand cockpit panels (Explorer | Workflows | CLI Agents)
    -- as equal-height square cards (filling the centered 80% cockpit band) with focus-breathing borders.
    local ok_cf, card_frame = pcall(require, "loong.card_frame")
    if ok_cf and type(card_frame) == "table" and type(card_frame.register) == "function" then
      card_frame.register("NvimTree", {
        title = "Explorer",
        icon = "󰙅",
        icon_unicode = "☰",
        anchor = "full",
        min_height = 10,
        title_hl = "AVimCardTitleExplorer",
        reserve_left_gutter = true,
      })
      card_frame.register("avim-workflow-dock", {
        title = "Workflows",
        icon = "󰣪",
        icon_unicode = "◈",
        anchor = "full",
        min_height = 10,
        title_hl = "AVimCardTitleWorkflow",
        reserve_left_gutter = false,
      })
      card_frame.register("avim-agent-dock", {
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
    if merged.mode == "components" then
      local ok_l, loong = pcall(require, "loong")
      if ok_l and type(loong.setup) == "function" then
        loong.setup(merged)
      end
    end
  end,
}

if local_dir then
  spec.dir = local_dir
else
  spec[1] = "dusk1644/loong.nvim"
end

return spec
