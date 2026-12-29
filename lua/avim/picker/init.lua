-- Unified picker adapter for LazyVim-aligned File (`<leader>f*`) & Search (`<leader>s*`) workflows.
-- Delegates to `mini.pick` when installed, falling back cleanly to native Neovim pickers offline.

local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local function get_mini_pick()
  local ok, pick = pcall(require, "mini.pick")
  if ok and type(pick.builtin) == "table" then
    return pick
  end
  return nil
end

---Shared helper: fuzzy-pick from a list of `{ text = string, ... }` items via mini.pick or vim.ui.select.
---@param name string
---@param items table[]
---@param on_choose fun(item: table)
local function pick_list(name, items, on_choose)
  if #items == 0 then
    vim.notify("aVim picker: no " .. name:lower() .. " found", vim.log.levels.INFO)
    return
  end
  local pick = get_mini_pick()
  if pick and type(pick.start) == "function" then
    pick.start({
      source = {
        name = name,
        items = items,
        choose = function(item)
          if item then
            vim.schedule(function()
              on_choose(item)
            end)
          end
        end,
      },
    })
    return
  end
  vim.ui.select(items, {
    prompt = name .. ":",
    format_item = function(item)
      return item.text or tostring(item)
    end,
  }, function(choice)
    if choice then
      on_choose(choice)
    end
  end)
end

---Find and open a file in the project (mini.pick files, or native completion input fallback).
---@param root? string
function M.files(root)
  root = root or project.root()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.files) == "function" then
    pick.builtin.files(nil, { source = { cwd = root } })
    return
  end
  vim.ui.input({ prompt = "Open file: ", completion = "file" }, function(input)
    if input and vim.trim(input) ~= "" then
      local target = vim.trim(input)
      if not target:match("^/") and not target:match("^%a:[/\\]") then
        target = root .. "/" .. target
      end
      fs.open_file(target)
    end
  end)
end

---Find and open a file inside the aVim configuration directory (`<leader>fc`).
function M.config_files()
  M.files(platform.config_root())
end

---Pick from recently opened readable files (`<leader>fr`).
function M.recent()
  local seen = {}
  local items = {}
  for _, raw in ipairs(vim.v.oldfiles or {}) do
    if type(raw) == "string" and raw ~= "" and vim.fn.filereadable(raw) == 1 then
      local norm = platform.normalize(raw)
      local key = platform.path_key(norm)
      if not seen[key] then
        seen[key] = true
        items[#items + 1] = {
          text = vim.fn.fnamemodify(norm, ":~"),
          path = norm,
        }
      end
    end
  end
  pick_list("Recent Files", items, function(item)
    fs.open_file(item.path)
  end)
end

---Search text across the project (mini.pick grep_live, or native :vimgrep Quickfix fallback).
---@param root? string
function M.grep(root)
  root = root or project.root()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.grep_live) == "function" then
    pick.builtin.grep_live(nil, { source = { cwd = root } })
    return
  end
  vim.ui.input({ prompt = "Grep pattern: " }, function(pattern)
    if not pattern or vim.trim(pattern) == "" then
      return
    end
    M.grep_pattern(pattern, root)
  end)
end

---Search a fixed pattern across the project (used by `<leader>sw` and fallback grep).
---@param pattern string
---@param root? string
function M.grep_pattern(pattern, root)
  pattern = vim.trim(tostring(pattern or ""))
  if pattern == "" then
    vim.notify("aVim search: no search word under cursor", vim.log.levels.INFO)
    return
  end
  root = root or project.root()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.grep) == "function" then
    pick.builtin.grep({ pattern = pattern }, { source = { cwd = root } })
    return
  end
  local escaped_pat = vim.fn.escape(pattern, "/\\")
  local escaped_root = vim.fn.escape(platform.normalize(root), " \t\n*?[{`$\\%#'\"|!<")
  local ok, err = pcall(vim.cmd, ("silent vimgrep /\\V%s/j %s/**"):format(escaped_pat, escaped_root))
  if not ok then
    local msg = tostring(err)
    if msg:find("E480", 1, true) then
      vim.notify(("aVim grep: no matches for '%s'"):format(pattern), vim.log.levels.INFO)
    else
      vim.notify("aVim grep failed: " .. msg, vim.log.levels.WARN)
    end
    return
  end
  vim.cmd("copen")
end

---Search word under cursor (Normal) or active visual selection (`<leader>sw`).
function M.grep_word()
  local mode = vim.fn.mode()
  local query
  if mode == "v" or mode == "V" or mode == "\22" then
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(esc, "nx", false)
    query = vim.trim(table.concat(region, " "))
  else
    query = vim.fn.expand("<cword>")
  end
  M.grep_pattern(query)
end

---Search lines in the current buffer (`<leader>sb`).
function M.buffer_lines()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.buf_lines) == "function" then
    pick.builtin.buf_lines({ scope = "current" })
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local items = {}
  for idx, line in ipairs(lines) do
    if line ~= "" then
      items[#items + 1] = { text = ("%4d  %s"):format(idx, line), lnum = idx }
    end
  end
  pick_list("Buffer Lines", items, function(item)
    pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, 0 })
    pcall(vim.cmd, "normal! zz")
  end)
end

---Search Neovim help tags (`<leader>sh`).
function M.help()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.help) == "function" then
    pick.builtin.help()
    return
  end
  vim.ui.input({ prompt = "Help topic: ", completion = "help" }, function(topic)
    if topic and vim.trim(topic) ~= "" then
      pcall(vim.cmd.help, vim.trim(topic))
    end
  end)
end

---Search active keymaps (`<leader>sk`).
function M.keymaps()
  local items = {}
  local seen = {}
  for _, m in ipairs({ "n", "i", "v", "x", "t" }) do
    for _, km in ipairs(vim.api.nvim_get_keymap(m)) do
      local lhs = km.lhs or ""
      local desc = km.desc or km.rhs or "<lua>"
      local dedup = m .. "::" .. lhs
      if lhs ~= "" and not seen[dedup] then
        seen[dedup] = true
        items[#items + 1] = {
          text = ("[%s] %-18s  %s"):format(m, lhs, tostring(desc)),
          lhs = lhs,
          mode = m,
        }
      end
    end
  end
  table.sort(items, function(a, b) return a.text < b.text end)
  pick_list("Keymaps", items, function(item)
    vim.notify(item.text, vim.log.levels.INFO)
  end)
end

---Search and re-run Ex command history (`<leader>:` / `<leader>sc`).
function M.command_history()
  local items = {}
  local seen = {}
  local count = vim.fn.histnr(":")
  for i = count, math.max(1, count - 200), -1 do
    local entry = vim.trim(vim.fn.histget(":", i) or "")
    if entry ~= "" and not seen[entry] then
      seen[entry] = true
      items[#items + 1] = { text = ":" .. entry, cmd = entry }
    end
  end
  pick_list("Command History", items, function(item)
    local ok, err = pcall(vim.cmd, item.cmd)
    if not ok then
      vim.notify("aVim: command failed: " .. tostring(err), vim.log.levels.ERROR)
    end
  end)
end

---Search and run available Ex user commands (`<leader>sC`).
function M.commands()
  local items = {}
  for name, def in pairs(vim.api.nvim_get_commands({ builtin = false })) do
    local desc = (type(def) == "table" and type(def.definition) == "string") and def.definition or ""
    items[#items + 1] = {
      text = desc ~= "" and (":%-26s  %s"):format(name, desc) or (":" .. name),
      name = name,
    }
  end
  table.sort(items, function(a, b) return a.name < b.name end)
  pick_list("Commands", items, function(item)
    vim.api.nvim_feedkeys(":" .. item.name .. " ", "n", false)
  end)
end

---Search document (`bufnr = 0`) or workspace (`bufnr = nil`) diagnostics (`<leader>sd` / `<leader>sD`).
---@param bufnr? integer
function M.diagnostics(bufnr)
  local diags = vim.diagnostic.get(bufnr)
  local sev_labels = {
    [vim.diagnostic.severity.ERROR] = "E",
    [vim.diagnostic.severity.WARN] = "W",
    [vim.diagnostic.severity.INFO] = "I",
    [vim.diagnostic.severity.HINT] = "H",
  }
  local items = {}
  for _, d in ipairs(diags) do
    local bname = vim.api.nvim_buf_is_valid(d.bufnr) and vim.api.nvim_buf_get_name(d.bufnr) or ""
    local rel = bname ~= "" and vim.fn.fnamemodify(bname, ":~:.") or ("buf#" .. tostring(d.bufnr))
    local msg = tostring(d.message or ""):gsub("%s+", " ")
    items[#items + 1] = {
      text = ("[%s] %s:%d  %s"):format(sev_labels[d.severity] or "?", rel, (d.lnum or 0) + 1, msg),
      bufnr = d.bufnr,
      lnum = (d.lnum or 0) + 1,
      col = d.col or 0,
    }
  end
  pick_list(bufnr and "Document Diagnostics" or "Workspace Diagnostics", items, function(item)
    if vim.api.nvim_buf_is_valid(item.bufnr) then
      vim.api.nvim_set_current_buf(item.bufnr)
      pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, item.col })
      pcall(vim.cmd, "normal! zz")
    end
  end)
end

---Search highlight groups (`<leader>sH`).
function M.highlights()
  local items = {}
  for _, name in ipairs(vim.fn.getcompletion("", "highlight")) do
    items[#items + 1] = { text = name, name = name }
  end
  pick_list("Highlights", items, function(item)
    local hl = vim.api.nvim_get_hl(0, { name = item.name })
    vim.notify(item.name .. " = " .. vim.inspect(hl), vim.log.levels.INFO)
  end)
end

---Resume the last `mini.pick` picker (`<leader>sR`).
function M.resume()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.resume) == "function" then
    local ok = pcall(pick.builtin.resume)
    if ok then
      return
    end
  end
  vim.notify("aVim picker: nothing to resume yet", vim.log.levels.INFO)
end

---Switch between open listed buffers (mini.pick buffers, or native vim.ui.select fallback).
function M.buffers()
  local pick = get_mini_pick()
  if pick and type(pick.builtin.buffers) == "function" then
    pick.builtin.buffers()
    return
  end
  local items = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      local name = vim.api.nvim_buf_get_name(b)
      items[#items + 1] = {
        bufnr = b,
        text = (name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]") .. (vim.bo[b].modified and " [+]" or ""),
      }
    end
  end
  pick_list("Buffers", items, function(choice)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      vim.api.nvim_set_current_buf(choice.bufnr)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimFiles", function() M.files() end, { desc = "Find and open file in project" })
  vim.api.nvim_create_user_command("AVimRecent", function() M.recent() end, { desc = "Find recently opened files" })
  vim.api.nvim_create_user_command("AVimConfigFiles", function() M.config_files() end, { desc = "Find files in aVim config" })
  vim.api.nvim_create_user_command("AVimGrep", function() M.grep() end, { desc = "Search text across project" })
  vim.api.nvim_create_user_command("AVimGrepWord", function() M.grep_word() end, { desc = "Search word under cursor across project" })
  vim.api.nvim_create_user_command("AVimBuffers", function() M.buffers() end, { desc = "Switch open buffer" })
  vim.api.nvim_create_user_command("AVimBufferLines", function() M.buffer_lines() end, { desc = "Search lines in current buffer" })
  vim.api.nvim_create_user_command("AVimHelpTags", function() M.help() end, { desc = "Search Neovim help pages" })
  vim.api.nvim_create_user_command("AVimKeymaps", function() M.keymaps() end, { desc = "Search active keymaps" })
  vim.api.nvim_create_user_command("AVimCommandHistory", function() M.command_history() end, { desc = "Search Ex command history" })
  vim.api.nvim_create_user_command("AVimCommands", function() M.commands() end, { desc = "Search user Ex commands" })
  vim.api.nvim_create_user_command("AVimDiagnostics", function(cmd_opts)
    M.diagnostics(cmd_opts.bang and nil or 0)
  end, { bang = true, desc = "Search buffer (! = workspace) diagnostics" })
  vim.api.nvim_create_user_command("AVimHighlights", function() M.highlights() end, { desc = "Search highlight groups" })

  local actions = require("avim.core.actions")
  local map_default = require("avim.core.keymaps").map_default

  -- Top-level quick shortcut (LazyVim standard)
  actions.map("n", "<leader><space>", "<cmd>AVimFiles<cr>", { group = "Editor & System", module = "picker", desc = "Find files", label = "Find files in project (<leader><space> / <leader>ff)", cmd = "AVimFiles" })

  -- Files (<leader>f*, streamlined to core mainstream ops)
  actions.map("n", "<leader>ff", "<cmd>AVimFiles<cr>", { group = "Editor & System", module = "picker", desc = "Find files", label = "Find files (:AVimFiles)", cmd = "AVimFiles" })
  actions.map("n", "<leader>fr", "<cmd>AVimRecent<cr>", { group = "Editor & System", module = "picker", desc = "Recent files", label = "Recent files (:AVimRecent)", cmd = "AVimRecent" })
  actions.map("n", "<leader>fn", "<cmd>enew<cr>", { group = "Editor & System", module = "picker", desc = "New file", label = "New empty file (:enew)", cmd = "enew" })
  actions.map("n", "<leader>fb", "<cmd>AVimBuffers<cr>", { group = "Editor & System", module = "picker", desc = "Switch buffer", label = "Switch open buffer (:AVimBuffers)", cmd = "AVimBuffers" })

  -- Search (<leader>s*, streamlined to core mainstream ops)
  actions.map("n", "<leader>sg", "<cmd>AVimGrep<cr>", { group = "Editor & System", module = "picker", desc = "Grep project", label = "Grep text across project (:AVimGrep)", cmd = "AVimGrep" })
  actions.map("n", "<leader>sw", M.grep_word, { group = "Editor & System", module = "picker", desc = "Search word", label = "Search word or selection (:AVimGrepWord)", cmd = "AVimGrepWord" })
  map_default("x", "<leader>sw", M.grep_word, { desc = "Search selection" })
  actions.map("n", "<leader>sb", "<cmd>AVimBufferLines<cr>", { group = "Editor & System", module = "picker", desc = "Buffer lines", label = "Search lines in current buffer (:AVimBufferLines)", cmd = "AVimBufferLines" })
  actions.map("n", "<leader>sh", "<cmd>AVimHelpTags<cr>", { group = "Editor & System", module = "picker", desc = "Help pages", label = "Search Neovim help (:AVimHelpTags)", cmd = "AVimHelpTags" })
  actions.map("n", "<leader>sk", "<cmd>AVimKeymaps<cr>", { group = "Editor & System", module = "picker", desc = "Keymaps", label = "Search active keymaps (:AVimKeymaps)", cmd = "AVimKeymaps" })
  actions.map("n", "<leader>sd", "<cmd>AVimDiagnostics<cr>", { group = "Diagnostics", module = "picker", desc = "Diagnostics", label = "Search diagnostics (:AVimDiagnostics)", cmd = "AVimDiagnostics" })

  -- Keep secondary picker Ex commands searchable in aVim Menu without cluttering <leader>f / <leader>s
  actions.register_many({
    { group = "Editor & System", module = "picker", key = ":AVimConfigFiles", label = "Find files in aVim config (:AVimConfigFiles)", cmd = "AVimConfigFiles" },
    { group = "Editor & System", module = "picker", key = ":AVimCommandHistory", label = "Search Ex command history (:AVimCommandHistory)", cmd = "AVimCommandHistory" },
    { group = "Editor & System", module = "picker", key = ":AVimCommands", label = "Search user Ex commands (:AVimCommands)", cmd = "AVimCommands" },
    { group = "Settings", module = "picker", key = ":AVimHighlights", label = "Search highlight groups (:AVimHighlights)", cmd = "AVimHighlights" },
  })
end

return M
