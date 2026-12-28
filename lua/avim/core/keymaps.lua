local M = {}

local function is_sidebar_ft(ft)
  return ft == "NvimTree" or ft == "neo-tree" or ft == "avim-agent-dock"
end

local function real_content_wins()
  local wins = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      local ft = vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype or ""
      if not is_sidebar_ft(ft) then
        wins[#wins + 1] = w
      end
    end
  end
  return wins
end

---Close the current buffer cleanly; when closing the last listed buffer, return to Dashboard if enabled.
function M.close_buffer()
  local cur = vim.api.nvim_get_current_buf()
  if vim.bo[cur].filetype == "avim-dashboard" then
    vim.notify("aVim: press qq or <leader>qq to quit aVim", vim.log.levels.INFO)
    return
  end
  if vim.bo[cur].modified and vim.bo[cur].buftype == "" then
    vim.notify("aVim: save changes (:w) before closing buffer (or use :bd!)", vim.log.levels.WARN)
    return
  end
  local listed = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      local bt = vim.bo[b].buftype
      local name = vim.api.nvim_buf_get_name(b)
      local is_dir = vim.bo[b].filetype == "netrw" or (name ~= "" and vim.fn.isdirectory(name) == 1)
      if not is_dir and ((bt == "" and name ~= "") or bt == "terminal") then
        listed[#listed + 1] = b
      end
    end
  end
  if #listed > 0 then
    vim.api.nvim_set_current_buf(listed[#listed])
  else
    local dash = package.loaded["avim.ui.dashboard"]
    if type(dash) == "table" and type(dash.open) == "function" then
      dash.open()
    else
      vim.cmd("enew")
    end
  end
  if vim.api.nvim_buf_is_valid(cur) then
    pcall(vim.api.nvim_buf_delete, cur, { force = vim.bo[cur].buftype ~= "" })
  end
end

---Force-delete current buffer (even if modified) and close window if split.
function M.force_close_buffer()
  local cur = vim.api.nvim_get_current_buf()
  if vim.bo[cur].filetype == "avim-dashboard" then
    vim.notify("aVim: press qq or <leader>qq to quit aVim", vim.log.levels.INFO)
    return
  end
  local wins = real_content_wins()
  if #wins > 1 then
    pcall(vim.api.nvim_win_close, vim.api.nvim_get_current_win(), true)
  end
  if vim.api.nvim_buf_is_valid(cur) then
    pcall(vim.api.nvim_buf_delete, cur, { force = true })
  end
end

---Delete all other listed file buffers while preserving the current buffer and live terminal/Agent buffers.
function M.close_other_buffers()
  local cur = vim.api.nvim_get_current_buf()
  local closed = 0
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      if vim.bo[b].buftype == "" and not vim.bo[b].modified then
        if pcall(vim.api.nvim_buf_delete, b, { force = false }) then
          closed = closed + 1
        end
      end
    end
  end
  vim.notify(("aVim: closed %d other buffer(s)"):format(closed), vim.log.levels.INFO)
end

local term_buf = nil

---Toggle a persistent bottom shell terminal (`<C-/>`, LazyVim standard).
---Hides the window without killing the shell when toggled from inside the terminal.
function M.toggle_terminal()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)

  -- If already focused inside the shell terminal, hide it cleanly
  if term_buf and cur_buf == term_buf then
    if vim.api.nvim_get_mode().mode == "t" then
      pcall(vim.cmd, "stopinsert")
    end
    if #vim.api.nvim_tabpage_list_wins(0) > 1 then
      pcall(vim.api.nvim_win_close, cur_win, false)
    else
      vim.cmd("buffer #")
    end
    return
  end

  -- If the shell terminal is visible in another window of this tab, close/hide it
  if term_buf and vim.api.nvim_buf_is_valid(term_buf) then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_buf(w) == term_buf then
        if #vim.api.nvim_tabpage_list_wins(0) > 1 then
          pcall(vim.api.nvim_win_close, w, false)
        end
        return
      end
    end
  end

  local height = math.max(10, math.floor(vim.o.lines * 0.3))
  vim.cmd(("botright %dsplit"):format(height))
  if term_buf and vim.api.nvim_buf_is_valid(term_buf) and vim.bo[term_buf].buftype == "terminal" then
    vim.api.nvim_set_current_buf(term_buf)
  else
    vim.cmd("terminal")
    term_buf = vim.api.nvim_get_current_buf()
    vim.bo[term_buf].buflisted = false
  end
  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
end

local saved_zoom_cmd = {} -- tabpage -> winrestcmd string

---Toggle maximize/restore for the current window (LazyVim `<leader>wm`).
function M.toggle_maximize_window()
  local tab = vim.api.nvim_get_current_tabpage()
  if #vim.api.nvim_tabpage_list_wins(tab) <= 1 then
    saved_zoom_cmd[tab] = nil
    return
  end
  if saved_zoom_cmd[tab] then
    local restore = saved_zoom_cmd[tab]
    saved_zoom_cmd[tab] = nil
    pcall(vim.cmd, restore)
  else
    saved_zoom_cmd[tab] = vim.fn.winrestcmd()
    pcall(vim.cmd, "wincmd _")
    pcall(vim.cmd, "wincmd |")
  end
end

---Smart close: closes split windows when multiple editing panes exist, closes the buffer when on the last
---editing pane, and automatically returns to Dashboard when no buffers remain (never exits aVim on one key).
function M.smart_close()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  local ft = vim.bo[cur_buf].filetype
  if is_sidebar_ft(ft) then
    pcall(vim.api.nvim_win_close, cur_win, false)
    return
  end
  local wins = real_content_wins()
  if #wins > 1 then
    pcall(vim.api.nvim_win_close, cur_win, false)
    return
  end
  M.close_buffer()
end

local function has_keymap_in(maps, lhs, allow_builtin_desc)
  local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
  for _, km in ipairs(maps) do
    local k_lhs = vim.api.nvim_replace_termcodes(km.lhs or "", true, true, true)
    if k_lhs == target then
      if allow_builtin_desc and km.sid == -8 and (km.lnum or 0) == 0 and km.desc == allow_builtin_desc then
        return false
      end
      return true
    end
  end
  return false
end

---Check whether `lhs` is already bound in `mode` (checks both buffer-local when `bufnr` is given AND global mappings).
---@param mode string
---@param lhs string
---@param bufnr? integer
---@param allow_builtin_desc? string
---@return boolean
function M.has_keymap(mode, lhs, bufnr, allow_builtin_desc)
  if type(bufnr) == "number" then
    local ok_b, bmaps = pcall(vim.api.nvim_buf_get_keymap, bufnr, mode)
    if ok_b and type(bmaps) == "table" and has_keymap_in(bmaps, lhs, allow_builtin_desc) then
      return true
    end
  end
  local ok_g, gmaps = pcall(vim.api.nvim_get_keymap, mode)
  if ok_g and type(gmaps) == "table" and has_keymap_in(gmaps, lhs, allow_builtin_desc) then
    return true
  end
  return false
end

---Set a default global or buffer-local keymap only when the user has not already bound `lhs` in `mode`.
---Buffer-local mappings also respect existing global user mappings so aVim never shadows global bindings.
---Supports single mode string or list of modes, `opts.buffer` for buffer-local mappings, and
---`opts.replace_builtin_desc` to opt into replacing a specific stock Neovim default while still preserving user maps.
---@param mode string|string[]
---@param lhs string
---@param rhs string|function
---@param opts? table
function M.map_default(mode, lhs, rhs, opts)
  local modes = type(mode) == "table" and mode or { mode }
  local allow_builtin = opts and opts.replace_builtin_desc or nil
  local map_opts = opts
  if allow_builtin then
    map_opts = vim.tbl_extend("force", {}, opts)
    map_opts.replace_builtin_desc = nil
  end
  local buf = map_opts and map_opts.buffer
  if buf == true or buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  local bufnr = type(buf) == "number" and buf or nil
  for _, m in ipairs(modes) do
    if not M.has_keymap(m, lhs, bufnr, allow_builtin) then
      vim.keymap.set(m, lhs, rhs, map_opts)
    end
  end
end

---@param user_opts? { clear_search_on_esc?: boolean }
function M.setup(user_opts)
  user_opts = type(user_opts) == "table" and user_opts or {}
  local map_default = M.map_default

  -- Clear search highlight (opt-out via options.clear_search_on_esc = false; never clobbers existing <Esc> map)
  if user_opts.clear_search_on_esc ~= false then
    map_default({ "i", "n", "s" }, "<Esc>", "<cmd>noh<cr><esc>", { desc = "Escape and clear search highlight" })
  end

  -- Better up/down on wrapped lines (LazyVim standard)
  map_default({ "n", "x" }, "j", "v:count == 0 ? 'gj' : 'j'", { expr = true, silent = true, desc = "Down (wrap-aware)" })
  map_default({ "n", "x" }, "<Down>", "v:count == 0 ? 'gj' : 'j'", { expr = true, silent = true, desc = "Down (wrap-aware)" })
  map_default({ "n", "x" }, "k", "v:count == 0 ? 'gk' : 'k'", { expr = true, silent = true, desc = "Up (wrap-aware)" })
  map_default({ "n", "x" }, "<Up>", "v:count == 0 ? 'gk' : 'k'", { expr = true, silent = true, desc = "Up (wrap-aware)" })

  -- Move lines up/down (LazyVim standard)
  map_default("n", "<A-j>", "<cmd>execute 'move .+' . v:count1<cr>==", { desc = "Move line down" })
  map_default("n", "<A-k>", "<cmd>execute 'move .-' . (v:count1 + 1)<cr>==", { desc = "Move line up" })
  map_default("i", "<A-j>", "<esc><cmd>m .+1<cr>==gi", { desc = "Move line down" })
  map_default("i", "<A-k>", "<esc><cmd>m .-2<cr>==gi", { desc = "Move line up" })
  map_default("v", "<A-j>", ":<C-u>execute \"'<,'>move '>+\" . v:count1<cr>gv=gv", { desc = "Move selection down" })
  map_default("v", "<A-k>", ":<C-u>execute \"'<,'>move '<-\" . (v:count1 + 1)<cr>gv=gv", { desc = "Move selection up" })

  -- Consistent search direction: n always searches forward, N always backward (LazyVim standard)
  map_default("n", "n", "'Nn'[v:searchforward].'zv'", { expr = true, desc = "Next search result" })
  map_default({ "x", "o" }, "n", "'Nn'[v:searchforward]", { expr = true, desc = "Next search result" })
  map_default("n", "N", "'nN'[v:searchforward].'zv'", { expr = true, desc = "Prev search result" })
  map_default({ "x", "o" }, "N", "'nN'[v:searchforward]", { expr = true, desc = "Prev search result" })

  -- Window navigation & resize (LazyVim standard; replace Neovim's built-in <C-l> default while keeping user maps)
  map_default("n", "<C-h>", "<C-w>h", { desc = "Focus left window" })
  map_default("n", "<C-j>", "<C-w>j", { desc = "Focus lower window" })
  map_default("n", "<C-k>", "<C-w>k", { desc = "Focus upper window" })
  map_default("n", "<C-l>", "<C-w>l", {
    desc = "Focus right window",
    replace_builtin_desc = ":help CTRL-L-default",
  })
  map_default("n", "<C-Up>", "<cmd>resize +2<cr>", { desc = "Increase window height" })
  map_default("n", "<C-Down>", "<cmd>resize -2<cr>", { desc = "Decrease window height" })
  map_default("n", "<C-Left>", "<cmd>vertical resize -2<cr>", { desc = "Decrease window width" })
  map_default("n", "<C-Right>", "<cmd>vertical resize +2<cr>", { desc = "Increase window width" })

  -- Buffer cycling (LazyVim standard; [b / ]b are already native Neovim 0.13 defaults)
  map_default("n", "<S-h>", "<cmd>bprevious<cr>", { desc = "Prev buffer" })
  map_default("n", "<S-l>", "<cmd>bnext<cr>", { desc = "Next buffer" })

  -- Better visual indenting
  map_default("v", "<", "<gv", { desc = "Indent left" })
  map_default("v", ">", ">gv", { desc = "Indent right" })

  -- Persistent shell terminal toggle (`<C-/>` and `<C-_>` for terminal emulators sending C-_ for C-/)
  map_default({ "n", "t" }, "<C-/>", M.toggle_terminal, { desc = "Toggle terminal" })
  map_default({ "n", "t" }, "<C-_>", M.toggle_terminal, { desc = "Toggle terminal" })

  local actions = require("avim.core.actions")
  actions.register({ group = "Editor & System", key = "<C-/>", label = "Toggle bottom shell terminal", cmd = M.toggle_terminal })

  -- Buffer operations (<leader>b*, streamlined to core mainstream ops)
  actions.map("n", "<leader>bb", "<cmd>e #<cr>", { group = "Editor & System", desc = "Switch other buffer", label = "Switch to other buffer (:e #)", cmd = "e #" })
  actions.map("n", "<leader>bn", "<cmd>enew<cr>", { group = "Editor & System", desc = "New buffer", label = "New empty buffer (:enew)", cmd = "enew" })
  actions.map("n", "<leader>bw", "<cmd>write<cr>", { group = "Editor & System", desc = "Save buffer", label = "Save current buffer", cmd = "write" })
  actions.map("n", "<leader>bd", M.close_buffer, { group = "Editor & System", desc = "Close buffer", label = "Close buffer (returns to Dashboard if last)" })
  actions.map("n", "<leader>bo", M.close_other_buffers, { group = "Editor & System", desc = "Close other buffers", label = "Close other file buffers (keeps Agents alive)" })

  -- Window operations (<leader>w*, <leader>-, <leader>|)
  actions.map("n", "<leader>-", "<C-W>s", { group = "Editor & System", desc = "Split below", label = "Split window below (<C-w>s)", remap = true })
  actions.map("n", "<leader>|", "<C-W>v", { group = "Editor & System", desc = "Split right", label = "Split window right (<C-w>v)", remap = true })
  actions.map("n", "<leader>w-", "<C-W>s", { group = "Editor & System", desc = "Split below", label = "Split window below", remap = true })
  actions.map("n", "<leader>w|", "<C-W>v", { group = "Editor & System", desc = "Split right", label = "Split window right", remap = true })
  actions.map("n", "<leader>wd", M.smart_close, { group = "Editor & System", desc = "Close window", label = "Close current window" })
  actions.map("n", "<leader>wo", "<C-W>o", { group = "Editor & System", desc = "Close other windows", label = "Close other windows (<C-w>o)", remap = true })
  actions.map("n", "<leader>w=", "<C-W>=", { group = "Editor & System", desc = "Equalize windows", label = "Equalize window sizes (<C-w>=)", remap = true })
  actions.map("n", "<leader>wm", M.toggle_maximize_window, { group = "Editor & System", desc = "Maximize / restore", label = "Toggle maximize current window" })

  -- Tab operations (<leader><tab>*)
  actions.map("n", "<leader><tab><tab>", "<cmd>tabnew<cr>", { group = "Editor & System", desc = "New tab", label = "New tab (:tabnew)", cmd = "tabnew" })
  actions.map("n", "<leader><tab>d", "<cmd>tabclose<cr>", { group = "Editor & System", desc = "Close tab", label = "Close current tab (:tabclose)", cmd = "tabclose" })
  actions.map("n", "<leader><tab>]", "<cmd>tabnext<cr>", { group = "Editor & System", desc = "Next tab", label = "Next tab (:tabnext)", cmd = "tabnext" })
  actions.map("n", "<leader><tab>[", "<cmd>tabprevious<cr>", { group = "Editor & System", desc = "Prev tab", label = "Previous tab (:tabprevious)", cmd = "tabprevious" })
  actions.map("n", "<leader><tab>o", "<cmd>tabonly<cr>", { group = "Editor & System", desc = "Close other tabs", label = "Close other tabs (:tabonly)", cmd = "tabonly" })

  -- UI toggles & system health (<leader>u*)
  actions.map("n", "<leader>ul", function()
    vim.wo.number = not vim.wo.number
    vim.notify("aVim: line numbers " .. (vim.wo.number and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Toggle line numbers", label = "Toggle line numbers" })
  actions.map("n", "<leader>uw", function()
    vim.wo.wrap = not vim.wo.wrap
    vim.notify("aVim: word wrap " .. (vim.wo.wrap and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Toggle word wrap", label = "Toggle word wrap" })
  actions.map("n", "<leader>ud", function()
    local next_on = not vim.diagnostic.is_enabled()
    vim.diagnostic.enable(next_on)
    vim.notify("aVim: diagnostics " .. (next_on and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Toggle diagnostics", label = "Toggle diagnostics" })
  actions.map("n", "<leader>uh", "<cmd>checkhealth avim<cr>", { group = "Settings", desc = "Health check", label = "Run :checkhealth avim", cmd = "checkhealth avim" })

  -- Quit / close (<leader>q*)
  actions.map("n", "<leader>qc", M.smart_close, { group = "Editor & System", desc = "Close pane / buffer", label = "Close current pane or buffer (returns to Dashboard if last)" })
  actions.map("n", "<leader>qq", "<cmd>confirm qa<cr>", { group = "Editor & System", desc = "Quit aVim", label = "Quit aVim (:confirm qa)", cmd = "confirm qa" })
end

return M
