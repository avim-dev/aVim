-- Unified picker adapter for LazyVim-aligned Quick Open (`<leader><space>`), File (`<leader>f*`),
-- and Search (`<leader>s*`) workflows. Powered by aVim's centered 3-pane floating picker UI
-- (`avim.picker.ui`) with colored Nerd Font / Unicode icons and live syntax-highlighted preview.

local fs = require("avim.core.fs")
local icons = require("avim.ui.icons")
local picker_ui = require("avim.picker.ui")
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

local function open_file_with_action(path, action, lnum, col)
  if type(path) ~= "string" or path == "" then
    return
  end
  if action == "vsplit" then
    vim.cmd("vsplit")
  elseif action == "split" then
    vim.cmd("split")
  elseif action == "tab" then
    vim.cmd("tabnew")
  end
  fs.open_file(path)
  if type(lnum) == "number" and lnum >= 1 then
    pcall(vim.api.nvim_win_set_cursor, 0, { lnum, math.max(0, (col or 1) - 1) })
    pcall(vim.cmd, "normal! zz")
  end
end

local function make_file_item(root, rel)
  local norm_rel = tostring(rel or ""):gsub("\\", "/")
  local fname = vim.fn.fnamemodify(norm_rel, ":t")
  local dir = vim.fn.fnamemodify(norm_rel, ":h")
  if dir == "." then
    dir = ""
  end
  local ic, ic_hl = icons.file_icon(norm_rel)
  return {
    kind = "file",
    icon = ic,
    icon_hl = ic_hl or "AVimLabel",
    label = fname,
    detail = dir,
    rel = norm_rel,
    text = norm_rel,
    search = norm_rel,
    search_layout = "rel",
    path = root .. "/" .. norm_rel,
  }
end

---Shared helper: fuzzy-pick from a list of `{ text = string, ... }` items via the floating picker UI.
---@param name string
---@param items table[]
---@param on_choose fun(item: table, action?: string)
---@param opts? { preview?: boolean }
local function pick_list(name, items, on_choose, opts)
  if #items == 0 then
    vim.notify("aVim picker: no " .. name:lower() .. " found", vim.log.levels.INFO)
    return nil
  end
  opts = opts or {}
  return picker_ui.open({
    title = name,
    items = items,
    preview = opts.preview,
    on_choose = on_choose,
  })
end

local SKIP_DIRS = {
  [".git"] = true,
  node_modules = true,
  [".venv"] = true,
  venv = true,
  target = true,
  dist = true,
  build = true,
}

local function scan_files_lua(root, limit)
  local uv = vim.uv or vim.loop
  local out = {}
  local max_n = limit or 2000
  local function walk(dir, rel_prefix)
    if #out >= max_n then
      return
    end
    local h = uv.fs_scandir(dir)
    if not h then
      return
    end
    while #out < max_n do
      local name, typ = uv.fs_scandir_next(h)
      if not name then
        break
      end
      if not SKIP_DIRS[name] then
        local full = dir .. "/" .. name
        local rel = rel_prefix ~= "" and (rel_prefix .. "/" .. name) or name
        if typ == "directory" or (typ == nil and vim.fn.isdirectory(full) == 1) then
          walk(full, rel)
        else
          out[#out + 1] = rel
        end
      end
    end
  end
  walk(platform.normalize(root), "")
  table.sort(out)
  return out
end

local function list_project_files_async(root, on_done, opts)
  opts = opts or {}
  local show_ignored = opts.show_ignored == true
  local norm_root = platform.normalize(root)
  local cmd = nil
  local rg = platform.resolve_executable("rg")
  if rg then
    cmd = {
      rg,
      "--files",
      "--hidden",
      "--glob",
      "!.git",
      "--glob",
      "!.git/*",
      "--color=never",
      "--no-messages",
    }
    if show_ignored then
      cmd[#cmd + 1] = "--no-ignore"
      for _, skip in ipairs({ "node_modules", ".venv", "venv", "target", "dist", "build", "__pycache__" }) do
        cmd[#cmd + 1] = "--glob"
        cmd[#cmd + 1] = "!" .. skip
        cmd[#cmd + 1] = "--glob"
        cmd[#cmd + 1] = "!" .. skip .. "/*"
      end
    end
  else
    local fd = platform.resolve_executable("fd")
    if fd then
      cmd = { fd, "--type", "f", "--hidden", "--exclude", ".git", "--color=never" }
      if show_ignored then
        cmd[#cmd + 1] = "--no-ignore"
        for _, skip in ipairs({ "node_modules", ".venv", "venv", "target", "dist", "build", "__pycache__" }) do
          cmd[#cmd + 1] = "--exclude"
          cmd[#cmd + 1] = skip
        end
      end
    else
      local git = platform.resolve_executable("git")
      local is_git = vim.fn.isdirectory(norm_root .. "/.git") == 1 or vim.fn.filereadable(norm_root .. "/.git") == 1
      if git and is_git and not show_ignored then
        cmd = { git, "-C", norm_root, "-c", "core.quotepath=false", "ls-files", "--cached", "--others", "--exclude-standard" }
      end
    end
  end

  if not cmd then
    vim.schedule(function()
      on_done(scan_files_lua(norm_root, 10000))
    end)
    return nil
  end

  local ok_sys, proc = pcall(vim.system, cmd, { cwd = norm_root, text = true, timeout = 12000 }, function(res)
    local files = {}
    -- Accept non-empty stdout even when exit code is 2 (e.g. rg skips an unreadable junction/symlink)
    if res and type(res.stdout) == "string" and res.stdout ~= "" then
      for _, line in ipairs(vim.split(res.stdout:gsub("\r\n", "\n"), "\n", { plain = true, trimempty = true })) do
        local norm = line:gsub("\\", "/"):gsub("^%./", "")
        if norm ~= "" then
          files[#files + 1] = norm
        end
      end
    end
    table.sort(files)
    vim.schedule(function()
      if #files == 0 then
        files = scan_files_lua(norm_root, 10000)
      end
      on_done(files)
    end)
  end)
  if not ok_sys then
    vim.schedule(function()
      on_done(scan_files_lua(norm_root, 10000))
    end)
    return nil
  end
  return proc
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
        search = entry.name .. " " .. detail .. " agent " .. tostring(entry.vendor or ""),
        text = ("%s %s (%s)%s"):format(agent_icon, entry.name, entry.id, suffix),
        preview_card = {
          title = entry.name,
          subtitle = "CLI Coding Agent · " .. tostring(entry.vendor or "CLI"),
          fields = {
            { key = "Profile", value = entry.id, hl = brand_hl },
            { key = "Status", value = entry.running and "Running" or "Installed · Ready", hl = entry.running and "AVimBadgeActive" or "AVimLabel" },
            { key = "Role", value = entry.is_default and "Main (Default)" or "Available", hl = entry.is_default and "AVimKey" or "AVimMuted" },
            { key = "Workspace", value = root, hl = "AVimMuted" },
          },
          footer = "↵  Press Enter to launch Agent",
        },
        preview_lines = {
          "CLI Agent: " .. entry.name .. " (" .. entry.id .. ")",
          "Vendor:    " .. tostring(entry.vendor or "-"),
          "Status:    " .. (entry.running and "running" or "installed · ready"),
          "Action:    Press <Enter> to open Agent",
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
          local open_mode = action == "tab" and "tab" or (action == "split" and "split" or "vsplit")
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
        search = entry.name .. " " .. detail .. " workflow " .. tostring(entry.workflow or ""),
        text = ("%s %s · %s (%s)%s"):format(wf_icon, entry.name, badge, entry.cli or "auto", status),
        preview_card = {
          title = entry.name,
          subtitle = is_user and "Declarative User Workflow" or "Built-in Engineering Workflow",
          fields = {
            { key = "Workflow", value = tostring(entry.workflow or entry.id), hl = wf_hl },
            { key = "Mode", value = tostring(entry.mode or "simple") .. " (" .. tostring(badge) .. ")", hl = "AVimLabel" },
            { key = "CLI", value = tostring(entry.cli or "auto"), hl = "AVimKey" },
            { key = "Status", value = entry.running and "Running" or "Ready", hl = entry.running and "AVimBadgeActive" or "AVimMuted" },
            { key = "Summary", value = tostring(entry.idle_hint or "-"), hl = "AVimMuted" },
          },
          footer = "↵  Press Enter to launch Workflow",
        },
        preview_lines = {
          "Workflow: " .. entry.name,
          "Mode:     " .. tostring(entry.mode or "simple") .. " (" .. tostring(badge) .. ")",
          "CLI:      " .. tostring(entry.cli or "auto"),
          "Hint:     " .. tostring(entry.idle_hint or ""),
          "Action:   Press <Enter> to launch Workflow",
        },
        run = function()
          local ok_wf, wf_mod = pcall(require, "avim.workflow")
          if ok_wf and type(wf_mod.open_workflow) == "function" then
            wf_mod.open_workflow(entry.workflow or entry.id, {
              root = root,
              mode = entry.supports_mode and entry.mode or nil,
            })
          end
        end,
      }
    end
  end

  return items
end

---Quick Open (`<leader><space>` / `:AVimQuickOpen`): centered 3-pane floating picker pinning
---installed Agents and defined Workflows at the top of fuzzy project file search.
---@param root? string
---@return table handle
function M.quick_open(root)
  root = platform.normalize(root or project.root())
  local pinned = M.quick_items(root)
  local proc = nil
  local scan_seq = 0

  local function cancel_scan()
    if proc and type(proc.kill) == "function" then
      pcall(proc.kill, proc, 15)
    end
    proc = nil
  end

  local handle
  local function reload_files(show_ignored)
    cancel_scan()
    scan_seq = scan_seq + 1
    local my_seq = scan_seq
    handle.set_items(handle.state.all_items, { loading = true })
    proc = list_project_files_async(root, function(rel_files)
      if my_seq ~= scan_seq or not handle.is_active() then
        return
      end
      proc = nil
      local combined = {}
      for _, p in ipairs(pinned) do
        combined[#combined + 1] = p
      end
      for _, rel in ipairs(rel_files or {}) do
        combined[#combined + 1] = make_file_item(root, rel)
      end
      handle.set_items(combined, { loading = false })
    end, { show_ignored = show_ignored })
  end

  handle = picker_ui.open({
    title = "Quick Open",
    items = pinned,
    loading = true,
    on_toggle_ignored = function(show_ignored)
      reload_files(show_ignored)
    end,
    on_choose = function(item, action)
      if not item then
        return
      end
      if item.kind == "file" and type(item.path) == "string" then
        open_file_with_action(item.path, action)
      elseif type(item.run) == "function" then
        item.run(action)
      end
    end,
    on_close = cancel_scan,
  })

  reload_files(false)
  return handle
end

---Find and open a file in the project (`<leader>ff` / `:AVimFiles`).
---@param root? string
---@return table handle
function M.files(root)
  root = platform.normalize(root or project.root())
  local proc = nil
  local scan_seq = 0

  local function cancel_scan()
    if proc and type(proc.kill) == "function" then
      pcall(proc.kill, proc, 15)
    end
    proc = nil
  end

  local handle
  local function reload_files(show_ignored)
    cancel_scan()
    scan_seq = scan_seq + 1
    local my_seq = scan_seq
    handle.set_items(handle.state.all_items, { loading = true })
    proc = list_project_files_async(root, function(rel_files)
      if my_seq ~= scan_seq or not handle.is_active() then
        return
      end
      proc = nil
      local items = {}
      for _, rel in ipairs(rel_files or {}) do
        items[#items + 1] = make_file_item(root, rel)
      end
      handle.set_items(items, { loading = false })
    end, { show_ignored = show_ignored })
  end

  handle = picker_ui.open({
    title = "Find Files",
    items = {},
    loading = true,
    on_toggle_ignored = function(show_ignored)
      reload_files(show_ignored)
    end,
    on_choose = function(item, action)
      if item and type(item.path) == "string" then
        open_file_with_action(item.path, action)
      end
    end,
    on_close = cancel_scan,
  })

  reload_files(false)
  return handle
end

---Find and open a file inside the aVim configuration directory (`:AVimConfigFiles`).
function M.config_files()
  return M.files(platform.config_root())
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
        local tilde = vim.fn.fnamemodify(norm, ":~")
        local fname = vim.fn.fnamemodify(norm, ":t")
        local dir = vim.fn.fnamemodify(tilde, ":h")
        if dir == "." then
          dir = ""
        end
        local ic, ic_hl = icons.file_icon(norm)
        items[#items + 1] = {
          kind = "file",
          icon = ic,
          icon_hl = ic_hl or "AVimLabel",
          label = fname,
          detail = dir,
          rel = tilde,
          text = tilde,
          search = dir ~= "" and (fname .. " " .. dir) or fname,
          path = norm,
        }
      end
    end
  end
  return pick_list("Recent Files", items, function(item, action)
    open_file_with_action(item.path, action)
  end)
end

local function parse_rg_vimgrep_lines(stdout, root)
  local items = {}
  for _, line in ipairs(vim.split((stdout or ""):gsub("\r\n", "\n"), "\n", { plain = true, trimempty = true })) do
    local rel, lnum_s, col_s, text = line:match("^([^:]+):(%d+):(%d+):(.*)$")
    if rel and lnum_s then
      local norm_rel = rel:gsub("\\", "/")
      local lnum = tonumber(lnum_s) or 1
      local col = tonumber(col_s) or 1
      local fname = vim.fn.fnamemodify(norm_rel, ":t")
      local ic, ic_hl = icons.file_icon(norm_rel)
      local snippet = vim.trim(text or "")
      items[#items + 1] = {
        kind = "grep",
        icon = ic,
        icon_hl = ic_hl or "AVimLabel",
        label = ("%s:%d"):format(fname, lnum),
        detail = snippet,
        rel = norm_rel,
        text = ("%s:%d  %s"):format(norm_rel, lnum, snippet),
        path = root .. "/" .. norm_rel,
        lnum = lnum,
        col = col,
      }
      if #items >= 250 then
        break
      end
    end
  end
  return items
end

---Search text across the project (`<leader>sg` / `:AVimGrep`) with live ripgrep + syntax preview.
---@param root? string
---@param initial_query? string
---@param opts? { fixed?: boolean }
function M.grep(root, initial_query, opts)
  opts = opts or {}
  root = platform.normalize(root or project.root())
  local rg = platform.resolve_executable("rg")
  if rg then
    local active_proc = nil
    local req_seq = 0
    local function cancel_proc()
      if active_proc and type(active_proc.kill) == "function" then
        pcall(active_proc.kill, active_proc, 15)
      end
      active_proc = nil
    end

    local function run_query(q, handle)
      cancel_proc()
      local trimmed = vim.trim(q or "")
      if trimmed == "" then
        handle.set_items({}, { loading = false })
        return
      end
      req_seq = req_seq + 1
      local my_seq = req_seq
      handle.set_items(handle.state.all_items, { loading = true })
      local cmd = {
        rg,
        "--vimgrep",
        "--color=never",
        "--smart-case",
        "--no-messages",
        "--max-count=50",
      }
      if opts.fixed then
        cmd[#cmd + 1] = "--fixed-strings"
      end
      cmd[#cmd + 1] = "--"
      cmd[#cmd + 1] = trimmed
      local ok_sys, proc = pcall(vim.system, cmd, { cwd = root, text = true, timeout = 8000 }, function(res)
        local stdout = (res and type(res.stdout) == "string") and res.stdout or ""
        vim.schedule(function()
          if my_seq ~= req_seq or not handle.is_active() then
            return
          end
          active_proc = nil
          handle.set_items(parse_rg_vimgrep_lines(stdout, root), { loading = false })
        end)
      end)
      if ok_sys then
        active_proc = proc
      else
        handle.set_items({}, { loading = false })
      end
    end

    local handle = picker_ui.open({
      title = "Grep Project",
      items = {},
      live = true,
      query = initial_query or "",
      on_query = run_query,
      on_choose = function(item, action)
        if item and type(item.path) == "string" then
          open_file_with_action(item.path, action, item.lnum, item.col)
        end
      end,
      on_close = cancel_proc,
    })
    if type(initial_query) == "string" and vim.trim(initial_query) ~= "" then
      run_query(initial_query, handle)
    end
    return handle
  end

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
  root = platform.normalize(root or project.root())
  if platform.resolve_executable("rg") then
    return M.grep(root, pattern, { fixed = true })
  end
  local pick = get_mini_pick()
  if pick and type(pick.builtin.grep) == "function" then
    pick.builtin.grep({ pattern = pattern }, { source = { cwd = root } })
    return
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
  local bufnr = vim.api.nvim_get_current_buf()
  local bname = vim.api.nvim_buf_get_name(bufnr)
  local path = (bname ~= "" and vim.fn.filereadable(bname) == 1) and platform.normalize(bname) or nil
  local ic, ic_hl = path and icons.file_icon(path) or icons.get("file"), nil
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local items = {}
  for idx, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if trimmed ~= "" then
      items[#items + 1] = {
        kind = "line",
        icon = ic,
        icon_hl = ic_hl or "AVimMuted",
        label = ("L%-4d"):format(idx),
        detail = trimmed,
        text = ("%4d  %s"):format(idx, trimmed),
        search = trimmed .. " " .. tostring(idx),
        path = path,
        lnum = idx,
      }
    end
  end
  return pick_list("Buffer Lines", items, function(item)
    pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, 0 })
    pcall(vim.cmd, "normal! zz")
  end, { preview = path ~= nil })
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
  local key_ic = icons.get("mode")
  for _, m in ipairs({ "n", "i", "v", "x", "t" }) do
    for _, km in ipairs(vim.api.nvim_get_keymap(m)) do
      local lhs = km.lhs or ""
      local desc = km.desc or km.rhs or "<lua>"
      local dedup = m .. "::" .. lhs
      if lhs ~= "" and not seen[dedup] then
        seen[dedup] = true
        items[#items + 1] = {
          kind = "keymap",
          icon = key_ic,
          icon_hl = "AVimKey",
          label = lhs,
          detail = tostring(desc),
          badge = m,
          badge_hl = "AVimMuted",
          text = ("[%s] %-18s  %s"):format(m, lhs, tostring(desc)),
          search = lhs .. " " .. tostring(desc) .. " " .. m,
          lhs = lhs,
          mode = m,
          preview_card = {
            title = lhs,
            subtitle = "Neovim Keymap",
            fields = {
              { key = "Mode", value = m, hl = "AVimKey" },
              { key = "Desc", value = tostring(desc), hl = "AVimLabel" },
              { key = "RHS", value = tostring(km.rhs or "<Lua callback>"), hl = "AVimMuted" },
            },
          },
        }
      end
    end
  end
  table.sort(items, function(a, b) return a.text < b.text end)
  return pick_list("Keymaps", items, function(item)
    vim.notify(item.text, vim.log.levels.INFO)
  end)
end

---Search and re-run Ex command history (`:AVimCommandHistory`).
function M.command_history()
  local items = {}
  local seen = {}
  local count = vim.fn.histnr(":")
  local ic = icons.get("menu")
  for i = count, math.max(1, count - 200), -1 do
    local entry = vim.trim(vim.fn.histget(":", i) or "")
    if entry ~= "" and not seen[entry] then
      seen[entry] = true
      items[#items + 1] = {
        icon = ic,
        icon_hl = "AVimKey",
        label = ":" .. entry,
        text = ":" .. entry,
        cmd = entry,
      }
    end
  end
  return pick_list("Command History", items, function(item)
    local ok, err = pcall(vim.cmd, item.cmd)
    if not ok then
      vim.notify("aVim: command failed: " .. tostring(err), vim.log.levels.ERROR)
    end
  end, { preview = false })
end

---Search and run available Ex user commands (`:AVimCommands`).
function M.commands()
  local items = {}
  local ic = icons.get("settings")
  for name, def in pairs(vim.api.nvim_get_commands({ builtin = false })) do
    local desc = (type(def) == "table" and type(def.definition) == "string") and def.definition or ""
    items[#items + 1] = {
      icon = ic,
      icon_hl = "AVimKey",
      label = ":" .. name,
      detail = desc,
      text = desc ~= "" and (":%-26s  %s"):format(name, desc) or (":" .. name),
      name = name,
    }
  end
  table.sort(items, function(a, b) return a.name < b.name end)
  return pick_list("Commands", items, function(item)
    vim.api.nvim_feedkeys(":" .. item.name .. " ", "n", false)
  end, { preview = false })
end

---Search document (`bufnr = 0`) or workspace (`bufnr = nil`) diagnostics (`<leader>sd`).
---@param bufnr? integer
function M.diagnostics(bufnr)
  local diags = vim.diagnostic.get(bufnr)
  local sev_meta = {
    [vim.diagnostic.severity.ERROR] = { tag = "E", ic = icons.get("err"), hl = "AVimStatusDiagErr" },
    [vim.diagnostic.severity.WARN] = { tag = "W", ic = icons.get("warn"), hl = "AVimStatusDiagWarn" },
    [vim.diagnostic.severity.INFO] = { tag = "I", ic = icons.get("menu"), hl = "AVimBrandCyan" },
    [vim.diagnostic.severity.HINT] = { tag = "H", ic = icons.get("menu"), hl = "AVimMuted" },
  }
  local items = {}
  for _, d in ipairs(diags) do
    local bname = vim.api.nvim_buf_is_valid(d.bufnr) and vim.api.nvim_buf_get_name(d.bufnr) or ""
    local rel = bname ~= "" and vim.fn.fnamemodify(bname, ":~:.") or ("buf#" .. tostring(d.bufnr))
    local fname = bname ~= "" and vim.fn.fnamemodify(bname, ":t") or rel
    local msg = tostring(d.message or ""):gsub("%s+", " ")
    local sm = sev_meta[d.severity] or { tag = "?", ic = icons.get("warn"), hl = "AVimMuted" }
    local path = (bname ~= "" and vim.fn.filereadable(bname) == 1) and platform.normalize(bname) or nil
    items[#items + 1] = {
      kind = "diagnostic",
      icon = sm.ic,
      icon_hl = sm.hl,
      label = ("%s:%d"):format(fname, (d.lnum or 0) + 1),
      detail = msg,
      badge = sm.tag,
      badge_hl = sm.hl,
      rel = rel,
      text = ("[%s] %s:%d  %s"):format(sm.tag, rel, (d.lnum or 0) + 1, msg),
      bufnr = d.bufnr,
      path = path,
      lnum = (d.lnum or 0) + 1,
      col = (d.col or 0) + 1,
    }
  end
  return pick_list(bufnr and "Document Diagnostics" or "Workspace Diagnostics", items, function(item)
    if vim.api.nvim_buf_is_valid(item.bufnr) then
      vim.api.nvim_set_current_buf(item.bufnr)
      pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, math.max(0, item.col - 1) })
      pcall(vim.cmd, "normal! zz")
    end
  end)
end

---Search highlight groups (`:AVimHighlights`).
function M.highlights()
  local items = {}
  local ic = icons.get("file")
  for _, name in ipairs(vim.fn.getcompletion("", "highlight")) do
    items[#items + 1] = {
      icon = ic,
      icon_hl = name,
      label = name,
      text = name,
      name = name,
    }
  end
  return pick_list("Highlights", items, function(item)
    local hl = vim.api.nvim_get_hl(0, { name = item.name })
    vim.notify(item.name .. " = " .. vim.inspect(hl), vim.log.levels.INFO)
  end, { preview = false })
end

---Resume the last `mini.pick` picker.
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

---Switch between open listed buffers (`<leader>fb` / `:AVimBuffers`).
function M.buffers()
  local cur_buf = vim.api.nvim_get_current_buf()
  local items = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      local name = vim.api.nvim_buf_get_name(b)
      local rel = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]"
      local fname = name ~= "" and vim.fn.fnamemodify(name, ":t") or "[No Name]"
      local dir = name ~= "" and vim.fn.fnamemodify(rel, ":h") or ""
      if dir == "." then
        dir = ""
      end
      local mod = vim.bo[b].modified and " ●" or ""
      local ic, ic_hl = icons.file_icon(name, vim.bo[b].filetype)
      local path = (name ~= "" and vim.fn.filereadable(name) == 1) and platform.normalize(name) or nil
      items[#items + 1] = {
        kind = "buffer",
        bufnr = b,
        icon = ic,
        icon_hl = ic_hl or "AVimLabel",
        label = fname .. mod,
        detail = dir,
        badge = b == cur_buf and "active" or ("#" .. tostring(b)),
        badge_hl = b == cur_buf and "AVimBadgeActive" or "AVimSubtle",
        rel = rel,
        path = path,
        text = rel .. (vim.bo[b].modified and " [+]" or ""),
      }
    end
  end
  return pick_list("Buffers", items, function(choice, action)
    if choice and vim.api.nvim_buf_is_valid(choice.bufnr) then
      if action == "vsplit" then
        vim.cmd("vsplit")
      elseif action == "split" then
        vim.cmd("split")
      elseif action == "tab" then
        vim.cmd("tabnew")
      end
      vim.api.nvim_set_current_buf(choice.bufnr)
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
  vim.api.nvim_create_user_command("AVimHighlights", function() M.highlights() end, { desc = "Search highlight groups" })

  local actions = require("avim.core.actions")
  local map_default = require("avim.core.keymaps").map_default

  -- Top-level quick launcher: pinned Agents & Workflows + fuzzy project files
  actions.map("n", "<leader><space>", "<cmd>AVimQuickOpen<cr>", { group = "Editor & System", module = "picker", desc = "Quick open", label = "Quick open: Agents, Workflows & Files (<leader><space>)", cmd = "AVimQuickOpen" })

  -- Files (<leader>f*)
  actions.map("n", "<leader>ff", "<cmd>AVimFiles<cr>", { group = "Editor & System", module = "picker", desc = "Find", label = "Find files (:AVimFiles)", cmd = "AVimFiles" })
  actions.map("n", "<leader>fr", "<cmd>AVimRecent<cr>", { group = "Editor & System", module = "picker", desc = "Recent", label = "Recent files (:AVimRecent)", cmd = "AVimRecent" })
  actions.map("n", "<leader>fn", "<cmd>enew<cr>", { group = "Editor & System", module = "picker", desc = "New", label = "New empty file (:enew)", cmd = "enew" })
  actions.map("n", "<leader>fb", "<cmd>AVimBuffers<cr>", { group = "Editor & System", module = "picker", desc = "Buffers", label = "Switch open buffer (:AVimBuffers)", cmd = "AVimBuffers" })

  -- Search (<leader>s*)
  actions.map("n", "<leader>sg", "<cmd>AVimGrep<cr>", { group = "Editor & System", module = "picker", desc = "Grep", label = "Grep text across project (:AVimGrep)", cmd = "AVimGrep" })
  actions.map("n", "<leader>sw", M.grep_word, { group = "Editor & System", module = "picker", desc = "Word", label = "Search word or selection (:AVimGrepWord)", cmd = "AVimGrepWord" })
  map_default("x", "<leader>sw", M.grep_word, { desc = "Selection" })
  actions.map("n", "<leader>sb", "<cmd>AVimBufferLines<cr>", { group = "Editor & System", module = "picker", desc = "Lines", label = "Search lines in current buffer (:AVimBufferLines)", cmd = "AVimBufferLines" })
  actions.map("n", "<leader>sh", "<cmd>AVimHelpTags<cr>", { group = "Editor & System", module = "picker", desc = "Help", label = "Search Neovim help (:AVimHelpTags)", cmd = "AVimHelpTags" })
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
