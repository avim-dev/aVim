-- Headless integration test for Action Palette, Dashboard mouse actions, Review stage/revert, and Extras.
-- Run: nvim --headless -u NONE -l aVim/tests/ui_and_git.lua

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(("FAIL [%s]: expected %s, got %s"):format(label, vim.inspect(expected), vim.inspect(actual)))
  end
end

local function assert_true(cond, label)
  if not cond then
    error("FAIL [" .. label .. "]: expected truthy value")
  end
end

local function git(dir, args)
  local cmd = { "git", "-C", dir, "-c", "core.quotepath=false" }
  for _, a in ipairs(args) do
    cmd[#cmd + 1] = a
  end
  local res = vim.system(cmd, { text = true }):wait()
  assert_eq(res.code, 0, "git " .. table.concat(args, " ") .. ": " .. (res.stderr or ""))
  return res.stdout or ""
end

local script = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"):gsub("\\", "/")
local avim_root = script:match("^(.*)/tests/ui_and_git%.lua$")
assert_true(avim_root ~= nil, "resolve aVim root")

local tmp_state = vim.fn.tempname()
local tmp_ap_state = vim.fn.tempname()
local tmp_repo = vim.fn.tempname()
vim.fn.mkdir(tmp_repo, "p")

vim.g.avim_state_dir = tmp_state
vim.g.agent_powers_state_dir = tmp_ap_state
vim.go.loadplugins = true
vim.g.avim_no_bootstrap = true
vim.opt.rtp:prepend(avim_root)

local ok_test, test_err = pcall(function()
  require("avim").setup()

  -- 1. Floating Action Palette renders grouped actions & closes cleanly
  local help = require("avim.ui.help")
  local hbuf, hwin = help.open()
  assert_true(vim.api.nvim_buf_is_valid(hbuf), "help palette buffer valid")
  assert_true(vim.api.nvim_win_is_valid(hwin), "help palette floating window valid")
  assert_eq(vim.bo[hbuf].filetype, "avim-help", "help palette filetype")
  local htext = table.concat(vim.api.nvim_buf_get_lines(hbuf, 0, -1, false), "\n")
  for _, needle in ipairs({ "[Agent]", "[Workflow]", "[Review]", "[Test & UAT]", "[Debug]", "[Settings]", ":AVimReviewStage", ":AVimReviewRevert", "<leader>tx", "<leader>dl", "<leader>an", "gd / gr / K" }) do
    assert_true(htext:find(needle, 1, true) ~= nil, "help palette contains " .. needle)
  end
  vim.api.nvim_win_close(hwin, true)

  -- 2. Dashboard includes Action Guide entry & double-click mapping
  local dbuf = require("avim.ui.dashboard").open()
  local dtext = table.concat(vim.api.nvim_buf_get_lines(dbuf, 0, -1, false), "\n")
  assert_true(dtext:find("Action Guide", 1, true) ~= nil, "Dashboard shows Action Guide")
  assert_true(dtext:find("double-click", 1, true) ~= nil, "Dashboard hints mouse double-click")
  local has_dbl = false
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(dbuf, "n")) do
    if m.lhs == "<2-LeftMouse>" then
      has_dbl = true
      break
    end
  end
  assert_true(has_dbl, "Dashboard binds <2-LeftMouse> for mouse-first discovery")

  -- 3. Review rename HEAD snapshot, stage_file, staged-new revert, untracked revert & clean-root clear
  git(tmp_repo, { "init" })
  git(tmp_repo, { "config", "user.email", "test@example.com" })
  git(tmp_repo, { "config", "user.name", "aVim Test" })
  vim.fn.writefile({ "v1" }, tmp_repo .. "/demo.txt")
  vim.fn.writefile({ "keep" }, tmp_repo .. "/other.txt")
  vim.fn.writefile({ "original before rename" }, tmp_repo .. "/before.lua")
  git(tmp_repo, { "add", "." })
  git(tmp_repo, { "commit", "-m", "init" })

  vim.fn.writefile({ "v2" }, tmp_repo .. "/demo.txt")
  vim.fn.writefile({ "dirty" }, tmp_repo .. "/other.txt")
  vim.fn.writefile({ "staged new" }, tmp_repo .. "/staged_new.txt")
  git(tmp_repo, { "add", "staged_new.txt" })
  vim.fn.writefile({ "untracked" }, tmp_repo .. "/untracked.txt")
  git(tmp_repo, { "mv", "before.lua", "after.lua" })
  vim.fn.writefile({ "original before rename", "added line" }, tmp_repo .. "/after.lua")

  local review = require("avim.review")
  local files = review.changed_files(tmp_repo)
  local ren = nil
  for _, f in ipairs(files) do
    if f.path == "after.lua" then
      ren = f
      break
    end
  end
  assert_true(ren ~= nil and ren.old_path == "before.lua", "rename preserves old_path for HEAD lookup")

  -- Open review on renamed file and verify HEAD pane is NOT blank, and closing Review leaves NO leaked ]h/[h
  assert_eq(review.open(tmp_repo), true, "review opened on repo with rename")
  local head_has_original = false
  local right_file_buf = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.b[b].avim_review_head then
      local txt = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
      if txt:find("original before rename", 1, true) then
        head_has_original = true
      end
    elseif vim.bo[b].buftype == "" then
      right_file_buf = b
    end
  end
  assert_true(head_has_original, "HEAD pane loaded original content via old_path for renamed file")
  -- Refresh without args keeps explicit tmp_repo root; verify no leaked autoread augroups on close
  review.refresh()
  -- Verify changed_files_async matches sync changed_files
  local async_files = nil
  review.changed_files_async(tmp_repo, function(entries) async_files = entries end)
  assert_true(vim.wait(3000, function() return async_files ~= nil end, 20), "changed_files_async completed")
  assert_eq(#async_files, #files, "changed_files_async matches sync entry count")

  review.close()
  local leaked_au = vim.api.nvim_get_autocmds({ event = "FileChangedShellPost" })
  local review_au_count = 0
  for _, au in ipairs(leaked_au) do
    if type(au.group_name) == "string" and au.group_name:find("avim_review_autoread_", 1, true) == 1 then
      review_au_count = review_au_count + 1
    end
  end
  assert_eq(review_au_count, 0, "zero avim_review_autoread_* augroups remain after review.close()")

  if right_file_buf and vim.api.nvim_buf_is_valid(right_file_buf) then
    local leaked = false
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(right_file_buf, "n")) do
      if m.lhs == "]h" or m.lhs == "[h" then
        leaked = true
      end
    end
    assert_eq(leaked, false, "closing Review does NOT leak ]h/[h onto real working-tree buffer")
  end

  assert_eq(review.stage_file("demo.txt", tmp_repo), true, "stage_file stages demo.txt")
  local staged = git(tmp_repo, { "diff", "--cached", "--name-only" })
  assert_true(staged:find("demo.txt", 1, true) ~= nil, "demo.txt is staged in git index")

  -- Revert tracked, staged-new, and untracked files
  assert_eq(review.revert_file("other.txt", tmp_repo, { force = true }), true, "revert_file reverts tracked other.txt")
  assert_eq(vim.fn.readfile(tmp_repo .. "/other.txt")[1], "keep", "other.txt restored to HEAD")

  assert_eq(review.revert_file("staged_new.txt", tmp_repo, { force = true }), true, "revert_file removes staged new file")
  assert_eq(vim.trim(git(tmp_repo, { "status", "--porcelain", "--", "staged_new.txt" })), "", "staged_new.txt completely clean in git status")

  assert_eq(review.revert_file("untracked.txt", tmp_repo, { force = true }), true, "revert_file deletes untracked file")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/untracked.txt"), 0, "untracked.txt deleted")

  -- Revert a staged rename restores old_path, removes new_path, cleans stale buffer, and leaves git status clean
  assert_eq(review.revert_file(ren, tmp_repo, { force = true }), true, "revert_file reverts staged rename")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/before.lua"), 1, "renamed old file before.lua restored")
  assert_eq(vim.fn.readfile(tmp_repo .. "/before.lua")[1], "original before rename", "before.lua original content restored")
  assert_eq(vim.fn.filereadable(tmp_repo .. "/after.lua"), 0, "renamed new file after.lua deleted")
  assert_eq(vim.fn.bufnr(tmp_repo .. "/after.lua"), -1, "stale buffer for deleted after.lua cleaned up (no E211)")
  assert_eq(vim.trim(git(tmp_repo, { "status", "--porcelain", "--", "before.lua", "after.lua" })), "", "rename paths completely clean in git status")

  -- Revert cancellation returns false
  local orig_select = vim.ui.select
  vim.ui.select = function(_, _, cb) cb("Cancel") end
  local cancel_res = nil
  local ret = review.revert_file("demo.txt", tmp_repo, { on_done = function(ok) cancel_res = ok end })
  assert_eq(ret, false, "interactive revert does not falsely return true synchronously")
  assert_eq(cancel_res, false, "cancelled revert reports false")
  vim.ui.select = orig_select

  -- 4. Optional which-key Extra spec valid & lazy-loaded
  local wk_spec = require("avim.extras.which-key")
  assert_eq(wk_spec[1][1], "folke/which-key.nvim", "which-key extra spec valid")
  assert_eq(wk_spec[1].lazy, true, "which-key extra is lazy-loaded")

  -- 5. Classic Vim fallback vimrc & bilingual READMEs exist
  assert_eq(vim.fn.filereadable(avim_root .. "/vim/vimrc"), 1, "vim/vimrc exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/README.md"), 1, "README.md exists")
  assert_eq(vim.fn.filereadable(avim_root .. "/README.zh-CN.md"), 1, "README.zh-CN.md exists")

  -- 6. Strict help module disabling hides Action Guide from Dashboard
  local avim = require("avim")
  avim._reset_for_test()
  avim.setup({ modules = { help = false } })
  assert_eq(avim.is_enabled("help"), false, "help module disabled")
  local dbuf2 = require("avim.ui.dashboard").open()
  local dtext2 = table.concat(vim.api.nvim_buf_get_lines(dbuf2, 0, -1, false), "\n")
  assert_true(dtext2:find("Action Guide", 1, true) == nil, "disabled help hidden from Dashboard")
end)

vim.fn.delete(tmp_state, "rf")
vim.fn.delete(tmp_ap_state, "rf")
vim.fn.delete(tmp_repo, "rf")

if not ok_test then
  error(test_err)
end

print("aVim UI & git actions test PASSED")
