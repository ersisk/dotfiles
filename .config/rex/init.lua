local terminal = "com.superlogical.terminal"

-- pwd comes back as a file:// URL when the shell reports it via OSC 7.
local function pane_cwd(block_id)
  local r = rex.block.call(terminal, "pwd", { block_id = block_id })
  local pwd = r and r.pwd
  if not pwd or pwd == "" then return nil end
  pwd = pwd:gsub("^file://[^/]*", "")
  return (pwd:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- Mirrors the kitty -> tmux new-window keys; Rex execs the command directly,
-- so fish functions and aliases (ccr, kcr, cldy) go through fish -c.
local function tab_action(key, name, title, command)
  rex.action{
    name = name,
    title = title,
    run = function(ctx)
      local opts = { command = command, cwd = pane_cwd(ctx.block_id) }
      local _, err = rex.session.new_window{
        layout = rex.layout.block{ flavor = terminal .. ".shell", options = opts },
      }
      if err then error(err, 0) end
    end,
  }
  rex.bind(key, name)
end

tab_action("cmd+a", "claude_tab", "New Claude Tab", { "claude" })
tab_action("cmd+shift+d", "claude_resume_tab", "Resume Claude Session", { "fish", "-c", "ccr --here" })
tab_action("cmd+shift+z", "claude_yolo_tab", "New Claude Yolo Tab", { "fish", "-c", "cldy" })
tab_action("ctrl+cmd+k", "kilo_tab", "New Kilo Tab", { "kilo" })
tab_action("cmd+shift+k", "kilo_resume_tab", "Resume Kilo Session", { "fish", "-c", "kcr --here" })
tab_action("cmd+g", "lazygit_tab", "LazyGit", { "lazygit" })
tab_action("cmd+shift+g", "gh_dash_tab", "GH Dash", { "gh", "dash" })
tab_action("cmd+e", "editor_tab", "Editor", { "nvim", "+GoToFile" })
tab_action("cmd+shift+e", "editor_diff_tab", "Editor Diff", { "nvim", "+CodeDiffSolo" })

-- sesh drives Rex natively when REX_BLOCK is set and TMUX is not; switching
-- sessions needs Remote Control on in Rex Settings > General.
local home = os.getenv("HOME")
local sesh = "/opt/homebrew/bin/sesh"
local rex_dir = home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
local tmux_dir = home .. "/.config/tmux/"

-- rex.exec starts with a bare env: the tools need brew and the rex binary on PATH,
-- and the acting pane in REX_BLOCK.
local function run(ctx, argv)
  local r = rex.exec(argv, {
    env = {
      HOME = home,
      LANG = "en_US.UTF-8",
      PATH = home .. "/.config/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" .. rex_dir,
      REX_BLOCK = ctx.block_id or "rex",
    },
    timeout = 10,
  })
  if r == nil or not r.ok then
    -- sesh styles its errors over several lines under an "ERROR" badge, and a toast
    -- shows only the first line.
    local msg = (r and r.stderr or ""):gsub("\27%[[%d;]*m", ""):gsub("^%s*ERROR%s*", ""):gsub("%s+", " ")
    error(msg ~= "" and msg or (argv[1] .. " failed"), 0)
  end
  return r.stdout
end

-- A popup terminal in the pane's directory; it closes when the command exits.
local function popup(ctx, argv, bounds)
  local ok, err = rex.session.new_layer{
    bounds = bounds,
    focus = true,
    layout = rex.layout.block{
      flavor = terminal .. ".shell",
      options = { command = argv, cwd = ctx and ctx.block_id and pane_cwd(ctx.block_id) },
    },
  }
  if ok == nil then error(err, 0) end
end

local function action(key, name, title, fn)
  rex.action{ name = name, title = title, run = fn }
  rex.bind(key, name)
end

action("cmd+k", "sesh_pick", "Sesh Picker", function()
  popup(nil, { sesh, "picker", "-Hds", "--preview", "--icons" }, { 0, 0, 1, 1 })
end)

action("cmd+l", "sesh_last", "Sesh Last Session", function(ctx) run(ctx, { sesh, "last" }) end)

action("cmd+o", "sesh_url", "Sesh Open URLs", function(ctx)
  if run(ctx, { sesh, "url", "--list", "--history", "2000" }):match("^%s*$") then
    error("No URLs in this pane", 0)
  end
  popup(nil, { sesh, "url", "--history", "2000" }, { 0.25, 0.1, 0.5, 0.8 })
end)

-- Mirrors the kitty -> tmux keys that open a popup or panel; the scripts are the
-- tmux ones, which fall back to plain fzf and $PWD outside tmux.
action("cmd+i", "pr_status", "PR Status", function(ctx)
  popup(ctx, { tmux_dir .. "pr-status.sh" }, { 0.3, 0.3, 0.4, 0.3 })
end)
action("cmd+shift+u", "worktree_panel", "Worktree Panel", function(ctx)
  popup(ctx, { tmux_dir .. "worktree-panel.sh" }, { 0.04, 0.2, 0.92, 0.55 })
end)
action("cmd+shift+o", "worktree_add", "New Worktree", function(ctx)
  popup(ctx, { tmux_dir .. "worktree-add.sh" }, { 0.1, 0.2, 0.8, 0.6 })
end)
action("cmd+b", "commit_message", "Commit Message", function(ctx)
  popup(ctx, { "fish", "-c", "aimsg" }, { 0.1, 0.2, 0.8, 0.6 })
end)
action("cmd+j", "keys_panel", "Shortcut List", function(ctx)
  popup(ctx, { tmux_dir .. "keys-panel.sh" }, { 0.06, 0.1, 0.88, 0.8 })
end)
action("cmd+shift+j", "agent_next", "Next Agent Needing Attention", function(ctx)
  run(ctx, { tmux_dir .. "agent-next.sh" })
end)
action("cmd+shift+a", "agent_panel", "Agent Sidebar", function(ctx)
  run(ctx, { tmux_dir .. "agent-panel.sh" })
end)
