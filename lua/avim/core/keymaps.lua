local M = {}

local function is_sidebar_ft(ft)
  return ft == "snacks_picker_list" or ft == "snacks_picker_input" or ft == "snacks_layout_box"
    or ft == "NvimTree" or ft == "neo-tree" or ft == "avim-agent-dock" or ft == "avim-workflow-dock" or ft == "avim-spacer"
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

---Close the given (or current) buffer cleanly; when closing the last listed buffer, return to Dashboard if enabled.
---@param opts? { bufnr?: integer, force?: boolean }
function M.close_buffer(opts)
  opts = opts or {}
  local cur = (type(opts.bufnr) == "number" and vim.api.nvim_buf_is_valid(opts.bufnr))
      and opts.bufnr
    or vim.api.nvim_get_current_buf()
  if vim.bo[cur].filetype == "avim-dashboard" then
    vim.notify("aVim: press q or <leader>qq to quit aVim", vim.log.levels.INFO)
    return
  end
  local function do_close(force)
    if not vim.api.nvim_buf_is_valid(cur) then
      return
    end
    vim.b[cur]._avim_closing = true
    if force then
      vim.bo[cur].modified = false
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
    local showing_wins = vim.fn.win_findbuf(cur)
    for _, w in ipairs(showing_wins) do
      if vim.api.nvim_win_is_valid(w) then
        if #listed > 0 then
          pcall(vim.api.nvim_win_set_buf, w, listed[#listed])
        else
          vim.api.nvim_set_current_win(w)
          local dash = package.loaded["avim.ui.dashboard"]
          if type(dash) == "table" and type(dash.open_if_empty) == "function" then
            if not dash.open_if_empty({ ignore_buf = cur, force_ui = #vim.api.nvim_list_uis() > 0 or nil }) then
              if type(dash.open) == "function" then
                dash.open()
              else
                vim.cmd("enew")
              end
            end
          elseif type(dash) == "table" and type(dash.open) == "function" then
            dash.open()
          else
            vim.cmd("enew")
          end
        end
      end
    end
    if vim.api.nvim_buf_is_valid(cur) then
      pcall(vim.api.nvim_buf_delete, cur, { force = force or vim.bo[cur].buftype ~= "" })
    end
  end

  if vim.bo[cur].modified and vim.bo[cur].buftype == "" and not opts.force then
    if #vim.api.nvim_list_uis() > 0 then
      local ok_d, dialogs = pcall(require, "avim.ui.dialogs")
      if ok_d and type(dialogs.confirm) == "function" then
        local bname = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(cur), ":t")
        if bname == "" then
          bname = "[No Name]"
        end
        dialogs.confirm({
          title = "Unsaved Changes",
          message = ("Save changes to %s before closing?"):format(bname),
          choices = {
            { id = "save", label = "Save & Close", key = "y", hl = "AVimBadgeActive" },
            { id = "discard", label = "Discard & Close", key = "d", hl = "AVimBadgeError" },
            { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" },
          },
        }, function(choice)
          if not choice or choice.id == "cancel" then
            return
          end
          if choice.id == "save" then
            local ok_w = pcall(vim.api.nvim_buf_call, cur, function()
              vim.cmd("write")
            end)
            if ok_w then
              do_close(false)
            end
          elseif choice.id == "discard" then
            do_close(true)
          end
        end)
        return
      end
    end
    vim.notify("aVim: save changes (:w) before closing buffer (or use :bd!)", vim.log.levels.WARN)
    return
  end
  do_close(opts.force == true)
end

---Quit aVim cleanly with a 2-step centered floating confirmation card (interactive UI).
---When the persistent Scratchpad holds unsaved notes, asks first whether to Discard, Save as file,
---or Send to workflow (`wiki` / `sdd` / `audit`).
function M.quit_avim(opts)
  opts = opts or {}
  local sc = package.loaded["avim.scratch"]
  if not opts.from_scratch and type(sc) == "table" and type(sc.has_content) == "function" and sc.has_content() and #vim.api.nvim_list_uis() > 0 then
    sc.prompt_exit(function()
      M.quit_avim({ from_scratch = true })
    end)
    return
  end

  local modified = {}
  local running_terms = 0
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      if vim.bo[b].buftype == "" and vim.bo[b].modified then
        modified[#modified + 1] = b
      elseif vim.bo[b].buftype == "terminal" then
        local jid = vim.b[b].terminal_job_id
        if type(jid) == "number" and jid > 0 then
          local ok_w, res = pcall(vim.fn.jobwait, { jid }, 0)
          if ok_w and type(res) == "table" and res[1] == -1 then
            running_terms = running_terms + 1
          end
        end
      end
    end
  end

  if #vim.api.nvim_list_uis() == 0 then
    if #modified == 0 and running_terms == 0 then
      pcall(vim.cmd, "qa")
    else
      pcall(vim.cmd, "confirm qa")
    end
    return
  end

  if opts.from_scratch and #modified == 0 and running_terms == 0 then
    pcall(vim.cmd, "qa!")
    return
  end

  local parts = {}
  if #modified > 0 then
    parts[#parts + 1] = ("%d unsaved file(s)"):format(#modified)
  end
  if running_terms > 0 then
    parts[#parts + 1] = ("%d running session(s)"):format(running_terms)
  end
  local message = #parts > 0 and table.concat(parts, " · ") or "Exit aVim?"

  local choices = {}
  if #modified > 0 then
    choices[#choices + 1] = { id = "save_quit", label = "Save & Quit", key = "s", hl = "AVimBadgeActive" }
    choices[#choices + 1] = { id = "quit", label = "Discard & Quit", key = "y", hl = "AVimBadgeError" }
  else
    choices[#choices + 1] = { id = "quit", label = "Yes, Quit", key = "y", hl = "AVimBadgeError" }
  end
  choices[#choices + 1] = { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" }

  require("avim.ui.dialogs").confirm({
    title = "Quit aVim",
    message = message,
    choices = choices,
  }, function(choice)
    if not choice or choice.id == "cancel" then
      return
    end
    if choice.id == "save_quit" then
      local ok_wa = pcall(vim.cmd, "silent wall")
      if ok_wa then
        pcall(vim.cmd, "qa!")
      end
    elseif choice.id == "quit" then
      pcall(vim.cmd, "qa!")
    end
  end)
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
local term_prev_win = nil

local function is_term_job_alive(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == "terminal") then
    return false
  end
  local jid = vim.b[buf].terminal_job_id
  if type(jid) ~= "number" or jid <= 0 then
    return false
  end
  local ok_w, res = pcall(vim.fn.jobwait, { jid }, 0)
  return ok_w and type(res) == "table" and res[1] == -1
end

local function wire_bottom_terminal_buf(buf)
  vim.b[buf].avim_bottom_term = true
  vim.bo[buf].buflisted = false
  vim.bo[buf].bufhidden = "hide"
  local bopts = { buffer = buf, silent = true, nowait = true }
  -- Pressing `q` in Terminal-Normal mode hides the bottom terminal cleanly instead of quitting aVim
  vim.keymap.set("n", "q", function() M.toggle_terminal() end, vim.tbl_extend("force", bopts, { desc = "Hide bottom terminal" }))
  local group = vim.api.nvim_create_augroup("avim_bottom_term_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("TermClose", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(buf) then
          return
        end
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == buf then
            local tab = vim.api.nvim_win_get_tabpage(w)
            if #vim.api.nvim_tabpage_list_wins(tab) > 1 then
              pcall(vim.api.nvim_win_close, w, true)
            end
          end
        end
        if term_buf == buf then
          term_buf = nil
        end
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
        if term_prev_win and vim.api.nvim_win_is_valid(term_prev_win) then
          pcall(vim.api.nvim_set_current_win, term_prev_win)
        end
      end)
    end,
    desc = "Auto-close bottom shell terminal split when shell exits",
  })
end

local function do_toggle_terminal()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)

  -- If the bottom shell terminal is visible in ANY window of this tab, hide it cleanly without killing the shell
  if term_buf and vim.api.nvim_buf_is_valid(term_buf) then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == term_buf then
        if #vim.api.nvim_tabpage_list_wins(0) > 1 then
          pcall(vim.api.nvim_win_close, w, false)
          if term_prev_win and vim.api.nvim_win_is_valid(term_prev_win) then
            pcall(vim.api.nvim_set_current_win, term_prev_win)
          end
        else
          local dash = package.loaded["avim.ui.dashboard"]
          if type(dash) == "table" and type(dash.open) == "function" then
            dash.open()
          else
            pcall(vim.cmd, "enew")
          end
        end
        return
      end
    end
  end

  if cur_buf ~= term_buf then
    term_prev_win = cur_win
  end

  -- Clean up stale exited terminal buffer before spawning a fresh shell
  if term_buf and vim.api.nvim_buf_is_valid(term_buf) and not is_term_job_alive(term_buf) then
    pcall(vim.api.nvim_buf_delete, term_buf, { force = true })
    term_buf = nil
  end

  local height = math.max(10, math.floor(vim.o.lines * 0.3))
  vim.g._avim_opening_bottom_term = true
  local ok_term, term_err = pcall(function()
    vim.cmd(("botright %dsplit"):format(height))
    local twin = vim.api.nvim_get_current_win()
    if term_buf and is_term_job_alive(term_buf) then
      vim.api.nvim_win_set_buf(twin, term_buf)
    else
      vim.cmd("terminal")
      term_buf = vim.api.nvim_get_current_buf()
      wire_bottom_terminal_buf(term_buf)
    end

    pcall(vim.api.nvim_set_option_value, "winfixheight", true, { scope = "local", win = twin })
    pcall(vim.api.nvim_set_option_value, "number", false, { scope = "local", win = twin })
    pcall(vim.api.nvim_set_option_value, "relativenumber", false, { scope = "local", win = twin })
    pcall(vim.api.nvim_set_option_value, "signcolumn", "no", { scope = "local", win = twin })
    pcall(vim.api.nvim_set_option_value, "cursorline", false, { scope = "local", win = twin })
    pcall(vim.api.nvim_set_option_value, "wrap", false, { scope = "local", win = twin })
  end)
  vim.g._avim_opening_bottom_term = nil
  if not ok_term then
    vim.notify("aVim: failed to open terminal: " .. tostring(term_err), vim.log.levels.ERROR)
    return
  end

  if #vim.api.nvim_list_uis() > 0 then
    pcall(vim.cmd, "startinsert")
  end
end

---Toggle a persistent bottom shell terminal (`<C-/>` / `<leader>ft`, LazyVim standard).
---Press once to show at the bottom; press again (from Normal, Insert, or Terminal mode) to hide
---without killing the shell or dismissing Dashboard.
function M.toggle_terminal()
  local mode = vim.api.nvim_get_mode().mode
  if mode == "t" or mode == "i" then
    pcall(vim.cmd, "stopinsert")
    vim.schedule(do_toggle_terminal)
    return
  end
  do_toggle_terminal()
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

---Smart close: closes split windows when multiple editing panes exist (prompting immediately if the
---closing pane holds the only visible copy of an unsaved file), closes the buffer when on the last
---editing pane, and automatically returns to Dashboard when no buffers remain (never exits aVim on one key).
function M.smart_close()
  local cur_win = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur_win)
  if vim.b[cur_buf].avim_bottom_term then
    M.toggle_terminal()
    return
  end
  if vim.b[cur_buf].avim_scratch then
    local sc = package.loaded["avim.scratch"]
    if type(sc) == "table" and type(sc.hide) == "function" then
      sc.hide()
      return
    end
  end
  local ft = vim.bo[cur_buf].filetype
  if is_sidebar_ft(ft) then
    pcall(vim.api.nvim_win_close, cur_win, false)
    return
  end
  local wins = real_content_wins()
  if #wins > 1 then
    local only_copy = #vim.fn.win_findbuf(cur_buf) <= 1
    if only_copy and vim.bo[cur_buf].buftype == "" and vim.bo[cur_buf].modified then
      if #vim.api.nvim_list_uis() > 0 then
        local ok_d, dialogs = pcall(require, "avim.ui.dialogs")
        if ok_d and type(dialogs.confirm) == "function" then
          local bname = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(cur_buf), ":t")
          if bname == "" then
            bname = "[No Name]"
          end
          dialogs.confirm({
            title = "Unsaved Changes",
            message = ("Save changes to %s before closing?"):format(bname),
            choices = {
              { id = "save", label = "Save & Close", key = "y", hl = "AVimBadgeActive" },
              { id = "discard", label = "Discard & Close", key = "d", hl = "AVimBadgeError" },
              { id = "cancel", label = "Cancel", key = "n", hl = "AVimMuted" },
            },
          }, function(choice)
            if not choice or choice.id == "cancel" then
              return
            end
            if choice.id == "save" then
              local ok_w = pcall(vim.api.nvim_buf_call, cur_buf, function()
                vim.cmd("write")
              end)
              if ok_w and vim.api.nvim_win_is_valid(cur_win) then
                pcall(vim.api.nvim_win_close, cur_win, false)
              end
            elseif choice.id == "discard" then
              if vim.api.nvim_buf_is_valid(cur_buf) then
                vim.b[cur_buf]._avim_closing = true
                vim.bo[cur_buf].modified = false
              end
              if vim.api.nvim_win_is_valid(cur_win) then
                pcall(vim.api.nvim_win_close, cur_win, true)
              end
              if vim.api.nvim_buf_is_valid(cur_buf) then
                pcall(vim.api.nvim_buf_delete, cur_buf, { force = true })
              end
            end
          end)
          return
        end
      end
      vim.notify("aVim: save changes (:w) before closing window", vim.log.levels.WARN)
      return
    end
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

  -- Persistent shell terminal toggle (`<C-/>`, `<C-_>`, and `<leader>ft`, LazyVim standard)
  map_default({ "n", "t", "i" }, "<C-/>", M.toggle_terminal, { desc = "Toggle terminal" })
  map_default({ "n", "t", "i" }, "<C-_>", M.toggle_terminal, { desc = "Toggle terminal" })
  -- LazyVim Terminal-Mode ergonomics: double-<Esc> exits terminal mode; <C-h/j/k/l> moves between panes
  map_default("t", "<Esc><Esc>", "<C-\\><C-n>", { desc = "Exit terminal mode" })
  map_default("t", "<C-h>", "<cmd>wincmd h<cr>", { desc = "Focus left window" })
  map_default("t", "<C-j>", "<cmd>wincmd j<cr>", { desc = "Focus lower window" })
  map_default("t", "<C-k>", "<cmd>wincmd k<cr>", { desc = "Focus upper window" })
  map_default("t", "<C-l>", "<cmd>wincmd l<cr>", { desc = "Focus right window" })

  local actions = require("avim.core.actions")
  actions.register({ group = "Editor & System", key = "<C-/>", label = "Toggle bottom shell terminal", cmd = M.toggle_terminal })
  actions.map("n", "<leader>ft", M.toggle_terminal, { group = "Editor & System", desc = "Terminal", label = "Toggle bottom shell terminal (<C-/>)" })

  -- Buffer operations (<leader>b*)
  actions.map("n", "<leader>bb", "<cmd>e #<cr>", { group = "Editor & System", desc = "Other", label = "Switch to other buffer (:e #)", cmd = "e #" })
  actions.map("n", "<leader>bn", "<cmd>enew<cr>", { group = "Editor & System", desc = "New", label = "New empty buffer (:enew)", cmd = "enew" })
  actions.map("n", "<leader>bw", "<cmd>write<cr>", { group = "Editor & System", desc = "Save", label = "Save current buffer", cmd = "write" })
  actions.map("n", "<leader>bd", M.close_buffer, { group = "Editor & System", desc = "Close", label = "Close buffer (returns to Dashboard if last)" })
  actions.map("n", "<leader>bo", M.close_other_buffers, { group = "Editor & System", desc = "Close others", label = "Close other file buffers (keeps Agents alive)" })

  -- Window operations (<leader>w*, <leader>-, <leader>|; guarded on Dashboard landing surface)
  local function split_win(cmd)
    if vim.bo.filetype == "avim-dashboard" then
      return
    end
    vim.cmd(cmd)
  end
  actions.map("n", "<leader>-", function() split_win("split") end, { group = "Editor & System", desc = "Split below", label = "Split window below (<C-w>s)" })
  actions.map("n", "<leader>|", function() split_win("vsplit") end, { group = "Editor & System", desc = "Split right", label = "Split window right (<C-w>v)" })
  actions.map("n", "<leader>w-", "<C-W>s", { group = "Editor & System", desc = "Split below", label = "Split window below", remap = true })
  actions.map("n", "<leader>w|", "<C-W>v", { group = "Editor & System", desc = "Split right", label = "Split window right", remap = true })
  actions.map("n", "<leader>wd", M.smart_close, { group = "Editor & System", desc = "Close", label = "Close current window" })
  actions.map("n", "<leader>wo", "<C-W>o", { group = "Editor & System", desc = "Close others", label = "Close other windows (<C-w>o)", remap = true })
  actions.map("n", "<leader>w=", "<C-W>=", { group = "Editor & System", desc = "Equalize", label = "Equalize window sizes (<C-w>=)", remap = true })
  actions.map("n", "<leader>wm", M.toggle_maximize_window, { group = "Editor & System", desc = "Maximize", label = "Toggle maximize current window" })

  -- Tab operations (<leader><tab>*)
  actions.map("n", "<leader><tab><tab>", "<cmd>tabnew<cr>", { group = "Editor & System", desc = "New", label = "New tab (:tabnew)", cmd = "tabnew" })
  actions.map("n", "<leader><tab>d", "<cmd>tabclose<cr>", { group = "Editor & System", desc = "Close", label = "Close current tab (:tabclose)", cmd = "tabclose" })
  actions.map("n", "<leader><tab>]", "<cmd>tabnext<cr>", { group = "Editor & System", desc = "Next", label = "Next tab (:tabnext)", cmd = "tabnext" })
  actions.map("n", "<leader><tab>[", "<cmd>tabprevious<cr>", { group = "Editor & System", desc = "Prev", label = "Previous tab (:tabprevious)", cmd = "tabprevious" })
  actions.map("n", "<leader><tab>o", "<cmd>tabonly<cr>", { group = "Editor & System", desc = "Close others", label = "Close other tabs (:tabonly)", cmd = "tabonly" })

  -- UI toggles (<leader>u*; <leader>ul is reserved for the Loong submenu)
  actions.map("n", "<leader>un", function()
    vim.wo.number = not vim.wo.number
    vim.notify("aVim: line numbers " .. (vim.wo.number and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Line numbers", label = "Toggle line numbers" })
  actions.map("n", "<leader>uw", function()
    vim.wo.wrap = not vim.wo.wrap
    vim.notify("aVim: word wrap " .. (vim.wo.wrap and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Word wrap", label = "Toggle word wrap" })
  actions.map("n", "<leader>ud", function()
    local next_on = not vim.diagnostic.is_enabled()
    vim.diagnostic.enable(next_on)
    vim.notify("aVim: diagnostics " .. (next_on and "ON" or "OFF"), vim.log.levels.INFO)
  end, { group = "Settings", desc = "Diagnostics", label = "Toggle diagnostics" })

  -- System health under Settings (accessible via Settings Center and <leader>?)
  actions.register({ group = "Settings", key = ":checkhealth avim", desc = "Health", label = "Run :checkhealth avim", cmd = "checkhealth avim" })

  -- Quit / close (<leader>q*)
  actions.map("n", "<leader>qc", M.smart_close, { group = "Editor & System", desc = "Close pane", label = "Close current pane or buffer (returns to Dashboard if last)" })
  actions.map("n", "<leader>qq", M.quit_avim, { group = "Editor & System", desc = "Quit", label = "Quit aVim (floating confirmation)" })

  -- Prompt immediately when running `:q` on an unsaved file even when sidebars or other splits are open
  -- (otherwise `hidden = true` silently hides the modified buffer until aVim exits).
  local quit_guard_group = vim.api.nvim_create_augroup("avim_quit_unsaved_guard", { clear = true })
  vim.api.nvim_create_autocmd("QuitPre", {
    group = quit_guard_group,
    callback = function()
      if #vim.api.nvim_list_uis() == 0 then
        return
      end
      local cur_win = vim.api.nvim_get_current_win()
      if not vim.api.nvim_win_is_valid(cur_win) or vim.api.nvim_win_get_config(cur_win).relative ~= "" then
        return
      end
      local cur_buf = vim.api.nvim_win_get_buf(cur_win)
      if not (vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].buftype == "" and vim.bo[cur_buf].modified) then
        return
      end
      if vim.b[cur_buf]._avim_closing then
        return
      end
      if #vim.fn.win_findbuf(cur_buf) > 1 then
        return
      end
      -- Count total normal windows across all tabpages; if this is the only window, Neovim's `confirm` already prompts.
      local total_real = 0
      for _, tp in ipairs(vim.api.nvim_list_tabpages()) do
        for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tp)) do
          if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
            total_real = total_real + 1
          end
        end
      end
      if total_real <= 1 then
        return
      end
      local last_cmd = vim.trim(vim.fn.histget(":", -1) or "")
      if last_cmd:find("!", 1, true) or last_cmd:match("^wq") or last_cmd:match("^x") or last_cmd:match("^exit") or last_cmd:match("^qa") then
        return
      end
      -- Abort the raw `:q` via a transient split (closed immediately by `:q`) and present
      -- aVim's centered floating confirmation card cleanly instead of blocking cmdline confirm().
      pcall(vim.cmd, "split")
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(cur_win) and vim.api.nvim_buf_is_valid(cur_buf) and vim.bo[cur_buf].modified then
          pcall(vim.api.nvim_set_current_win, cur_win)
          M.smart_close()
        end
      end)
    end,
    desc = "Prompt immediately on :q for unsaved files even when sidebars or other splits exist",
  })
end

return M
