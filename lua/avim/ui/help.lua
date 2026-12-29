-- Native, zero-dependency searchable aVim Menu & Action Palette (<leader>? / :AVimHelp).
-- Single command center for both newcomers and experienced Neovim users (keyboard + mouse).

local actions = require("avim.core.actions")
local board = require("avim.ui.board")
local keymaps = require("avim.core.keymaps")

local M = {}

---Return the resolved list of currently available Menu actions from the single Action Registry.
---@return table[]
function M.actions()
  return actions.list()
end

---Lightweight case-insensitive fuzzy matcher (prefers exact substring, falls back to ordered subsequence).
---@param query string
---@param haystack string
---@return boolean matched, integer score
function M.fuzzy_match(query, haystack)
  local q = vim.trim(tostring(query or "")):lower()
  if q == "" then
    return true, 0
  end
  local h = tostring(haystack or ""):lower()
  local pos = h:find(q, 1, true)
  if pos then
    return true, 1000 - pos
  end
  local qi = 1
  local qlen = #q
  local span_start = nil
  for hi = 1, #h do
    if h:sub(hi, hi) == q:sub(qi, qi) then
      if not span_start then
        span_start = hi
      end
      qi = qi + 1
      if qi > qlen then
        return true, 500 - (hi - span_start)
      end
    end
  end
  return false, 0
end

---Filter available aVim Menu actions by a fuzzy query across group, key, and label.
---@param query? string
---@return table[]
function M.filter_actions(query)
  local all = M.actions()
  local q = vim.trim(tostring(query or ""))
  if q == "" then
    return all
  end
  local matched = {}
  for idx, item in ipairs(all) do
    local hay = item.group .. " " .. item.key .. " " .. item.label
    local ok, score = M.fuzzy_match(q, hay)
    if ok then
      matched[#matched + 1] = { item = item, score = score, idx = idx }
    end
  end
  table.sort(matched, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return a.idx < b.idx
  end)
  local out = {}
  for _, m in ipairs(matched) do
    out[#out + 1] = m.item
  end
  return out
end

local function open_with_mini_pick(initial_query)
  local ok_p, pick = pcall(require, "mini.pick")
  if not ok_p or type(pick.start) ~= "function" then
    return false
  end
  local can_set_query = type(pick.set_picker_query) == "function"
  local list = (initial_query ~= "" and not can_set_query) and M.filter_actions(initial_query) or M.actions()
  local items = {}
  for _, item in ipairs(list) do
    items[#items + 1] = {
      text = ("[%s]  %-18s  %s"):format(item.group, item.key, item.label),
      action = item,
    }
  end
  if initial_query ~= "" and can_set_query then
    vim.schedule(function()
      if type(pick.is_picker_active) == "function" and pick.is_picker_active() then
        pcall(pick.set_picker_query, vim.fn.split(initial_query, "\\zs"))
      end
    end)
  end
  pick.start({
    source = {
      name = "aVim Menu",
      items = items,
      choose = function(chosen)
        if not chosen or not chosen.action then
          return
        end
        local cmd = chosen.action.cmd
        vim.schedule(function()
          if type(cmd) == "function" then
            cmd()
          elseif type(cmd) == "string" then
            vim.cmd(cmd)
          end
        end)
      end,
    },
  })
  return true
end

---Open the searchable aVim Menu / Command Center.
---Uses `mini.pick` for live-as-you-type fuzzy filtering in interactive UIs when available,
---falling back cleanly to the native floating window offline or in headless sessions.
---@param opts? { query?: string, native?: boolean, use_picker?: boolean }
---@return integer|nil bufnr, integer|nil win
function M.open(opts)
  opts = opts or {}
  local active_query = vim.trim(tostring(opts.query or ""))
  local want_picker = opts.use_picker == true
    or (opts.native ~= true and #vim.api.nvim_list_uis() > 0 and actions.mod_enabled("picker"))
  if want_picker and open_with_mini_pick(active_query) then
    return nil, nil
  end
  local buf = board.create_scratch("avim-help")

  local ns = vim.api.nvim_create_namespace("avim_help")
  local line_action = {}

  local function render(win_id)
    local filtered = M.filter_actions(active_query)
    local filter_banner = active_query ~= ""
        and (" aVim Menu  ·  Filter: %s  (%d match%s — / refine, c clear, Esc reset)"):format(
          active_query,
          #filtered,
          #filtered == 1 and "" or "es"
        )
      or " aVim Menu  (/ filter · j/k or click · <Enter> run · q/Esc close)"

    local lines = {
      filter_banner,
      " " .. string.rep("─", 76),
    }
    local spans_by_row = {
      [1] = { { hl = "AVimTitle", start_col = 0, end_col = -1 } },
      [2] = { { hl = "AVimMuted", start_col = 0, end_col = -1 } },
    }
    line_action = {}
    local last_group = nil

    if #filtered == 0 then
      lines[#lines + 1] = ""
      lines[#lines + 1] = ("    No actions matching '%s' (press c or <BS> to clear filter)"):format(active_query)
      spans_by_row[#lines] = { { hl = "AVimBadgeGate", start_col = 0, end_col = -1 } }
    else
      for _, item in ipairs(filtered) do
        if item.group ~= last_group then
          lines[#lines + 1] = "  [" .. item.group .. "]"
          spans_by_row[#lines] = { { hl = "AVimSection", start_col = 0, end_col = -1 } }
          last_group = item.group
        end
        local row_line, row_spans = board.build_row({
          { "    " },
          { item.key, "AVimKey", 18 },
          { "  " },
          { item.label, "AVimLabel" },
        })
        lines[#lines + 1] = row_line
        spans_by_row[#lines] = row_spans
        line_action[#lines] = item
      end
    end

    board.render(buf, ns, lines, spans_by_row)

    if win_id and vim.api.nvim_win_is_valid(win_id) then
      for i = 1, #lines do
        if line_action[i] then
          pcall(vim.api.nvim_win_set_cursor, win_id, { i, 4 })
          break
        end
      end
    end
    return #lines
  end

  local initial_lines = render(nil)
  local win = board.open_centered_float(buf, {
    title = " aVim Menu ",
    max_width = 82,
    min_width = 54,
    target_height = initial_lines + 1,
    min_height = 14,
  })

  render(win)

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local function run_at_cursor()
    local lnum = vim.api.nvim_win_get_cursor(win)[1]
    local item = line_action[lnum]
    if not item then
      return
    end
    close()
    if type(item.cmd) == "function" then
      item.cmd()
    elseif type(item.cmd) == "string" then
      vim.cmd(item.cmd)
    end
  end

  local function prompt_filter()
    vim.ui.input({ prompt = "Filter aVim Menu: ", default = active_query }, function(input)
      if input == nil or not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(win) then
        return
      end
      active_query = vim.trim(input)
      render(win)
    end)
  end

  local function clear_filter()
    if active_query ~= "" then
      active_query = ""
      render(win)
    end
  end

  local function backspace_filter()
    local len = vim.fn.strchars(active_query)
    if len > 0 then
      active_query = vim.fn.strcharpart(active_query, 0, len - 1)
      render(win)
    end
  end

  local bopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close, bopts)
  vim.keymap.set("n", "<Esc>", function()
    if active_query ~= "" then
      clear_filter()
    else
      close()
    end
  end, bopts)
  vim.keymap.set("n", "/", prompt_filter, bopts)
  vim.keymap.set("n", "<C-f>", prompt_filter, bopts)
  vim.keymap.set("n", "c", clear_filter, bopts)
  vim.keymap.set("n", "<BS>", backspace_filter, bopts)
  vim.keymap.set("n", "<CR>", run_at_cursor, bopts)
  vim.keymap.set("n", "<2-LeftMouse>", run_at_cursor, bopts)

  return buf, win
end

function M.setup()
  vim.api.nvim_create_user_command("AVimHelp", function(cmd_opts)
    M.open({ query = cmd_opts.args ~= "" and cmd_opts.args or nil })
  end, { nargs = "?", desc = "Open searchable aVim Menu & Action Palette (optional initial filter)" })

  keymaps.map_default("n", "<leader>?", "<cmd>AVimHelp<cr>", { desc = "Help" })
  actions.register({
    group = "Editor & System",
    module = "help",
    key = "<leader>?",
    label = "Open Help / Action Menu (:AVimHelp)",
    desc = "Help",
    cmd = "AVimHelp",
  })
end

return M
