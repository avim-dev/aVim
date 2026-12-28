-- Guided ADE workflow hub for aVim (SDD, Fresh-Context Audit, LLM Wiki, and Context-Aware Next Step).
-- Wraps `agent-powers.nvim`'s public API into intuitive interactive entry points and stage guidance
-- so users always know how to start a workflow and what to press next at every stage.

local agent = require("avim.agent")
local fs = require("avim.core.fs")
local platform = require("avim.core.platform")
local project = require("avim.core.project")

local M = {}

local function get_ap()
  local ok, ap = pcall(require, "agent-powers")
  if not ok or type(ap) ~= "table" or type(ap.start) ~= "function" then
    vim.notify("aVim workflow: agent-powers.nvim is not loaded (run :checkhealth avim)", vim.log.levels.ERROR)
    return nil
  end
  return ap
end

local function extract_goal_from_file(path)
  if type(path) ~= "string" or path == "" or vim.fn.filereadable(path) == 0 then
    return ""
  end
  local ok, lines = pcall(vim.fn.readfile, path, "", 60)
  if not ok or type(lines) ~= "table" then
    return ""
  end
  local in_goal = false
  local first_heading = ""
  for _, raw in ipairs(lines) do
    local s = vim.trim(raw)
    if s:match("^#+%s*") then
      local heading = vim.trim((s:gsub("^#+%s*", "")))
      if first_heading == "" and heading:lower() ~= "spec" then
        first_heading = heading
      end
      if heading:lower():find("goal", 1, true) then
        in_goal = true
      elseif in_goal then
        break
      end
    elseif in_goal then
      local bullet = s:match("^%-%s+(.+)$") or s:match("^%*%s+(.+)$") or s
      if bullet and vim.trim(bullet) ~= "" and not bullet:match("^<!%-%-") then
        return vim.trim(bullet)
      end
    end
  end
  return first_heading
end

local function resolve_md_source(explicit_path)
  if type(explicit_path) == "string" and explicit_path ~= "" and vim.fn.filereadable(explicit_path) == 1 then
    return platform.normalize(explicit_path)
  end
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_name = vim.api.nvim_buf_get_name(cur_buf)
  if cur_name ~= "" and cur_name:lower():match("%.md$") and vim.bo[cur_buf].buftype == "" then
    if vim.bo[cur_buf].modified then
      pcall(vim.cmd, "write")
    end
    return platform.normalize(cur_name)
  end
  local spec = project.file("spec", project.root())
  if vim.fn.filereadable(spec) == 1 then
    return platform.normalize(spec)
  end
  return nil
end

local function list_project_markdown(root)
  local out = {}
  local function scan(dir, prefix, depth)
    if depth > 3 or #out >= 80 then
      return
    end
    local uv = vim.uv or vim.loop
    local h = uv.fs_scandir(dir)
    if not h then
      return
    end
    local entries = {}
    while true do
      local name, kind = uv.fs_scandir_next(h)
      if not name then
        break
      end
      entries[#entries + 1] = { name = name, kind = kind }
    end
    table.sort(entries, function(a, b) return a.name < b.name end)
    for _, e in ipairs(entries) do
      if e.name ~= ".git" and e.name ~= "node_modules" and e.name ~= ".venv" then
        local rel = prefix ~= "" and (prefix .. "/" .. e.name) or e.name
        if (e.kind == "file" or e.kind == "link") and e.name:lower():match("%.md$") then
          out[#out + 1] = rel
        elseif e.kind == "directory" then
          scan(dir .. "/" .. e.name, rel, depth + 1)
        end
      end
    end
  end
  scan(root, "", 1)
  return out
end

---Start SDD directly from a finished Markdown spec (`mode = "direct"` launches Implement immediately)
---or polish it first in the `spec` stage (`mode = "polish"`).
---@param opts? { mode?: "direct"|"polish", path?: string, root?: string }
function M.sdd_from_md(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  local mode = opts.mode or "direct"
  local md_path = resolve_md_source(opts.path)
  if not md_path then
    vim.notify("aVim SDD: spec.md not found — press <leader>psc to Init SDD first", vim.log.levels.WARN)
    return
  end

  local rel = project.relative_path(md_path, root)
  local goal = extract_goal_from_file(md_path)

  local has_git = vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
  local truth_set = has_git and "`spec.md`, `AGENTS.md`, and `README.md`" or "`spec.md` and `AGENTS.md`"

  local function launch(final_goal)
    if mode == "direct" then
      local extra = ("Source specification: `%s`. Read %s carefully, implement all requirements cleanly, and keep %s in sync with real behavior."):format(rel, truth_set, truth_set)
      ap.start(final_goal, {
        root = root,
        workflow = "sdd",
        skip_to_stage = "implement",
        extra_prompt = extra,
      })
      vim.notify(
        "aVim SDD: started development from " .. rel .. " · <leader>pp Workflow guide",
        vim.log.levels.INFO
      )
    else
      local extra = ("Polish and tighten the existing draft specification in `%s`, and ensure ALL required truth docs (%s) are written and aligned with edge cases, non-goals, conventions, and verification steps before human approval."):format(rel, truth_set)
      ap.start(final_goal, {
        root = root,
        workflow = "sdd",
        extra_prompt = extra,
      })
      vim.notify(
        "aVim SDD: Agent is polishing " .. rel .. " · <leader>pp Workflow guide",
        vim.log.levels.INFO
      )
    end
  end

  if goal ~= "" then
    launch(goal)
  else
    vim.ui.input({ prompt = ("SDD [%s] goal (%s): "):format(mode, rel) }, function(input)
      if input ~= nil then
        launch(vim.trim(input) ~= "" and input or ("Implement " .. rel))
      end
    end)
  end
end

---Open the existing spec.md (or current Markdown spec) alongside a vertical Agent split to revise it.
---@param opts? { path?: string, root?: string }
function M.sdd_discuss(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  local md_path = resolve_md_source(opts.path)
  if not md_path then
    vim.notify("aVim SDD: no existing spec.md found — press <leader>psc to Init SDD first", vim.log.levels.WARN)
    return
  end
  fs.open_file(md_path)
  local rel = project.relative_path(md_path, root)
  local has_git = vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
  local truth_set = has_git and "`spec.md`, `AGENTS.md`, and `README.md`" or "`spec.md` and `AGENTS.md`"
  local prompt = ("Let's revise the existing specification in `%s` (keeping %s aligned). Review it briefly, highlight any gaps or ambiguities, and ask what I want to change before editing."):format(rel, truth_set)
  agent.send_or_open(prompt, { submit = true })
  vim.notify("aVim SDD: editing " .. rel .. " with Agent · press <leader>pss to Start develop when ready", vim.log.levels.INFO)
end

---Open an interactive Agent chat to brainstorm a feature and write spec.md, ready to kick off SDD.
---@param opts? { root?: string }
function M.sdd_chat(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  vim.ui.input({ prompt = "What do you want to explore with Agent for SDD? (optional): " }, function(input)
    if input == nil then
      return
    end
    local has_git = vim.fn.isdirectory(root .. "/.git") == 1 or vim.fn.filereadable(root .. "/.git") == 1
    local truth_set = has_git and "`spec.md`, `AGENTS.md`, and `README.md`" or "`spec.md` and `AGENTS.md`"
    local topic = vim.trim(input)
    local prompt = topic ~= ""
        and ("Let's brainstorm and design this together: %s\nAsk concise clarifying questions, align on architecture and verification, and when we agree, write/update ALL required truth docs (%s) so I can start SDD."):format(topic, truth_set)
      or ("Let's brainstorm our next task together. Ask what I want to build, align on scope/design/verification, and write/update ALL required truth docs (%s) so I can start SDD."):format(truth_set)
    agent.send_or_open(prompt, { submit = true, cwd = root })
    vim.notify("aVim SDD Chat: brainstorm with Agent -> save spec.md -> <leader>pss Start SDD · <leader>pn Next Step", vim.log.levels.INFO)
  end)
end

---Pick any Markdown file in the project and choose how to launch SDD from it.
---@param opts? { root?: string }
function M.sdd_pick_file(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  local files = list_project_markdown(root)
  if #files == 0 then
    vim.notify("aVim SDD: no .md files found in project; opening spec.md", vim.log.levels.INFO)
    if require("avim.core.actions").mod_enabled("spec") then
      require("avim.spec").open({ root = root })
    end
    return
  end
  vim.ui.select(files, { prompt = "Select Markdown file for SDD:" }, function(rel)
    if not rel then
      return
    end
    local abs = root .. "/" .. rel
    vim.ui.select({
      { id = "direct", label = "Start SDD directly (Implement from " .. rel .. ")" },
      { id = "polish", label = "Polish " .. rel .. " with Agent & Start SDD" },
      { id = "discuss", label = "Discuss " .. rel .. " with Agent first" },
    }, {
      prompt = "How should SDD use " .. rel .. "?",
      format_item = function(item) return item.label end,
    }, function(mode_choice)
      if not mode_choice then
        return
      end
      if mode_choice.id == "discuss" then
        M.sdd_discuss({ path = abs, root = root })
      else
        M.sdd_from_md({ mode = mode_choice.id, path = abs, root = root })
      end
    end)
  end)
end

---Run a Fresh-Context Blind Audit (starts `audit` workflow or launches a new round if already auditing).
---@param opts? { root?: string }
function M.audit_run(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  local caps = type(ap.capabilities) == "function" and ap.capabilities(root) or nil
  if caps and caps.active and caps.can_audit_round then
    ap.audit_round({ root = root })
    vim.notify("aVim Audit: launched new fresh-context audit round · <leader>pn Next Step · <leader>pb Board", vim.log.levels.INFO)
    return
  end
  vim.ui.input({ prompt = "Audit goal / scope (empty = full project blind audit): " }, function(input)
    if input == nil then
      return
    end
    local goal = vim.trim(input) ~= "" and input or "Full project blind audit"
    ap.start(goal, { root = root, workflow = "audit", open_panel = false })
    vim.notify("aVim Audit: Blind Auditor launched · <leader>pn Next Step · <leader>pb Board", vim.log.levels.INFO)
  end)
end

---Configure the active Audit focus angle or custom audit prompt/brief.
function M.audit_set_prompt()
  local ap = get_ap()
  if not ap or type(ap.configure) ~= "function" then
    return
  end
  local cfg = ap.configure()
  local cur_angle = cfg.default_audit_angle or "full"
  local items = {
    { id = "angle:full", label = "Focus: full  (Product + Architecture + Implementation)" .. (cur_angle == "full" and "  [active]" or "") },
    { id = "angle:architecture", label = "Focus: architecture  (Boundaries, coupling, restraint)" .. (cur_angle == "architecture" and "  [active]" or "") },
    { id = "angle:correctness", label = "Focus: correctness  (Bugs, edge cases, state invariants)" .. (cur_angle == "correctness" and "  [active]" or "") },
    { id = "angle:security", label = "Focus: security  (Permissions, paths, destructive ops)" .. (cur_angle == "security" and "  [active]" or "") },
    { id = "angle:spec_compliance", label = "Focus: spec_compliance  (Spec & docs vs real behavior)" .. (cur_angle == "spec_compliance" and "  [active]" or "") },
    { id = "angle:regression", label = "Focus: regression  (Compatibility & API contracts)" .. (cur_angle == "regression" and "  [active]" or "") },
    { id = "custom_brief", label = "Edit custom Audit north-star prompt / goal..." },
  }
  vim.ui.select(items, {
    prompt = "Audit Prompt & Focus:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "custom_brief" then
      vim.ui.input({ prompt = "Custom audit brief: ", default = cfg.audit_brief or "" }, function(input)
        if input and vim.trim(input) ~= "" then
          ap.configure({ audit_brief = vim.trim(input) })
          vim.notify("aVim Audit: updated custom audit prompt for upcoming rounds", vim.log.levels.INFO)
        end
      end)
    else
      local angle = choice.id:gsub("^angle:", "")
      ap.configure({ default_audit_angle = angle })
      vim.notify("aVim Audit: default focus set to '" .. angle .. "'", vim.log.levels.INFO)
    end
  end)
end

---Configure Audit & Workflow runtime settings (main/auditor roles, audit_storage).
function M.audit_settings()
  local ap = get_ap()
  if not ap or type(ap.configure) ~= "function" then
    return
  end
  local cfg = ap.configure()
  local roles = cfg.roles or {}
  local main_p = roles.main or "auto"
  local aud_p = roles.auditor or "auto"
  local storage = cfg.audit_storage or "state"

  local items = {
    { id = "main", label = ("Main Agent profile:     %s"):format(tostring(main_p)) },
    { id = "auditor", label = ("Auditor Agent profile:  %s  (auto-avoids main when possible)"):format(tostring(aud_p)) },
    { id = "storage", label = ("Audit report storage:   %s  (state = isolated blind | project = in repo)"):format(tostring(storage)) },
    { id = "prompt", label = ("Audit focus angle:      %s  (change prompt / angle...)"):format(tostring(cfg.default_audit_angle or "full")) },
  }

  local function pick_role(role_key)
    local choices = { "auto (detect runnable CLI)" }
    for _, name in ipairs(agent.profiles()) do
      choices[#choices + 1] = name
    end
    vim.ui.select(choices, { prompt = ("Select '%s' Agent profile:"):format(role_key) }, function(sel)
      if not sel then
        return
      end
      local val = sel:match("^auto") and vim.NIL or sel
      local patch = { roles = {} }
      if val == vim.NIL then
        local cur = ap.configure()
        cur.roles = cur.roles or {}
        cur.roles[role_key] = nil
        require("agent-powers.config").options.roles[role_key] = nil
        vim.notify(("aVim Audit: %s profile reset to auto"):format(role_key), vim.log.levels.INFO)
      else
        patch.roles[role_key] = val
        ap.configure(patch)
        vim.notify(("aVim Audit: %s profile set to '%s'"):format(role_key, val), vim.log.levels.INFO)
      end
    end)
  end

  vim.ui.select(items, {
    prompt = "Audit & Role Settings (applies to current session):",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "main" or choice.id == "auditor" then
      pick_role(choice.id)
    elseif choice.id == "storage" then
      local next_storage = storage == "state" and "project" or "state"
      ap.configure({ audit_storage = next_storage })
      vim.notify("aVim Audit: audit_storage switched to '" .. next_storage .. "'", vim.log.levels.INFO)
    elseif choice.id == "prompt" then
      M.audit_set_prompt()
    end
  end)
end

---Create a new raw source note under `<root>/raw/<slug>.md` and auto-sync into `wiki/` on first save.
---@param opts? { root?: string }
function M.wiki_new_raw(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  vim.ui.input({ prompt = "New raw note name: " }, function(input)
    if not input or vim.trim(input) == "" then
      return
    end
    local slug = vim.trim(input):gsub("%.md$", ""):gsub("[^%w%-%_%./]", "-")
    local raw_dir = root .. "/raw"
    vim.fn.mkdir(raw_dir, "p")
    local target = raw_dir .. "/" .. slug .. ".md"
    local existed = vim.fn.filereadable(target) == 1
    local buf = fs.open_file(target)
    if not existed then
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      if #lines == 1 and lines[1] == "" then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
          "# " .. vim.trim(input),
          "",
          "- Source: ",
          "- Captured: " .. os.date("%Y-%m-%d"),
          "",
          "## Notes",
          "",
          "- ",
        })
      end
    end
    local group = vim.api.nvim_create_augroup("avim_wiki_raw_sync_" .. buf, { clear = true })
    vim.api.nvim_create_autocmd("BufWritePost", {
      group = group,
      buffer = buf,
      once = true,
      callback = function()
        vim.schedule(function()
          M.wiki_sync({ root = root })
        end)
      end,
      desc = "Auto-sync new raw note into wiki on save",
    })
    vim.notify("aVim Wiki: write your note and save (:w) to sync into wiki", vim.log.levels.INFO)
  end)
end

---Sync raw notes into wiki using the built-in `wiki` workflow.
---@param opts? { root?: string }
function M.wiki_sync(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  ap.start("Ingest raw notes and sync wiki pages, index.md, and log.md", {
    root = root,
    workflow = "wiki",
  })
  vim.notify("aVim Wiki: syncing wiki", vim.log.levels.INFO)
end

---Open the Wiki chatbot (query mode: answer from wiki and file insights back).
---@param opts? { root?: string }
function M.wiki_ask(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  vim.ui.input({ prompt = "Ask Wiki chatbot: " }, function(input)
    if not input or vim.trim(input) == "" then
      return
    end
    ap.start(vim.trim(input), {
      root = root,
      workflow = "wiki",
      skip_to_stage = "query",
      extra_prompt = ("Answer the user's question grounded strictly in `wiki/index.md` and relevant `wiki/` pages, citing sources, and propose or write valuable syntheses back into `wiki/`:\n\nQuestion: %s"):format(vim.trim(input)),
    })
    vim.notify("aVim Wiki: chatbot launched", vim.log.levels.INFO)
  end)
end

---Launch a fresh-context Blind Lint pass on the `wiki/`.
---@param opts? { root?: string }
function M.wiki_lint(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  ap.start("Blind health-check & contradiction lint across wiki/", {
    root = root,
    workflow = "wiki",
    skip_to_stage = "lint",
  })
  vim.notify("aVim Wiki: Blind Lint launched · <leader>pn Next Step · <leader>pb Board", vim.log.levels.INFO)
end

---Open Wiki settings & core files (`wiki/index.md`, `wiki/log.md`, `wiki/schema.md`, role settings).
---@param opts? { root?: string }
function M.wiki_settings(opts)
  opts = opts or {}
  local root = opts.root or project.root()
  local items = {
    { id = "index", label = "Open wiki/index.md (catalog)" },
    { id = "log", label = "Open wiki/log.md (chronological log)" },
    { id = "schema", label = "Open wiki/schema.md (wiki conventions)" },
    { id = "roles", label = "Configure Main / Auditor Agent roles..." },
  }
  vim.ui.select(items, {
    prompt = "Wiki Settings & Files:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.id == "roles" then
      M.audit_settings()
    else
      vim.fn.mkdir(root .. "/wiki", "p")
      fs.open_file(root .. "/wiki/" .. choice.id .. ".md")
    end
  end)
end

---Context-aware Next Step Guide (<leader>pn / :AVimWorkflowNext).
---Tells the user exactly where they are in SDD/Audit/Wiki and offers direct 1-click next actions.
---@param opts? { root?: string }
function M.next_step(opts)
  opts = opts or {}
  local ap = get_ap()
  if not ap then
    return
  end
  local root = opts.root or project.root()
  local run = ap.current(root)
  local active = run and run.status ~= "done" and run.status ~= "aborted"

  if not active then
    local launchers = {
      { label = "1. SDD: Start from current / spec.md  (<leader>pss)", run = function() M.sdd_from_md({ mode = "direct", root = root }) end },
      { label = "2. SDD: Polish md with Agent & Start  (<leader>pse)", run = function() M.sdd_from_md({ mode = "polish", root = root }) end },
      { label = "3. SDD: Brainstorm Chat -> Spec       (<leader>psc)", run = function() M.sdd_chat({ root = root }) end },
      { label = "4. Audit: Run Fresh-Context Audit     (<leader>par)", run = function() M.audit_run({ root = root }) end },
      { label = "5. Wiki: Sync raw/ -> wiki/           (<leader>pws)", run = function() M.wiki_sync({ root = root }) end },
      { label = "6. Pick Preset / Custom Workflow      (<leader>pc)", run = function() ap.pick_and_start({ root = root, open_panel = true }) end },
    }
    vim.ui.select(launchers, {
      prompt = "No active workflow — Start one:",
      format_item = function(item) return item.label end,
    }, function(choice)
      if choice and choice.run then choice.run() end
    end)
    return
  end

  local stage = tostring(run.stage or "spec")
  local st = run.stages and run.stages[stage] or {}
  local caps = type(ap.capabilities) == "function" and ap.capabilities(root) or {}
  local hint = type(ap.next_step_hint) == "function" and ap.next_step_hint(root) or ("Stage: " .. stage)
  local actions = {}

  if caps.can_resume then
    actions[#actions + 1] = {
      label = "Resume paused workflow (:AgentPowersResume)",
      run = function() ap.resume({ root = root }) end,
    }
  end
  if st.status == "awaiting_approval" then
    actions[#actions + 1] = {
      label = "Approve gate & launch next stage  (<leader>pg)",
      run = function() ap.approve({ root = root, auto_run = true }) end,
    }
  elseif st.status == "running" or st.status == "needs_attention" then
    actions[#actions + 1] = {
      label = ("Mark '%s' ready & approve -> launch next stage  (<leader>pg)"):format(stage),
      run = function()
        local ok_mr = ap.mark_ready({ root = root })
        if ok_mr then
          ap.approve({ root = root, auto_run = true })
        end
      end,
    }
  elseif st.status == "pending" then
    actions[#actions + 1] = {
      label = ("Launch '%s' Agent now  (<leader>pr)"):format(stage),
      run = function() ap.run_stage(nil, { root = root }) end,
    }
  end

  actions[#actions + 1] = {
    label = ("Inspect '%s' artifact  (spec.md / report)"):format(stage),
    run = function() ap.open_artifact(stage, root) end,
  }
  actions[#actions + 1] = {
    label = "Focus stage Agent buffer  (<leader>pf)",
    run = function() ap.focus(stage, root) end,
  }
  if stage == "implement" or stage == "fix" then
    if require("avim.core.actions").mod_enabled("review") then
      actions[#actions + 1] = {
        label = "Open Side-by-Side Git Diff Review  (<leader>gr)",
        run = function() require("avim.review").open_async() end,
      }
    end
    if require("avim.core.actions").mod_enabled("test") then
      actions[#actions + 1] = {
        label = "Run Project Tests  (<leader>tt)",
        run = function() require("avim.test").run(nil, { open_output = true }) end,
      }
    end
  end
  if caps.can_rework then
    actions[#actions + 1] = {
      label = ("Rework audit findings -> return to '%s'"):format(tostring(caps.rework_stage or "implement")),
      run = function() ap.rework({ root = root, auto_run = true }) end,
    }
  end
  if caps.can_audit_round then
    actions[#actions + 1] = {
      label = "Launch another Fresh-Context Audit round  (<leader>par)",
      run = function() ap.audit_round({ root = root }) end,
    }
  end
  actions[#actions + 1] = {
    label = "Open Workflow Board  (<leader>pb)",
    run = function() ap.status_panel(root) end,
  }
  actions[#actions + 1] = {
    label = "Pause workflow for manual takeover  (<leader>px)",
    run = function() ap.stop({ root = root, abort = false }) end,
  }

  vim.ui.select(actions, {
    prompt = ("[%s:%s] %s"):format(tostring(run.workflow or "sdd"), stage, hint),
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice and choice.run then
      choice.run()
    end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AVimWorkflowNext", function()
    M.next_step()
  end, { desc = "Open context-aware next-step guide for the active workflow" })

  local actions = require("avim.core.actions")
  local has_ap = function()
    return actions.plugin_available("agent-powers")
  end
  local function wmap(lhs, rhs, desc, label, cmd_val)
    actions.map("n", lhs, rhs, {
      group = "Workflow",
      module = "workflow",
      desc = desc,
      label = label or desc,
      cmd = cmd_val or rhs,
      when = has_ap,
    })
  end

  -- Quick double-tap: run / manage default workflow with default Agent (<leader>pp)
  wmap("<leader>pp", function()
    local ap = get_ap()
    if not ap then
      return
    end
    local root = project.root()
    local run = ap.current(root)
    if run and run.status ~= "done" and run.status ~= "aborted" then
      M.next_step({ root = root })
    else
      M.sdd_from_md({ mode = "direct", root = root })
    end
  end, "Run default workflow", "Run default workflow with default Agent (:AVimWorkflowNext)")

  -- SDD submenu (<leader>ps*)
  wmap("<leader>psc", function() M.sdd_chat() end, "Init SDD (chat -> docs)")
  wmap("<leader>psa", function() M.sdd_discuss() end, "Edit existing spec.md (+Agent)")
  wmap("<leader>pss", function() M.sdd_from_md({ mode = "direct" }) end, "Start develop")

  -- Audit submenu (<leader>pa*)
  wmap("<leader>par", function() M.audit_run() end, "Run blind audit")
  wmap("<leader>pap", function() M.audit_set_prompt() end, "Audit focus & prompt")
  wmap("<leader>pas", function() M.audit_settings() end, "Audit role settings")

  -- Wiki submenu (<leader>pw*)
  wmap("<leader>pwr", function() M.wiki_new_raw() end, "New raw note & sync")
  wmap("<leader>pws", function() M.wiki_sync() end, "Sync wiki")
  wmap("<leader>pwa", function() M.wiki_ask() end, "Wiki chatbot")

  actions.register({
    group = "Workflow",
    module = "workflow",
    key = ":AVimWorkflowNext",
    label = "Workflow next-step guide (:AVimWorkflowNext)",
    cmd = "AVimWorkflowNext",
    when = has_ap,
  })
end

return M
