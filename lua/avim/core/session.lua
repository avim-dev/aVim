-- Lightweight native Neovim session persistence stored in stdpath("state")/avim/sessions/.
-- Auto-saves open real project files/splits on exit (zero external plugins, zero repo pollution)
-- and restores cleanly via `<leader>qr` (current project), `<leader>ql` (last session), or `<leader>qd` (skip save).

local board = require("avim.ui.board")
local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local save_disabled = false
local wired = false

local SESSION_OPTS = "buffers,curdir,folds,tabpages,winsize"

local function sessions_dir_readonly()
  return platform.state_dir_path() .. "/sessions"
end

local function sessions_dir()
  local dir = platform.state_dir() .. "/sessions"
  vim.fn.mkdir(dir, "p")
  return dir
end

local function latest_meta_path(readonly)
  return (readonly and sessions_dir_readonly() or sessions_dir()) .. "/latest.json"
end

local function is_real_file_buf(buf)
  if not (buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted) then
    return false
  end
  if vim.bo[buf].buftype ~= "" or vim.b[buf].avim_bottom_term or vim.b[buf].avim_scratch then
    return false
  end
  local ft = vim.bo[buf].filetype
  if ft == "avim-dashboard" or ft == "avim-help" or ft == "avim-settings" or board.is_sidebar_ft(ft) then
    return false
  end
  local ag = package.loaded["avim.agent"]
  if type(ag) == "table" and type(ag.is_agent_buf) == "function" and ag.is_agent_buf(buf) then
    return false
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.fn.isdirectory(name) == 1 then
    return false
  end
  return vim.fn.filereadable(name) == 1 or vim.bo[buf].modified
end

---Return the deterministic session file path for `root` (read-only, never creates directories).
---@param root? string
---@return string
function M.session_path(root)
  local r = platform.normalize(root or project.root())
  local hash = vim.fn.sha256(platform.path_key(r)):sub(1, 16)
  return sessions_dir_readonly() .. "/" .. hash .. ".vim"
end

---Return whether at least one real editable file buffer is currently open.
---@return boolean
function M.has_real_files()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if is_real_file_buf(b) then
      return true
    end
  end
  return false
end

---Return metadata for the most recently saved session across projects (or nil).
---@return { root: string, file: string, saved_at: integer }|nil
function M.latest_meta()
  local path = latest_meta_path(true)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  local ok_r, lines = pcall(vim.fn.readfile, path)
  if not ok_r or not lines or #lines == 0 then
    return nil
  end
  local ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok_j and type(data) == "table" and type(data.file) == "string" and vim.fn.filereadable(data.file) == 1 then
    return data
  end
  return nil
end

local function strip_transient_for_exit()
  local prev_ei = vim.o.eventignore
  vim.o.eventignore = "all"
  pcall(function()
    local exp = package.loaded["avim.explorer"]
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
      if type(exp) == "table" and type(exp.close_in_tab) == "function" then
        pcall(exp.close_in_tab, tab)
      end
      local wins = vim.api.nvim_tabpage_list_wins(tab)
      for _, w in ipairs(wins) do
        if vim.api.nvim_win_is_valid(w) then
          local is_float = vim.api.nvim_win_get_config(w).relative ~= ""
          local b = vim.api.nvim_win_get_buf(w)
          if is_float or (not is_real_file_buf(b) and #vim.api.nvim_tabpage_list_wins(tab) > 1) then
            pcall(vim.api.nvim_win_close, w, true)
          end
        end
      end
    end
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted and not is_real_file_buf(b) then
        pcall(function() vim.bo[b].buflisted = false end)
      end
    end
  end)
  vim.o.eventignore = prev_ei
end

---Save the current project's native Neovim session into stdpath("state")/avim/sessions/.
---@param opts? { root?: string, force?: boolean, for_exit?: boolean }
---@return boolean saved, string|nil path
function M.save(opts)
  opts = opts or {}
  if save_disabled and not opts.force then
    return false, nil
  end
  if not M.has_real_files() then
    return false, nil
  end

  local root = platform.normalize(opts.root or project.root())
  if opts.for_exit then
    strip_transient_for_exit()
  end

  local dir = sessions_dir()
  local hash = vim.fn.sha256(platform.path_key(root)):sub(1, 16)
  local target = dir .. "/" .. hash .. ".vim"

  local prev_ssop = vim.o.sessionoptions
  vim.o.sessionoptions = SESSION_OPTS
  local ok_mk = pcall(vim.cmd, "silent! mksession! " .. vim.fn.fnameescape(target))
  vim.o.sessionoptions = prev_ssop

  if not ok_mk or vim.fn.filereadable(target) == 0 then
    return false, nil
  end

  local ok_enc, enc = pcall(vim.json.encode, {
    root = root,
    file = target,
    saved_at = os.time(),
  })
  if ok_enc then
    fs.write_file_atomic(latest_meta_path(false), { enc })
  end
  return true, target
end

---Restore the saved session for the current project (or the most recent session when `opts.last == true`).
---@param opts? { root?: string, last?: boolean, silent?: boolean }
---@return boolean restored
function M.restore(opts)
  opts = opts or {}
  local file, label
  if opts.last then
    local meta = M.latest_meta()
    if not meta then
      if not opts.silent then
        vim.notify("aVim: no previous session saved yet", vim.log.levels.INFO)
      end
      return false
    end
    file = meta.file
    label = project.display_name(meta.root or "")
  else
    local root = platform.normalize(opts.root or project.root())
    file = M.session_path(root)
    label = project.display_name(root)
    if vim.fn.filereadable(file) == 0 then
      if not opts.silent then
        vim.notify("aVim: no saved session for " .. label, vim.log.levels.INFO)
      end
      return false
    end
  end

  pcall(vim.cmd, "stopinsert")
  local exp = package.loaded["avim.explorer"]
  if type(exp) == "table" and type(exp.close_in_tab) == "function" then
    pcall(exp.close_in_tab, 0)
  end
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative == "" then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.api.nvim_buf_is_valid(b) and board.is_sidebar_ft(vim.bo[b].filetype) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
        pcall(vim.api.nvim_win_close, w, true)
      end
    end
  end

  local ok_src, err_src = pcall(vim.cmd, "silent! source " .. vim.fn.fnameescape(file))
  if not ok_src then
    vim.notify("aVim: failed to restore session: " .. tostring(err_src), vim.log.levels.ERROR)
    return false
  end

  vim.t[vim.api.nvim_get_current_tabpage()].avim_mode = nil
  pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "AVimModeChanged" })
  local wb = package.loaded["avim.ui.winbar"]
  if type(wb) == "table" and type(wb.sync_all) == "function" then
    wb.sync_all()
  end
  local loong = package.loaded["loong"]
  if type(loong) == "table" and type(loong.refresh_chrome) == "function" then
    vim.schedule(loong.refresh_chrome)
  end
  pcall(vim.cmd, "redrawstatus")

  if not opts.silent then
    vim.notify("aVim: restored session (" .. label .. ")", vim.log.levels.INFO)
  end
  return true
end

---Disable automatic session saving on exit for the current Neovim process.
function M.stop()
  save_disabled = true
  vim.notify("aVim: session will not be saved on exit", vim.log.levels.INFO)
end

---Return whether session auto-saving is currently disabled.
---@return boolean
function M.is_stopped()
  return save_disabled
end

---Reset module state (intended for tests).
function M._reset_for_test()
  save_disabled = false
end

function M.setup()
  if not wired then
    wired = true
    local group = vim.api.nvim_create_augroup("avim_native_session", { clear = true })
    vim.api.nvim_create_autocmd("VimLeavePre", {
      group = group,
      callback = function()
        if #vim.api.nvim_list_uis() > 0 and not save_disabled then
          pcall(M.save, { for_exit = true })
        end
      end,
      desc = "Auto-save current project's real file session on exit",
    })
  end

  vim.api.nvim_create_user_command("AVimSessionRestore", function()
    M.restore({ last = false })
  end, { desc = "Restore saved session for current project" })

  vim.api.nvim_create_user_command("AVimSessionLast", function()
    M.restore({ last = true })
  end, { desc = "Restore most recently saved session" })

  vim.api.nvim_create_user_command("AVimSessionStop", function()
    M.stop()
  end, { desc = "Skip saving session on exit" })

  local actions = require("avim.core.actions")
  actions.map("n", "<leader>qr", "<cmd>AVimSessionRestore<cr>", {
    group = "Editor & System",
    desc = "Restore session",
    label = "Restore session for current project (:AVimSessionRestore)",
    cmd = "AVimSessionRestore",
  })
  actions.map("n", "<leader>ql", "<cmd>AVimSessionLast<cr>", {
    group = "Editor & System",
    desc = "Last session",
    label = "Restore most recent session (:AVimSessionLast)",
    cmd = "AVimSessionLast",
  })
  actions.map("n", "<leader>qd", "<cmd>AVimSessionStop<cr>", {
    group = "Editor & System",
    desc = "Don't save session",
    label = "Don't save session on exit (:AVimSessionStop)",
    cmd = "AVimSessionStop",
  })
end

return M
