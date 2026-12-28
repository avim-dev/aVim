-- Safe buffer opening, atomic file writes, and local plugin directory scanning for aVim.

local platform = require("avim.core.platform")

local M = {}

---List valid standalone local plugin directory names under `<user_dir>/local/` (containing a `lua/` folder).
---@param udir? string
---@return string[]
function M.list_local_plugin_dirs(udir)
  local local_dir = platform.normalize((udir or platform.user_dir()) .. "/local")
  if vim.fn.isdirectory(local_dir) ~= 1 then
    return {}
  end
  local uv = vim.uv or vim.loop
  local out = {}
  local h = uv.fs_scandir(local_dir)
  if h then
    while true do
      local name = uv.fs_scandir_next(h)
      if not name then
        break
      end
      -- Use isdirectory() rather than raw scandir type so Windows junctions and symlinks are included
      local sub = local_dir .. "/" .. name
      if name:sub(1, 1) ~= "." and vim.fn.isdirectory(sub) == 1 and vim.fn.isdirectory(sub .. "/lua") == 1 then
        out[#out + 1] = name
      end
    end
  end
  table.sort(out)
  return out
end

---Open a file safely in `win` (default current window), reusing an already-open buffer for that path
---instead of calling `:edit` again (avoids E37 or silent confirm-save on unsaved buffers).
---@param path string
---@param win? integer
---@return integer bufnr
function M.open_file(path, win)
  local abs = platform.normalize(vim.fn.fnamemodify(path, ":p"))
  local target_key = platform.path_key(abs)
  local target_win = (win and vim.api.nvim_win_is_valid(win)) and win or vim.api.nvim_get_current_win()

  local existing = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      local bname = vim.api.nvim_buf_get_name(b)
      if bname ~= "" and platform.path_key(bname) == target_key then
        existing = b
        break
      end
    end
  end

  if existing then
    if not vim.api.nvim_buf_is_loaded(existing) and vim.fn.filereadable(abs) == 1 then
      pcall(vim.fn.bufload, existing)
    end
    if vim.api.nvim_win_get_buf(target_win) ~= existing then
      local ok_set = pcall(vim.api.nvim_win_set_buf, target_win, existing)
      if not ok_set then
        vim.cmd("split")
        pcall(vim.api.nvim_win_set_buf, vim.api.nvim_get_current_win(), existing)
      end
    end
    return existing
  end

  local cur = vim.api.nvim_win_get_buf(target_win)
  if not vim.o.hidden and vim.bo[cur].modified then
    vim.api.nvim_set_current_win(target_win)
    vim.cmd("split " .. vim.fn.fnameescape(abs))
    return vim.api.nvim_get_current_buf()
  end
  vim.api.nvim_win_call(target_win, function()
    vim.cmd.edit(vim.fn.fnameescape(abs))
  end)
  return vim.api.nvim_win_get_buf(target_win)
end

---Atomically write raw byte string `data` to `target` via sibling temp file + rename.
---Optionally resolves symlinks and preserves original file mode (`opts.resolve_symlink`, `opts.preserve_mode`).
---Retries transient rename contention and never falls back to non-atomic direct truncation on failure.
---@param target string
---@param data string
---@param opts? { resolve_symlink?: boolean, preserve_mode?: boolean, default_mode?: integer }
---@return boolean ok, string|nil err
function M.write_bytes_atomic(target, data, opts)
  opts = opts or {}
  local uv = vim.uv or vim.loop
  local write_target = target
  if opts.resolve_symlink then
    local lstat = uv.fs_lstat(target)
    if lstat and lstat.type == "link" then
      local resolved_link = uv.fs_realpath(target)
      if resolved_link and resolved_link ~= "" then
        write_target = resolved_link
      end
    end
  end

  local orig_mode = nil
  if opts.preserve_mode then
    local orig_stat = uv.fs_stat(write_target)
    orig_mode = (orig_stat and orig_stat.mode) and bit.band(orig_stat.mode, 511) or nil
  end

  local tmp = write_target .. ".avim-tmp-" .. tostring(uv.hrtime()) .. "-" .. tostring(vim.fn.getpid())
  local fd, open_err = uv.fs_open(tmp, "w", orig_mode or opts.default_mode or 420)
  if not fd then
    return false, tostring(open_err)
  end

  local payload = tostring(data or "")
  local offset = 0
  local total = #payload
  while offset < total do
    local chunk = offset == 0 and payload or payload:sub(offset + 1)
    local written, w_err = uv.fs_write(fd, chunk, offset)
    if not written or written <= 0 then
      uv.fs_close(fd)
      pcall(uv.fs_unlink, tmp)
      return false, tostring(w_err or "short write")
    end
    offset = offset + written
  end
  uv.fs_close(fd)

  if orig_mode then
    pcall(uv.fs_chmod, tmp, orig_mode)
  end

  local last_err = nil
  for attempt = 1, 5 do
    local ok_ren, ren_err = uv.fs_rename(tmp, write_target)
    if ok_ren then
      return true, nil
    end
    last_err = ren_err
    if attempt < 5 and type(uv.sleep) == "function" then
      uv.sleep(10 * attempt)
    end
  end
  pcall(uv.fs_unlink, tmp)
  return false, tostring(last_err or "atomic rename failed")
end

---Atomically write `lines` (string[] or single string) to `target` via `write_bytes_atomic`.
---@param target string
---@param lines string|string[]
---@return boolean ok, string|nil err
function M.write_file_atomic(target, lines)
  local payload = type(lines) == "table" and (table.concat(lines, "\n") .. "\n") or (tostring(lines) .. "\n")
  return M.write_bytes_atomic(target, payload)
end

return M
