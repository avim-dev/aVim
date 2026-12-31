-- Treesitter-powered Markdown reading experience (MeanderingProgrammer/render-markdown.nvim).
-- Styled natively by `loong.nvim` (`RenderMarkdown*` highlights): renders headings, code blocks,
-- callouts, tables, checkboxes, and bullets cleanly in Normal mode while keeping editing effortless.
-- Disable via lua/user/config.lua: `return { modules = { markdown = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.markdown == true
end

local function build_default_opts()
  return {
    file_types = { "markdown", "md", "mdx" },
    render_modes = { "n", "c", "t" },
    heading = {
      enabled = true,
      sign = false,
      width = "full",
      left_pad = 1,
      right_pad = 1,
    },
    code = {
      enabled = true,
      sign = false,
      style = "full",
      border = "thin",
      width = "block",
      left_pad = 2,
      right_pad = 2,
      min_width = 48,
    },
    dash = {
      enabled = true,
      width = "full",
    },
    bullet = {
      enabled = true,
    },
    checkbox = {
      enabled = true,
    },
    quote = {
      enabled = true,
    },
    pipe_table = {
      enabled = true,
      preset = "round",
    },
    callout = {
      note = { raw = "[!NOTE]", rendered = "󰋽 Note", highlight = "RenderMarkdownInfo" },
      tip = { raw = "[!TIP]", rendered = "󰌶 Tip", highlight = "RenderMarkdownSuccess" },
      important = { raw = "[!IMPORTANT]", rendered = "󰅾 Important", highlight = "RenderMarkdownHint" },
      warning = { raw = "[!WARNING]", rendered = "󰀪 Warning", highlight = "RenderMarkdownWarn" },
      caution = { raw = "[!CAUTION]", rendered = "󰳦 Caution", highlight = "RenderMarkdownError" },
    },
  }
end

return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    lazy = true,
    ft = { "markdown", "md", "mdx" },
    cmd = { "RenderMarkdown" },
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = function(_, base)
      return require("avim.core.lazy").merge_plugin_opts("render-markdown", build_default_opts(), base)
    end,
    config = function(_, opts)
      local merged = require("avim.core.lazy").merge_plugin_opts("render-markdown", build_default_opts(), opts)
      local ok, rm = pcall(require, "render-markdown")
      if ok and type(rm) == "table" and type(rm.setup) == "function" then
        rm.setup(merged)
      end
    end,
  },
}
