-- Lightweight, zero-dependency fuzzy file, grep, and buffer picker (echasnovski/mini.pick).
-- Disable via lua/user/config.lua: `return { modules = { picker = false } }`.

local function is_disabled()
  local d = vim.g.avim_disabled_plugins
  return type(d) == "table" and d.picker == true
end

return {
  {
    "echasnovski/mini.pick",
    version = false,
    lazy = true,
    cmd = "Pick",
    enabled = function()
      return not is_disabled() and not vim.g.avim_no_bootstrap
    end,
    opts = {
      options = {
        use_cache = true,
      },
      window = {
        config = function()
          local height = math.floor(0.618 * vim.o.lines)
          local width = math.floor(0.618 * vim.o.columns)
          return {
            anchor = "NW",
            height = height,
            width = width,
            row = math.floor(0.5 * (vim.o.lines - height)),
            col = math.floor(0.5 * (vim.o.columns - width)),
            border = "rounded",
          }
        end,
      },
    },
    config = function(_, opts)
      local ok, pick = pcall(require, "mini.pick")
      if ok and type(pick) == "table" and type(pick.setup) == "function" then
        local all = vim.g.avim_plugin_opts
        local user_opts = (type(all) == "table" and type(all["mini.pick"]) == "table") and all["mini.pick"] or {}
        pick.setup(vim.tbl_deep_extend("force", type(opts) == "table" and opts or {}, user_opts))
      end
    end,
  },
}
