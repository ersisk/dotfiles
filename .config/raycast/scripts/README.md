# Raycast Script Commands

Raycast Settings → Extensions → Script Commands → **Add Directory** →
`~/.config/raycast/scripts`. Stow puts this directory in place and Raycast reads
the files where they are; unlike the AI Commands, these really are versioned.

| Command | Hotkey | What it does |
| --- | --- | --- |
| Agent Cost | — | `agentcost` for today (or 24h / 7d / 30d), by key, repo, day, model or tool |
| Agent Sessions | — | Search every agent session agent-menubar tracks, Enter jumps to its pane (an extension: `../agent-sessions`) |
| Branch PR | `⌃⌥P` | Opens the GitHub PR of the branch in the active tmux pane |
| Jump to Claude | `⌃⌥J` | Raises kitty on the Claude session that wants attention |
| Search Vault Notes | `⌃⌥N` | Search `~/obsidian-vault` with a preview in Raycast, open the note in Neovide (an extension, not a script: `../obsidian-note`) |
| Screen OCR | `⌃⌥O` | Select a screen region, copy the text to the clipboard (macOS Vision) |
| Sesh Session | `⌃⌥S` | Raise kitty and switch to the matching sesh session |
| Shortcut Panel | `⌃⌥/` | Raise kitty, open the shortcut panel in a tmux popup |
| Ticket | — | Open `ticket <KEY>` (issue, PRs, branches, agent sessions) in a new tab of the front terminal |
| Zen Window | `⌃⌥Z` | Open a new Zen window — normal or private — on the chosen aerospace workspace and Zen space |

**The table above is also data:** `keys-panel.py` reads its Raycast rows from
here. Raycast script hotkeys live in Raycast's own encrypted state, and this
table is the only file-based record — change a hotkey on the Raycast side and
update this too, or the panel shows the wrong key.

The `⌃⌥` block was chosen deliberately: aerospace holds `⌘⌥⌃` (Caps Lock via
Karabiner), bare `⌥` is AltGr on Turkish-Q and kitty has `⌘`,
while `⌃⌥` is entirely free — a collision-free namespace for Raycast scripts. Free of
*other apps*, that is: Raycast's own AI commands and quicklinks live in the same block
and are not versioned here, so a key can be taken without appearing in the table
above. `⌃⌥A` was one of those, which is why the `agent-menubar` hotkey
(`hotKeyModifiers` in `AgentMenubar.swift`) sits in Scoot's `⌃⇧` block as `⌃⇧A`:
Raycast's event tap sees a key before a Carbon hotkey does, and the window it raises
dismisses an open menu.

## Writing a script in this directory

- **`#!/bin/bash`**, not `#!/usr/bin/env bash`. Raycast starts scripts with a
  restricted PATH, `env` cannot find brew's bash 5 there and you fall back to
  macOS's 3.2. Target 3.2: no `mapfile`, no associative arrays.
- **Set PATH by hand.** For the same reason `tmux`, `git` and `jq` are invisible;
  every script starts with `PATH="/opt/homebrew/bin:/usr/bin:/bin:..."`.
- **Set the locale by hand too.** Raycast 2.2 exports `LC_ALL` as a BCP-47 tag
  (`en-TR-u-ca-gregory-...`), which `setlocale` rejects, so tmux runs in C and
  prints `__ Main` for `💼 Main` — every `-t` lookup on a session name then
  misses, silently. Scripts that read a session name out of tmux set
  `LC_ALL=en_US.UTF-8` first.
- **The shared reader is not here.** The code that parses Claude session state is
  in `~/.local/share/agent-menubar/agent-state.sh` — next to the app that
  defines the contract, and `agent-next.sh` sources the same file.

## Zen Window

`zen-window.sh` runs `Zen.app/Contents/MacOS/zen --new-window`: with Zen already up
the flag is forwarded to the live instance, while `open -n` would start a second one
and hit the profile lock. The workspace cannot be passed to Zen, so the window is
moved afterwards — and `on-window-detected` pins every Zen window to `B`, which is
why the script polls for the new window id instead of sleeping, then verifies the
move landed and retries: the callback can still be in flight when the window first
shows up in `list-windows`.

The second argument picks the **Zen** space, and there is no clean way in: no CLI
flag, no IPC short of `--marionette`, and the Spaces menu only cycles forward and
back. What Zen does have is `cmd_zenWorkspaceSwitch1..10`, unbound by default and
bound here to `⌘⌥1..0` in the profile's `zen-keyboard-shortcuts.json` — free inside
Zen (only `⌘0`-`⌘9` are taken, by tab selection) and free globally, since aerospace
binds no `cmd-` chord. Each browser window reads that file at startup and applies it
to itself, so the window the script just opened has the bindings even though the
windows already open do not; after focusing it, `osascript` sends the chord. `key
code` rather than `keystroke`, so a layout where `⌥1` types some other character
still matches. Sending UI events needs Raycast to hold Accessibility permission.

`Private` sits in the same dropdown rather than in a third one, because a private
window has no spaces to choose from — `gZenWorkspaces` is disabled there, so the two
choices are mutually exclusive by construction. It opens through `--private-window`
and skips the chord; everything before that, the move and the raise, is shared.

Two drift traps come with it. The space is addressed **by position in the sidebar**,
and the argument2 dropdown spells the names out, so adding, renaming or reordering a
space means editing that dropdown. And Zen rewrites `zen-keyboard-shortcuts.json`
from its own in-memory list whenever shortcuts change, so a binding can go missing —
the script then opens the window on whatever space was last active and says nothing.
Rebind from Zen's own Settings → Keyboard shortcuts (*Switch to space N*), which
applies to every window at once. The space list itself lives in
`zen-sessions.jsonlz4`, not in `places.sqlite` — that table is only read once, for
migration, and its names go stale.

## Claude session state

The commit message command was removed from here: `aimsg` (`⌘+b`) does the same
job without going through Raycast at all — three candidates, an fzf pick,
`ctrl-r` for claude, scope from the Jira key in the branch name. No command in
this directory depends on Raycast AI any more.

`screen-ocr.sh` calls the Vision wrapper that `jira-to-branch` uses; the
`huzef44/screenocr` extension is no longer needed. `sesh.sh` also delegates the
jump to `agent-jump` — the aerospace race is solved there, it should not be
solved twice.

`keys-panel.sh` opens no new kitty window: the panel is already a tmux popup, and
aerospace tiled the new window into whatever workspace you were on, which moved
the panel visually. Instead it opens over the attached client with
`display-popup -c` and delegates raising to `agent-jump`.

`agent-jump.sh` reads the single-line JSON files under
`~/.local/state/agent-menubar/sessions` — the contract is written down in the
main README. It does not jump itself, it delegates to
`~/.local/bin/agent-jump`: from outside tmux, `switch-client` needs an attached
client, and that script exists exactly for this.

There is one reader: `~/.local/share/agent-menubar/agent-state.sh`. The tmux
side used to carry its own copy, justified as "do not source a file on a
keypress"; measured, there is no difference (2.2 ms for an empty bash, 2.0 ms
with the source), and the copy is gone.

Like prefix + j, `agent-jump.sh` only visits `waiting`, `done-bg` and `done`
sessions, and cycles them in the same order: pressing repeatedly advances instead
of locking onto one pane. It does not visit `working` sessions — there is nothing
to answer there.
