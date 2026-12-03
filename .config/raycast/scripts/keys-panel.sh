#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Shortcut Panel
# @raycast.mode silent
# @raycast.packageName Tools
# @raycast.icon ⌨️
# @raycast.description Raise the terminal and open the shortcut panel in a tmux or Rex popup.

export PATH="$HOME/.config/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
set -uo pipefail

SOCKET="${TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}"
JUMP="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"
PANEL="$HOME/.config/tmux/keys-panel.sh"

# Rex runs the keys_panel action from init.lua; outside a pane it needs the session
# and block to open the popup in, which rex-front reports.
if [[ "$(front-mux)" == rex ]]; then
  "$JUMP" --rex ""
  front=$(rex-front)
  rex=$(command -v rex || echo "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex")
  "$rex" do -s "$(jq -r '.session_id // empty' <<< "$front")" -b "$(jq -r '.block_id // empty' <<< "$front")" \
    keys_panel >/dev/null 2>&1 &
  exit 0
fi

# The panel is a tmux popup, so a client is required. Opening a new kitty window
# was possible too; aerospace tiles that into the workspace you are on, which
# visually knocked the panel out of place.
client=$(tmux -S "$SOCKET" list-clients -F '#{client_name}' 2>/dev/null | head -1)
[[ -n "$client" ]] || { echo "no tmux client"; exit 0; }

# Empty session: agent-jump just raises kitty and exits. Raising is solved there
# (aerospace race included), so it is not solved a second time here.
"$JUMP" "$SOCKET" "" "" ""

# Without -E it blocks until the popup closes and Raycast sits on its spinner, so
# it is backgrounded. KEYS_PANEL_POPUP skips the panel's own popup wrapper.
tmux -S "$SOCKET" display-popup -c "$client" -E -w 88% -h 80% \
    "KEYS_PANEL_POPUP=1 '$PANEL'" &
