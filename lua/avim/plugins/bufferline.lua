-- Card-style sequential buffer & tab strip (akinsho/bufferline.nvim).
-- Styled natively by `loong.nvim` (`BufferLine*` highlights), with sidebar offsets,
-- unsaved-aware close buttons, and automatic hiding on the minimalist Dashboard.
-- Disable via lua/user/config.lua: `return { modules = { tabline = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.tabline == true
end

local function is_clean_dashboard()
  if vim.v.vim_did_enter == 0 then
    local argc = vim.fn.argc()
    if argc == 0 or (argc == 1 and vim.fn.isdirectory(tostring(vim.fn.argv(0) or "")) == 1) then
      return true
    end
  end
  if #vim.api.nvim_list_tabpages() > 1 then
    return false
  end
  local real_wins = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      real_wins[#real_wins + 1] = w
    end
  end
  if #real_wins ~= 1 then
    return false
  end
  local b = vim.api.nvim_win_get_buf(real_wins[1])
  return vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "avim-dashboard"
end

local HIDDEN_FTS = {
  ["avim-dashboard"] = true,
  ["avim-help"] = true,
  ["avim-settings"] = true,
  ["avim-agent-dock"] = true,
  ["avim-workflow-dock"] = true,
  ["avim-review-files"] = true,
  ["avim-spacer"] = true,
  snacks_picker_list = true,
  snacks_picker_input = true,
  snacks_layout_box = true,
  NvimTree = true,
  ["neo-tree"] = true,
  netrw = true,
  directory = true,
}

local function build_default_opts()
  local icons = require("avim.ui.icons")
  local close_buf = function(bufnr)
    require("avim.core.keymaps").close_buffer({ bufnr = bufnr })
  end
  local function read_hl_bg(group)
    local h = vim.api.nvim_get_hl(0, { name = group, link = false })
    if type(h) == "table" and type(h.bg) == "number" then
      return ("#%06x"):format(h.bg)
    end
    return nil
  end
  local explorer_title = icons.get("explorer") .. "  EXPLORER"
  local vert_fc = vim.opt.fillchars:get().vert
  local offset_sep = (type(vert_fc) == "string" and vert_fc ~= "") and vert_fc or "║"
  return {
    -- Keep bufferline's internal parent backgrounds synced with the active theme's BufferLine*
    -- groups so dynamically generated filetype icon highlights (mini.icons / devicons) inherit the
    -- exact filled tab background with zero black-box cutouts.
    highlights = function()
      local out = {}
      local bg_inactive = read_hl_bg("BufferLineBackground")
      local bg_visible = read_hl_bg("BufferLineBufferVisible")
      local bg_selected = read_hl_bg("BufferLineBufferSelected")
      if bg_inactive then
        out.background = { bg = bg_inactive }
      end
      if bg_visible then
        out.buffer_visible = { bg = bg_visible }
      end
      if bg_selected then
        out.buffer_selected = { bg = bg_selected }
      end
      return out
    end,
    options = {
      mode = "buffers",
      themable = true,
      numbers = "none",
      close_command = close_buf,
      right_mouse_command = close_buf,
      indicator = {
        style = "none",
      },
      buffer_close_icon = "×",
      modified_icon = icons.get("modified"),
      close_icon = "×",
      left_trunc_marker = "‹",
      right_trunc_marker = "›",
      max_name_length = 24,
      max_prefix_length = 14,
      truncate_names = true,
      tab_size = 16,
      diagnostics = "nvim_lsp",
      show_buffer_icons = icons.use_nerd(),
      show_buffer_close_icons = true,
      show_close_icon = false,
      show_tab_indicators = true,
      show_duplicate_prefix = true,
      separator_style = icons.use_nerd() and "slant" or { "", "" },
      always_show_bufferline = true,
      auto_toggle_bufferline = false,
      custom_filter = function(bufnr)
        if not vim.api.nvim_buf_is_valid(bufnr) then
          return false
        end
        if vim.b[bufnr].avim_bottom_term or vim.b[bufnr].avim_scratch then
          return false
        end
        local ft = vim.bo[bufnr].filetype
        if HIDDEN_FTS[ft] then
          return false
        end
        local name = vim.api.nvim_buf_get_name(bufnr)
        if name ~= "" and vim.fn.isdirectory(name) == 1 then
          return false
        end
        return true
      end,
      offsets = {
        {
          filetype = "snacks_layout_box",
          text = explorer_title,
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "snacks_picker_list",
          text = explorer_title,
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "snacks_picker_input",
          text = explorer_title,
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "NvimTree",
          text = explorer_title,
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "avim-agent-dock",
          text = icons.get("agent_on") .. "  CLI AGENTS",
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "avim-workflow-dock",
          text = icons.get("workflow") .. "  WORKFLOWS",
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
        {
          filetype = "avim-review-files",
          text = icons.get("review") .. "  DIFF REVIEW",
          text_align = "center",
          highlight = "BufferLineOffsetTitle",
          separator = offset_sep,
        },
      },
    },
  }
end

return {
  {
    "akinsho/bufferline.nvim",
    version = "*",
    lazy = true,
    event = "VeryLazy",
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("bufferline", build_default_opts(), base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("bufferline", build_default_opts(), opts)
      local ok, bl = pcall(require, "bufferline")
      if not (ok and type(bl) == "table" and type(bl.setup) == "function") then
        return
      end
      bl.setup(merged)

      local function sync_visibility()
        local want = is_clean_dashboard() and 0 or 2
        if vim.o.showtabline ~= want then
          vim.o.showtabline = want
        end
      end
      sync_visibility()

      local group = vim.api.nvim_create_augroup("avim_bufferline_visibility", { clear = true })
      vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "WinClosed", "TabEnter", "VimEnter" }, {
        group = group,
        callback = sync_visibility,
        desc = "Hide bufferline on clean minimalist Dashboard and show in workspaces",
      })
    end,
  },
}
