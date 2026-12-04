#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Ticket
# @raycast.mode compact
# @raycast.packageName Tools
# @raycast.icon 🎫
# @raycast.description Open the ticket screen for a Jira key in a new tab of the front terminal (Rex or tmux).
# @raycast.argument1 { "type": "text", "placeholder": "GD-1234" }

export PATH="$HOME/.config/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
# Raycast hands scripts a BCP-47 LC_ALL that setlocale rejects; tmux then runs in C
# and mangles the emoji in session names, so every -t lookup below misses.
export LC_ALL=en_US.UTF-8
set -uo pipefail

SOCKET="${TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}"
JUMP="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"

key=$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')
[[ "$key" =~ ^[A-Z][A-Z0-9]+-[0-9]+$ ]] || { echo "not a Jira key: ${1:-}"; exit 0; }
# fish, as the Rex tab actions do: ticket and agentgrep live on fish's PATH.
cmd="fish -c 'ticket $key'"

if [[ "$(front-mux)" == rex ]]; then
  session=$(rex-front | jq -r '.session_id // empty')
  [[ -n "$session" ]] || { echo "Rex shows no session"; exit 0; }
  "$JUMP" --rex ""
  win=$(rex window new -s "$session" "$key" -c "$HOME" --focus=true --json -- fish -c "ticket $key" \
    | jq -r '.window_id // empty')
  [[ -n "$win" ]] || { echo "could not open a Rex tab"; exit 0; }
  # Selected at once, the app may not know the window yet and stays on the old tab.
  sleep 0.2
  rex do session.select "session_id=$session" "window_id=$win" >/dev/null 2>&1
  echo "→ $key"
  exit 0
fi

# The attached client's session; display-message without -t picks the most recent one.
session=$(tmux -S "$SOCKET" display-message -p '#{client_session}' 2>/dev/null)
[[ -n "$session" ]] || { echo "no tmux client attached"; exit 0; }
window=$(tmux -S "$SOCKET" new-window -P -F '#{window_index}' -t "$session:" -n "$key" -c "$HOME" "$cmd")
"$JUMP" "$SOCKET" "$session" "$window" ""
echo "→ $key"
