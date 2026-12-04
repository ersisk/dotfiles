local terminal = "com.superlogical.terminal"

-- pwd comes back as a file:// URL when the shell reports it via OSC 7. It is empty
-- while a full-screen program such as claude runs, so fall back to that process's cwd.
local function pane_cwd(block_id)
  local r = rex.block.call(terminal, "pwd", { block_id = block_id })
  local pwd = r and r.pwd
  if not pwd or pwd == "" then
    local p = rex.block.call(terminal, "process", { block_id = block_id })
    return p and p.foreground and p.foreground.cwd
  end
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
      local w, err = rex.session.new_window{
        layout = rex.layout.block{ flavor = terminal .. ".shell", options = opts },
      }
      if err then error(err, 0) end
      -- The server marks the new window active, but the app keeps showing the old tab.
      -- Selecting at once sometimes lands before the app knows the window, and actions
      -- have no timer, so a detached shell selects it a moment later. Its PATH is the
      -- bare system one, without the rex link.
      if ctx.client_id then
        rex.exec.start{
          "sh", "-c", '(sleep 0.2; PATH="$HOME/.local/bin:$PATH" rex -C "$1" do session.select session_id="$2" window_id="$3") </dev/null >/dev/null 2>&1 &',
          "sh", ctx.client_id, ctx.session_id, w.window_id,
        }:wait()
      end
    end,
  }
  rex.bind(key, name)
end

-- Replaces the built-in cmd+t, which opens in home when the pane runs claude.
tab_action("cmd+t", "shell_tab", "New Tab", nil)
tab_action("cmd+a", "claude_tab", "New Claude Tab", { "claude" })
-- Not cmd+shift+d: that is Rex's Split Down.
tab_action("cmd+shift+r", "claude_resume_tab", "Resume Claude Session", { "fish", "-c", "ccr --here" })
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
local tmux_dir = home .. "/.config/tmux/"

-- rex.exec starts with a bare env: the tools need brew and rex (~/.local/bin) on PATH,
-- and the acting pane in REX_BLOCK.
local function run(ctx, argv)
  local r = rex.exec(argv, {
    env = {
      HOME = home,
      LANG = "en_US.UTF-8",
      PATH = home .. "/.config/bin:" .. home .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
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

-- Popup blocks are labelled with their action's title, which Rex shows as the
-- popup's title and close_popups uses to tell them from ordinary panes.
local popup_titles = {}

-- Closes the active window's popups and reports whether one of them was `title`'s.
local function close_popups(title)
  local view = rex.session.view{}
  local had = false
  for _, win in ipairs(view and view.windows or {}) do
    if win.window_id == view.active_window_id then
      for _, layer in ipairs(win.layers or {}) do
        local label = layer.kind == "floating" and layer.blocks and layer.blocks[1] and layer.blocks[1].label
        if label and popup_titles[label] then
          had = had or label == title
          rex.session.close_layer{ layer_id = layer.layer_id }
        end
      end
    end
  end
  return had
end

-- A popup terminal in the pane's directory; it closes when the command exits.
-- One at a time per window, and the same key again closes it, like a tmux popup.
local function popup(title, ctx, argv, bounds)
  -- Read before closing: the key may come from inside the popup being closed.
  local cwd = ctx and ctx.block_id and pane_cwd(ctx.block_id)
  if close_popups(title) then return end
  local ok, err = rex.session.new_layer{
    bounds = bounds,
    focus = true,
    layout = rex.layout.block{
      flavor = terminal .. ".shell",
      label = title,
      options = { command = argv, cwd = cwd },
    },
  }
  if ok == nil then error(err, 0) end
end

local function action(key, name, title, fn)
  rex.action{ name = name, title = title, run = fn }
  rex.bind(key, name)
end

local function popup_action(key, name, title, bounds, argv)
  popup_titles[title] = true
  action(key, name, title, function(ctx) popup(title, ctx, argv(ctx), bounds) end)
end

-- sesh previews with `rex capture -b` and no -s, which looks the block up only in
-- REX_BLOCK's session; a non-block REX_BLOCK keeps sesh in Rex mode without that scope.
popup_action("cmd+k", "sesh_pick", "Sesh Picker", { 0.06, 0.08, 0.88, 0.84 }, function()
  return { "env", "REX_BLOCK=rex", sesh, "picker", "-Hds", "--preview", "--icons" }
end)

action("cmd+l", "sesh_last", "Sesh Last Session", function(ctx) run(ctx, { sesh, "last" }) end)

popup_action("cmd+o", "sesh_url", "Sesh Open URLs", { 0.25, 0.1, 0.5, 0.8 }, function(ctx)
  if run(ctx, { sesh, "url", "--list", "--history", "2000" }):match("^%s*$") then
    error("No URLs in this pane", 0)
  end
  return { sesh, "url", "--history", "2000" }
end)

-- Mirrors the kitty -> tmux keys that open a popup or panel; the scripts are the
-- tmux ones, which fall back to plain fzf and $PWD outside tmux.
popup_action("cmd+i", "pr_status", "PR Status", { 0.3, 0.3, 0.4, 0.3 }, function()
  return { tmux_dir .. "pr-status.sh" }
end)
popup_action("cmd+shift+u", "worktree_panel", "Worktree Panel", { 0.04, 0.2, 0.92, 0.55 }, function()
  return { tmux_dir .. "worktree-panel.sh" }
end)
popup_action("cmd+shift+o", "worktree_add", "New Worktree", { 0.1, 0.2, 0.8, 0.6 }, function()
  return { tmux_dir .. "worktree-add.sh" }
end)
popup_action("cmd+b", "commit_message", "Commit Message", { 0.1, 0.2, 0.8, 0.6 }, function()
  return { "fish", "-c", "aimsg" }
end)
popup_action("cmd+j", "keys_panel", "Shortcut List", { 0.06, 0.1, 0.88, 0.8 }, function()
  return { tmux_dir .. "keys-panel.sh" }
end)
action("cmd+shift+j", "agent_next", "Next Agent Needing Attention", function(ctx)
  run(ctx, { tmux_dir .. "agent-next.sh" })
end)
action("cmd+shift+a", "agent_panel", "Agent Sidebar", function(ctx)
  run(ctx, { tmux_dir .. "agent-panel.sh" })
end)
