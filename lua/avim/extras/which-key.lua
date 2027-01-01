-- Built-in Discoverability layer (which-key.nvim), enabled by default.
-- Disable via lua/user/config.lua: `return { extras = { ["which-key"] = false } }`.

local function build_icon_rules(icons)
  return {
    -- Core aVim domain groups & top-level actions
    { pattern = "agent", icon = icons.get("agent"), color = "green" },
    { pattern = "claude", icon = "✽", color = "orange" },
    { pattern = "codex", icon = "◎", color = "green" },
    { pattern = "opencode", icon = "◈", color = "azure" },
    { pattern = "antigravity", icon = "✦", color = "cyan" },
    { pattern = "copilot", icon = icons.get("agent"), color = "purple" },
    { pattern = "^pi$", icon = "π", color = "yellow" },
    { pattern = "chat", icon = icons.get("agent"), color = "green" },
    { pattern = "send", icon = icons.get("agent"), color = "green" },
    { pattern = "^default$", icon = icons.get("agent"), color = "green" },
    { pattern = "^message$", icon = icons.get("agent"), color = "green" },
    { pattern = "^list$", icon = icons.get("menu"), color = "cyan" },
    { pattern = "^comment$", icon = icons.get("review"), color = "orange" },
    { pattern = "^center$", icon = icons.get("settings"), color = "orange" },
    { pattern = "^other$", icon = icons.get("continue"), color = "cyan" },
    { pattern = "^run$", icon = icons.get("uat"), color = "green" },
    { pattern = "^selection$", icon = icons.get("file"), color = "cyan" },

    { pattern = "workflow", icon = icons.get("workflow"), color = "cyan" },
    { pattern = "preset", icon = icons.get("settings"), color = "cyan" },
    { pattern = "sdd", icon = icons.get("spec"), color = "green" },
    { pattern = "audit", icon = icons.get("review"), color = "yellow" },
    { pattern = "latchkey", icon = icons.get("agent"), color = "azure" },
    { pattern = "wiki", icon = icons.get("project"), color = "cyan" },
    { pattern = "^team$", icon = icons.get("workflow"), color = "green" },
    { pattern = "^solo$", icon = icons.get("agent"), color = "cyan" },
    { pattern = "^auto$", icon = icons.get("agent"), color = "green" },
    { pattern = "^allow all$", icon = icons.get("warn"), color = "orange" },
    { pattern = "^safe$", icon = icons.get("review"), color = "cyan" },
    { pattern = "^init$", icon = icons.get("diff_add"), color = "green" },

    { pattern = "file tree", icon = icons.get("explorer"), color = "blue" },
    { pattern = "explorer", icon = icons.get("explorer"), color = "blue" },
    { pattern = "^layout$", icon = icons.get("explorer"), color = "cyan" },
    { pattern = "^coding", icon = icons.get("explorer"), color = "cyan" },
    { pattern = "lazy", icon = icons.get("settings"), color = "azure" },
    { pattern = "diag", icon = icons.get("warn"), color = "yellow" },
    { pattern = "settings", icon = icons.get("settings"), color = "orange" },
    { pattern = "plugin", icon = icons.get("settings"), color = "azure" },
    { pattern = "dashboard", icon = icons.get("project"), color = "azure" },
    { pattern = "^home$", icon = icons.get("project"), color = "azure" },
    { pattern = "session", icon = icons.get("clock"), color = "cyan" },
    { pattern = "quit", icon = icons.get("quit"), color = "red" },
    { pattern = "menu", icon = icons.get("menu"), color = "yellow" },

    -- Common editing / workbench verbs not covered by stock which-key rules
    { pattern = "^pane$", icon = "", color = "blue" },
    { pattern = "split", icon = "", color = "blue" },
    { pattern = "maximize", icon = "", color = "blue" },
    { pattern = "equalize", icon = "󰕬", color = "blue" },
    { pattern = "review", icon = icons.get("review"), color = "orange" },
    { pattern = "lazygit", icon = icons.get("branch"), color = "orange" },
    { pattern = "scratch", icon = "󱓧", color = "yellow" },
    { pattern = "markdown", icon = "󰍔", color = "cyan" },
    { pattern = "outline", icon = "󰠶", color = "cyan" },
    { pattern = "checkbox", icon = "󰱒", color = "green" },
    { pattern = "hunk", icon = icons.get("diff_mod"), color = "orange" },
    { pattern = "blame", icon = icons.get("branch"), color = "orange" },
    { pattern = "stage", icon = icons.get("git_staged"), color = "green" },
    { pattern = "revert", icon = icons.get("continue"), color = "red" },
    { pattern = "spec", icon = icons.get("spec"), color = "cyan" },
    { pattern = "symbol", icon = icons.get("spec"), color = "purple" },
    { pattern = "resume", icon = icons.get("continue"), color = "cyan" },
    { pattern = "buffers", icon = icons.get("file"), color = "cyan" },
    { pattern = "grep", icon = icons.get("files"), color = "green" },
    { pattern = "keymap", icon = icons.get("mode"), color = "purple" },
    { pattern = "help", icon = icons.get("menu"), color = "cyan" },
    { pattern = "project", icon = icons.get("project"), color = "blue" },
    { pattern = "recent", icon = icons.get("clock"), color = "cyan" },
    { pattern = "save", icon = "󰆓", color = "green" },
    { pattern = "close", icon = icons.get("quit"), color = "red" },
    { pattern = "switch", icon = icons.get("continue"), color = "cyan" },
    { pattern = "new", icon = icons.get("diff_add"), color = "green" },
    { pattern = "theme", icon = "󰏘", color = "purple" },
    { pattern = "input mode", icon = icons.get("mode"), color = "cyan" },
    { pattern = "config", icon = icons.get("settings"), color = "orange" },
    { pattern = "customize", icon = icons.get("settings"), color = "purple" },
    { pattern = "update", icon = icons.get("continue"), color = "azure" },
    { pattern = "health", icon = "󰓙", color = "green" },
    { pattern = "quickfix", icon = icons.get("warn"), color = "yellow" },
    { pattern = "re%-run", icon = icons.get("continue"), color = "green" },
    { pattern = "word", icon = icons.get("files"), color = "green" },
    { pattern = "line", icon = icons.get("file"), color = "cyan" },
  }
end

local AGENT_KEY_TO_PROFILE = {
  c = "claude",
  x = "codex",
  o = "opencode",
  a = "agy",
  g = "copilot",
  p = "pi",
}

local cached_runnable_set = nil
local cached_runnable_at = 0

local function runnable_profile_set()
  local now = os.time()
  if cached_runnable_set ~= nil and (now - cached_runnable_at) < 10 then
    return cached_runnable_set
  end
  local set = {}
  local count = 0
  local ok_ag, ag = pcall(require, "avim.agent")
  if ok_ag and type(ag.runnable_profiles) == "function" then
    for _, name in ipairs(ag.runnable_profiles() or {}) do
      set[name] = true
      count = count + 1
    end
  end
  cached_runnable_set = count > 0 and set or false
  cached_runnable_at = now
  return cached_runnable_set
end

return {
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    lazy = true,
    opts = function(_, opts)
      local icons = require("avim.ui.icons")
      opts = vim.tbl_deep_extend("force", {
        preset = "helix",
        delay = 200,
        filter = function(mapping)
          local lhs = mapping.lhs or ""
          local leader = vim.g.mapleader or " "
          if lhs:sub(1, #leader) == leader then
            local rest = lhs:sub(#leader + 1)
            -- Hide editing-only split/pane/buffer entries while on the Dashboard landing surface
            if vim.bo.filetype == "avim-dashboard" then
              if rest == "-" or rest == "|" or rest == "<Bar>" or rest:sub(1, 1) == "b" or rest:sub(1, 1) == "p" then
                return false
              end
            end
            -- Hide uninstalled CLI sub-keys under `<leader>a{v,s,t,f,m}{c,x,o,a,g,p}` when at least 1 CLI is runnable
            local sub_mode, cli_key = rest:match("^a([vstfm])([cxoagp])$")
            if sub_mode and cli_key then
              local runnable = runnable_profile_set()
              if type(runnable) == "table" and not runnable[AGENT_KEY_TO_PROFILE[cli_key]] then
                return false
              end
            end
          end
          return true
        end,
        win = {
          border = require("avim.ui.board").float_border(),
          padding = { 1, 2 },
          title = true,
          title_pos = "center",
          wo = {
            winhighlight = "Normal:WhichKeyNormal,FloatBorder:WhichKeyBorder,FloatTitle:WhichKeyTitle,FloatFooter:WhichKeyFooter",
          },
        },
        layout = {
          spacing = 4,
        },
        icons = {
          mappings = icons.use_nerd(),
          rules = build_icon_rules(icons),
          keys = {
            Up = "↑ ",
            Down = "↓ ",
            Left = "← ",
            Right = "→ ",
            C = "⌃",
            M = "⌥",
            D = "⌘",
            S = "⇧",
            CR = "↵ ",
            Esc = "⎋ ",
            ScrollWheelDown = "󱕐 ",
            ScrollWheelUp = "󱕑 ",
            NL = "↵ ",
            BS = "← ",
            Space = "␣ ",
            Tab = "⇥ ",
          },
        },
        replace = {
          key = {
            { "<[Ss]pace>", "␣" },
            { "<[Tt]ab>", "⇥" },
            { "<[Cc][Rr]>", "↵" },
            { "<[Ee]sc>", "⎋" },
            { "<[Bb][Ss]>", "←" },
            { "<[Ll]eader>", "␣" },
            { "<[Bb]ar>", "|" },
          },
        },
      }, type(opts) == "table" and opts or {})
      if not opts.spec then
        opts.spec = require("avim.core.actions").which_key_spec()
      end
      return opts
    end,
    config = function(_, opts)
      require("which-key").setup(opts)
      -- Pressing <BS> at the top-level <leader> menu should cancel cleanly instead of
      -- climbing into level-0 root Normal-mode keys.
      local ok_st, wk_state = pcall(require, "which-key.state")
      if ok_st and type(wk_state) == "table" and type(wk_state.check) == "function" and not wk_state._avim_bs_wrapped then
        wk_state._avim_bs_wrapped = true
        local orig_check = wk_state.check
        wk_state.check = function(state, key)
          if key == "<BS>" and type(state) == "table" and state.node and state.mode and state.mode.tree then
            local parent = state.node.parent
            if not parent or parent == state.mode.tree.root then
              return orig_check(state, "<Esc>")
            end
          end
          return orig_check(state, key)
        end
      end
    end,
  },
}
