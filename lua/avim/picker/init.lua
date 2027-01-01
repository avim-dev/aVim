-- Thin picker adapter for LazyVim-aligned Quick Open (`<leader><space>`), File (`<leader>f*`),
-- and Search (`<leader>s*`) workflows. Backed by `folke/snacks.nvim` (`snacks.picker`),
-- with lightweight native Neovim fallbacks when offline or headless.

local fs = require("avim.core.fs")
local icons = require("avim.ui.icons")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local function get_snacks_picker()
  local ok, snacks = pcall(require, "snacks")
  if ok and type(snacks) == "table" and type(snacks.picker) == "table" then
    return snacks.picker
  end
  return nil
end

local function select_fallback(prompt, items, format_fn, on_choose)
  if #items == 0 then
    vim.notify("aVim picker: no " .. prompt:lower() .. " found", vim.log.levels.INFO)
    return nil
  end
  vim.ui.select(items, {
    prompt = prompt .. ":",
    format_item = format_fn,
  }, function(choice)
    if choice and type(on_choose) == "function" then
      on_choose(choice)
    end
  end)
  return true
end

---Build pinned quick-launch entries for installed CLI Agents and defined Workflows.
---@param root? string
---@return table[]
function M.quick_items(root)
  root = platform.normalize(root or project.root())
  local items = {}
  local agent_icon = icons.get("agent")
  local wf_icon = icons.get("workflow")

  local ok_ad, agent_dock = pcall(require, "avim.ui.agent_dock")
  if ok_ad and type(agent_dock) == "table" and type(agent_dock.scan) == "function" then
    local scan = agent_dock.scan()
    for _, entry in ipairs(scan.installed or {}) do
      local tags = {}
      if entry.running then
        tags[#tags + 1] = "running"
      end
      if entry.is_default then
        tags[#tags + 1] = "Main"
      end
      local suffix = #tags > 0 and (" · " .. table.concat(tags, " · ")) or ""
      local detail = entry.id .. suffix
      local brand_hl = entry.hl or "AVimStatusAgent"
      items[#items + 1] = {
        kind = "agent",
        id = entry.id,
        entry = entry,
        icon = agent_icon,
        icon_hl = brand_hl,
        label = entry.name,
        detail = detail,
        badge = "Agent",
        badge_hl = brand_hl,
        text = ("%s %s (%s)%s"):format(agent_icon, entry.name, entry.id, suffix),
        preview = {
          text = table.concat({
            "CLI Agent:  " .. entry.name .. " (" .. entry.id .. ")",
            "Vendor:     " .. tostring(entry.vendor or "CLI"),
            "Status:     " .. (entry.running and "Running" or "Installed · Ready"),
            "Role:       " .. (entry.is_default and "Main (Default)" or "Available"),
            "Workspace:  " .. root,
            "",
            "Press <Enter> to launch Agent",
          }, "\n"),
          ft = "markdown",
        },
        run = function(action)
          local is_dash = vim.bo.filetype == "avim-dashboard"
          if is_dash and action ~= "split" and action ~= "tab" then
            local ok_ab, ab = pcall(require, "agent-buffer")
            if ok_ab and type(ab.open) == "function" then
              if not entry.configured and type(ab.ensure_profile) == "function" then
                ab.ensure_profile(entry.id, { cmd = { entry.spawn_cmd or entry.id } })
              end
              local bufnr = ab.open(entry.id, { smods = {}, cwd = root })
              if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
                require("avim.agent").mark_focused(bufnr)
              end
              return
            end
          end
          local open_mode = action == "tab" and "tab" or (action == "split" and "hsplit" or "vsplit")
          agent_dock.launch(entry, { mode = open_mode })
        end,
      }
    end
  end

  local ok_wd, workflow_dock = pcall(require, "avim.ui.workflow_dock")
  if ok_wd and type(workflow_dock) == "table" and type(workflow_dock.entries) == "function" then
    for _, entry in ipairs(workflow_dock.entries()) do
      local badge = entry.mode_badge or entry.mode or "solo"
      local status = entry.running and " · running" or ""
      local detail = ("%s · %s%s"):format(badge, entry.cli or "auto", status)
      local is_user = entry.builtin == false
      local wf_hl = is_user and "AVimBrandCyan" or "AVimStatusWorkflow"
      items[#items + 1] = {
        kind = "workflow",
        id = entry.id,
        entry = entry,
        icon = wf_icon,
        icon_hl = wf_hl,
        label = entry.name,
        detail = detail,
        badge = is_user and "User WF" or "Workflow",
        badge_hl = wf_hl,
        text = ("%s %s · %s (%s)%s"):format(wf_icon, entry.name, badge, entry.cli or "auto", status),
        preview = {
          text = table.concat({
            "Workflow:  " .. entry.name .. (is_user and " (User Workflow)" or " (Built-in)"),
            "Mode:      " .. tostring(entry.mode or "simple") .. " (" .. tostring(badge) .. ")",
            "CLI:       " .. tostring(entry.cli or "auto"),
            "Status:    " .. (entry.running and "Running" or "Ready"),
            "Summary:   " .. tostring(entry.idle_hint or "-"),
            "",
            "Press <Enter> to launch Workflow",
          }, "\n"),
          ft = "markdown",
        },
        run = function()
          local ok_wf, wf_mod = pcall(require, "avim.workflow")
          if ok_wf and type(wf_mod.open_workflow) == "function" then
            wf_mod.open_workflow(entry.workflow or entry.id, {
              root = root,
              mode = entry.supports_mode and entry.mode or nil,
              policy = entry.supports_policy and (entry.policy or entry.mode) or nil,
            })
          end
        end,
      }
    end
  end

  return items
end

---Quick Open (`<leader><space>` / `:AVimQuickOpen`): centered 3-pane `snacks.picker`
---pinning installed Agents and defined Workflows at the top of fuzzy project file search.
---@param root? string
function M.quick_open(root)
  root = platform.normalize(root or project.root())
  local pinned = M.quick_items(root)
  local sp = get_snacks_picker()
  if sp then
    return sp({
      title = "Quick Open",
      cwd = root,
      hidden = true,
      multi = {
        {
          finder = function()
            return pinned
          end,
        },
        { source = "files", cwd = root, hidden = true },
      },
      format = function(item, picker)
        if item.kind == "agent" or item.kind == "workflow" then
          return {
            { (item.icon or " ") .. " ", item.icon_hl or "AVimTitle" },
            { item.label or item.text, "AVimLabel" },
            { "  " .. (item.detail or ""), "AVimMuted" },
          }
        end
        return require("snacks.picker.format").file(item, picker)
      end,
      preview = function(ctx)
        if ctx.item and (ctx.item.kind == "agent" or ctx.item.kind == "workflow") then
          return require("snacks.picker.preview").preview(ctx)
        end
        return require("snacks.picker.preview").file(ctx)
      end,
      confirm = function(picker, item, action)
        if not item then
          return
        end
        if type(item.run) == "function" then
          picker:close()
          local mode = action and action.name or nil
          vim.schedule(function()
            item.run(mode)
          end)
          return
        end
        require("snacks.picker.actions").jump(picker, item, action)
      end,
    })
  end

  return select_fallback("Quick Open", pinned, function(it) return it.text end, function(it)
    if type(it.run) == "function" then
      it.run()
    end
  end)
end

---Find and open a file in the project (`<leader>ff` / `:AVimFiles`).
---@param root? string
function M.files(root)
  root = platform.normalize(root or project.root())
  local sp = get_snacks_picker()
  if sp and type(sp.files) == "function" then
    return sp.files({ cwd = root, hidden = true })
  end
  vim.ui.input({ prompt = "Open file: ", default = root .. "/", completion = "file" }, function(path)
    if type(path) == "string" and vim.trim(path) ~= "" then
      fs.open_file(vim.trim(path))
    end
  end)
end

---Find and open a file inside the aVim configuration directory (`:AVimConfigFiles`).
function M.config_files()
  return M.files(platform.config_root())
end

---Pick from recently opened readable files (`<leader>fr`).
function M.recent()
  local sp = get_snacks_picker()
  if sp and type(sp.recent) == "function" then
    return sp.recent()
  end
  local items = {}
  for _, raw in ipairs(vim.v.oldfiles or {}) do
    if type(raw) == "string" and raw ~= "" and vim.fn.filereadable(raw) == 1 then
      items[#items + 1] = platform.normalize(raw)
    end
  end
  return select_fallback("Recent Files", items, function(p) return vim.fn.fnamemodify(p, ":~") end, function(p)
    fs.open_file(p)
  end)
end

---Search text across the project (`<leader>sg` / `:AVimGrep`).
---@param root? string
---@param initial_query? string
---@param opts? { fixed?: boolean }
function M.grep(root, initial_query, opts)
  opts = opts or {}
  root = platform.normalize(root or project.root())
  local sp = get_snacks_picker()
  if sp and type(sp.grep) == "function" then
    return sp.grep({
      cwd = root,
      search = initial_query,
      args = opts.fixed and { "--fixed-strings" } or nil,
    })
  end
  if type(initial_query) == "string" and vim.trim(initial_query) ~= "" then
    return M.grep_pattern(initial_query, root)
  end
  vim.ui.input({ prompt = "Grep pattern: " }, function(pattern)
    if not pattern or vim.trim(pattern) == "" then
      return
    end
    M.grep_pattern(pattern, root)
  end)
end

---Search a fixed pattern across the project (used by `<leader>sw` and offline grep fallback).
---@param pattern string
---@param root? string
function M.grep_pattern(pattern, root)
  pattern = vim.trim(tostring(pattern or ""))
  if pattern == "" then
    vim.notify("aVim search: no search word under cursor", vim.log.levels.INFO)
    return
  end
  root = platform.normalize(root or project.root())
  local sp = get_snacks_picker()
  if sp and type(sp.grep) == "function" then
    return sp.grep({ cwd = root, search = pattern, args = { "--fixed-strings" } })
  end
  local escaped_pat = vim.fn.escape(pattern, "/\\")
  local escaped_root = vim.fn.escape(root, " \t\n*?[{`$\\%#'\"|!<")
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
  local sp = get_snacks_picker()
  if sp and type(sp.grep_word) == "function" then
    return sp.grep_word({ cwd = project.root() })
  end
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
  local sp = get_snacks_picker()
  if sp and type(sp.lines) == "function" then
    return sp.lines()
  end
  local items = {}
  for idx, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if vim.trim(line) ~= "" then
      items[#items + 1] = { lnum = idx, text = ("%4d  %s"):format(idx, vim.trim(line)) }
    end
  end
  return select_fallback("Buffer Lines", items, function(it) return it.text end, function(it)
    pcall(vim.api.nvim_win_set_cursor, 0, { it.lnum, 0 })
    pcall(vim.cmd, "normal! zz")
  end)
end

---Search Neovim help tags (`<leader>sh`).
function M.help()
  local sp = get_snacks_picker()
  if sp and type(sp.help) == "function" then
    return sp.help()
  end
  vim.ui.input({ prompt = "Help topic: ", completion = "help" }, function(topic)
    if topic and vim.trim(topic) ~= "" then
      pcall(vim.cmd.help, vim.trim(topic))
    end
  end)
end

---Search active keymaps (`<leader>sk`).
function M.keymaps()
  local sp = get_snacks_picker()
  if sp and type(sp.keymaps) == "function" then
    return sp.keymaps()
  end
  local items = {}
  for _, m in ipairs({ "n", "i", "v", "x", "t" }) do
    for _, km in ipairs(vim.api.nvim_get_keymap(m)) do
      if km.lhs and km.lhs ~= "" then
        items[#items + 1] = ("[%s] %-18s  %s"):format(m, km.lhs, tostring(km.desc or km.rhs or "<lua>"))
      end
    end
  end
  table.sort(items)
  return select_fallback("Keymaps", items, function(s) return s end, function(s)
    vim.notify(s, vim.log.levels.INFO)
  end)
end

---Search and re-run Ex command history (`:AVimCommandHistory`).
function M.command_history()
  local sp = get_snacks_picker()
  if sp and type(sp.command_history) == "function" then
    return sp.command_history()
  end
  local items = {}
  for i = vim.fn.histnr(":"), math.max(1, vim.fn.histnr(":") - 100), -1 do
    local entry = vim.trim(vim.fn.histget(":", i) or "")
    if entry ~= "" then
      items[#items + 1] = entry
    end
  end
  return select_fallback("Command History", items, function(s) return ":" .. s end, function(s)
    pcall(vim.cmd, s)
  end)
end

---Search and run available Ex user commands (`:AVimCommands`).
function M.commands()
  local sp = get_snacks_picker()
  if sp and type(sp.commands) == "function" then
    return sp.commands()
  end
  local names = vim.tbl_keys(vim.api.nvim_get_commands({ builtin = false }))
  table.sort(names)
  return select_fallback("Commands", names, function(s) return ":" .. s end, function(s)
    vim.api.nvim_feedkeys(":" .. s .. " ", "n", false)
  end)
end

---Search document (`bufnr = 0`) or workspace (`bufnr = nil`) diagnostics (`<leader>sd`).
---@param bufnr? integer
function M.diagnostics(bufnr)
  local sp = get_snacks_picker()
  if sp then
    if bufnr ~= nil and type(sp.diagnostics_buffer) == "function" then
      return sp.diagnostics_buffer()
    elseif type(sp.diagnostics) == "function" then
      return sp.diagnostics()
    end
  end
  local items = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr)) do
    local bname = vim.api.nvim_buf_is_valid(d.bufnr) and vim.api.nvim_buf_get_name(d.bufnr) or ""
    local rel = bname ~= "" and vim.fn.fnamemodify(bname, ":~:.") or ("buf#" .. tostring(d.bufnr))
    items[#items + 1] = {
      bufnr = d.bufnr,
      lnum = (d.lnum or 0) + 1,
      col = (d.col or 0) + 1,
      text = ("%s:%d  %s"):format(rel, (d.lnum or 0) + 1, tostring(d.message or ""):gsub("%s+", " ")),
    }
  end
  return select_fallback("Diagnostics", items, function(it) return it.text end, function(it)
    if vim.api.nvim_buf_is_valid(it.bufnr) then
      vim.api.nvim_set_current_buf(it.bufnr)
      pcall(vim.api.nvim_win_set_cursor, 0, { it.lnum, math.max(0, it.col - 1) })
    end
  end)
end

---Search highlight groups (`:AVimHighlights`).
function M.highlights()
  local sp = get_snacks_picker()
  if sp and type(sp.highlights) == "function" then
    return sp.highlights()
  end
  local names = vim.fn.getcompletion("", "highlight")
  return select_fallback("Highlights", names, function(s) return s end, function(s)
    vim.notify(s .. " = " .. vim.inspect(vim.api.nvim_get_hl(0, { name = s })), vim.log.levels.INFO)
  end)
end

---Search document LSP symbols (`<leader>ss` / `:AVimSymbols`).
function M.symbols()
  local sp = get_snacks_picker()
  if sp and type(sp.lsp_symbols) == "function" then
    return sp.lsp_symbols()
  end
  local clients = vim.lsp.get_clients({ bufnr = 0 })
  if #clients > 0 then
    pcall(vim.lsp.buf.document_symbol)
    return
  end
  vim.notify("aVim picker: no active LSP server for current buffer", vim.log.levels.INFO)
end

---Resume the last `snacks.picker` session (`<leader>sR` / `:AVimResume`).
function M.resume()
  local sp = get_snacks_picker()
  if sp and type(sp.resume) == "function" then
    return sp.resume()
  end
  vim.notify("aVim picker: nothing to resume yet", vim.log.levels.INFO)
end

---Return whether `buf` is a normal listed file buffer (excluding Agent terminals and utility buffers).
---@param buf? integer
---@return boolean
function M.is_file_buffer(buf)
  if not (type(buf) == "number" and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted) then
    return false
  end
  if vim.bo[buf].buftype ~= "" or vim.b[buf].avim_bottom_term or vim.b[buf].avim_scratch then
    return false
  end
  local ag = package.loaded["avim.agent"]
  if type(ag) == "table" and type(ag.is_agent_buf) == "function" and ag.is_agent_buf(buf) then
    return false
  end
  return true
end

---Switch between open listed file buffers (`<leader>,` / `<leader>fb` / `:AVimBuffers`).
---Excludes Agent terminal buffers so picking files never replaces code panes with Agent terminals
---(`<C-h/j/k/l>` window navigation and `]a`/`[a` Agent cycling remain unaffected).
function M.buffers()
  local sp = get_snacks_picker()
  if sp and type(sp.buffers) == "function" then
    return sp.buffers({
      filter = {
        filter = function(item)
          return M.is_file_buffer(item and item.buf)
        end,
      },
    })
  end
  local items = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if M.is_file_buffer(b) then
      local name = vim.api.nvim_buf_get_name(b)
      items[#items + 1] = {
        bufnr = b,
        text = (name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]") .. (vim.bo[b].modified and " [+]" or ""),
      }
    end
  end
  return select_fallback("Buffers", items, function(it) return it.text end, function(it)
    if vim.api.nvim_buf_is_valid(it.bufnr) then
      vim.api.nvim_set_current_buf(it.bufnr)
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimQuickOpen", function() M.quick_open() end, { desc = "Quick open installed Agents, Workflows, and project files" })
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
  vim.api.nvim_create_user_command("AVimSymbols", function() M.symbols() end, { desc = "Search document LSP symbols" })
  vim.api.nvim_create_user_command("AVimResume", function() M.resume() end, { desc = "Resume last search picker" })
  vim.api.nvim_create_user_command("AVimHighlights", function() M.highlights() end, { desc = "Search highlight groups" })

  local actions = require("avim.core.actions")
  local map_default = require("avim.core.keymaps").map_default

  actions.map("n", "<leader><space>", "<cmd>AVimQuickOpen<cr>", { group = "Editor & System", module = "picker", desc = "Quick open", label = "Quick open: Agents, Workflows & Files (<leader><space>)", cmd = "AVimQuickOpen" })
  actions.map("n", "<leader>/", "<cmd>AVimGrep<cr>", { group = "Editor & System", module = "picker", desc = "Grep", label = "Grep text across project (:AVimGrep)", cmd = "AVimGrep" })
  actions.map("n", "<leader>,", "<cmd>AVimBuffers<cr>", { group = "Editor & System", module = "picker", desc = "Buffers", label = "Switch open buffer (:AVimBuffers)", cmd = "AVimBuffers" })

  actions.map("n", "<leader>ff", "<cmd>AVimFiles<cr>", { group = "Editor & System", module = "picker", desc = "Find", label = "Find files (:AVimFiles)", cmd = "AVimFiles" })
  actions.map("n", "<leader>fr", "<cmd>AVimRecent<cr>", { group = "Editor & System", module = "picker", desc = "Recent", label = "Recent files (:AVimRecent)", cmd = "AVimRecent" })
  actions.map("n", "<leader>fn", "<cmd>enew<cr>", { group = "Editor & System", module = "picker", desc = "New", label = "New empty file (:enew)", cmd = "enew" })
  actions.map("n", "<leader>fb", "<cmd>AVimBuffers<cr>", { group = "Editor & System", module = "picker", desc = "Buffers", label = "Switch open buffer (:AVimBuffers)", cmd = "AVimBuffers" })

  actions.map("n", "<leader>sg", "<cmd>AVimGrep<cr>", { group = "Editor & System", module = "picker", desc = "Grep", label = "Grep text across project (:AVimGrep)", cmd = "AVimGrep" })
  actions.map("n", "<leader>sw", M.grep_word, { group = "Editor & System", module = "picker", desc = "Word", label = "Search word or selection (:AVimGrepWord)", cmd = "AVimGrepWord" })
  map_default("x", "<leader>sw", M.grep_word, { desc = "Selection" })
  actions.map("n", "<leader>sb", "<cmd>AVimBufferLines<cr>", { group = "Editor & System", module = "picker", desc = "Lines", label = "Search lines in current buffer (:AVimBufferLines)", cmd = "AVimBufferLines" })
  actions.map("n", "<leader>ss", "<cmd>AVimSymbols<cr>", { group = "Editor & System", module = "picker", desc = "Symbols", label = "Search document LSP symbols (:AVimSymbols)", cmd = "AVimSymbols" })
  actions.map("n", "<leader>sR", "<cmd>AVimResume<cr>", { group = "Editor & System", module = "picker", desc = "Resume", label = "Resume last search picker (:AVimResume)", cmd = "AVimResume" })
  actions.map("n", "<leader>sh", "<cmd>AVimHelpTags<cr>", { group = "Editor & System", module = "picker", desc = "Help", label = "Search Neovim help (:AVimHelpTags)", cmd = "AVimHelpTags" })
  actions.map("n", "<leader>sk", "<cmd>AVimKeymaps<cr>", { group = "Editor & System", module = "picker", desc = "Keymaps", label = "Search active keymaps (:AVimKeymaps)", cmd = "AVimKeymaps" })
  actions.map("n", "<leader>sd", "<cmd>AVimDiagnostics<cr>", { group = "Diagnostics", module = "picker", desc = "Diagnostics", label = "Search diagnostics (:AVimDiagnostics)", cmd = "AVimDiagnostics" })

  actions.register_many({
    { group = "Editor & System", module = "picker", key = ":AVimConfigFiles", label = "Find files in aVim config (:AVimConfigFiles)", cmd = "AVimConfigFiles" },
    { group = "Editor & System", module = "picker", key = ":AVimCommandHistory", label = "Search Ex command history (:AVimCommandHistory)", cmd = "AVimCommandHistory" },
    { group = "Editor & System", module = "picker", key = ":AVimCommands", label = "Search user Ex commands (:AVimCommands)", cmd = "AVimCommands" },
    { group = "Settings", module = "picker", key = ":AVimHighlights", label = "Search highlight groups (:AVimHighlights)", cmd = "AVimHighlights" },
  })
end

return M
