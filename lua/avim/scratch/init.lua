-- Thin LazyVim-aligned Scratchpad adapter (`<leader>.` / `<M-n>` / `:AVimScratch`).
-- Delegates directly to `folke/snacks.nvim` (`snacks.scratch`) for persistent markdown scratch
-- buffers per project/branch, with a minimal in-memory float fallback when offline.

local keymaps = require("avim.core.keymaps")

local M = {}

local fallback_buf = nil
local fallback_win = nil

local function get_snacks_scratch()
  local ok, snacks = pcall(require, "snacks")
  if ok and type(snacks) == "table" and type(snacks.scratch) == "table" then
    return snacks.scratch
  end
  return nil
end

local function toggle_fallback()
  if fallback_win and vim.api.nvim_win_is_valid(fallback_win) then
    pcall(vim.api.nvim_win_close, fallback_win, true)
    fallback_win = nil
    return
  end
  if not (fallback_buf and vim.api.nvim_buf_is_valid(fallback_buf)) then
    fallback_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[fallback_buf].buftype = "nofile"
    vim.bo[fallback_buf].bufhidden = "hide"
    vim.bo[fallback_buf].buflisted = false
    vim.bo[fallback_buf].swapfile = false
    vim.bo[fallback_buf].filetype = "markdown"
    vim.b[fallback_buf].avim_scratch = true
    vim.keymap.set("n", "q", function() toggle_fallback() end, { buffer = fallback_buf, silent = true, nowait = true })
  end
  fallback_win = require("avim.ui.board").open_centered_float(fallback_buf, {
    title = " Scratchpad ",
    max_width = 88,
    target_height = 26,
  })
end

---Toggle the persistent Scratchpad (`snacks.scratch`).
function M.toggle()
  local cur_mode = vim.api.nvim_get_mode().mode
  if cur_mode == "t" or cur_mode == "i" then
    pcall(vim.cmd, "stopinsert")
    vim.schedule(M.toggle)
    return
  end
  local sc = get_snacks_scratch()
  if sc and type(sc.open) == "function" then
    sc.open()
    return
  end
  toggle_fallback()
end

---Open the Scratchpad selector (`snacks.scratch.select`).
function M.select()
  local sc = get_snacks_scratch()
  if sc and type(sc.select) == "function" then
    sc.select()
    return
  end
  M.toggle()
end

function M.setup()
  vim.api.nvim_create_user_command("AVimScratch", function(cmd_opts)
    local arg = vim.trim(cmd_opts.args or ""):lower()
    if arg == "select" then
      M.select()
    else
      M.toggle()
    end
  end, {
    nargs = "?",
    complete = function()
      return { "toggle", "select" }
    end,
    desc = "Toggle or select persistent Scratchpad (snacks.scratch)",
  })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>.", M.toggle, {
    group = "Editor & System",
    module = "scratch",
    key = "<leader>. / <M-n>",
    desc = "Scratchpad",
    label = "Toggle persistent Scratchpad (:AVimScratch)",
    cmd = "AVimScratch",
  })
  keymaps.map_default({ "n", "i", "t" }, "<M-n>", M.toggle, { desc = "Toggle Scratchpad" })
end

return M
