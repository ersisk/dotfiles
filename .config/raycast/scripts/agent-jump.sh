#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Jump to Claude
# @raycast.mode compact
# @raycast.packageName Claude
# @raycast.icon 🔔
# @raycast.description Raise the terminal on the Claude session that wants attention.

export PATH="$HOME/.config/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
# Raycast hands scripts a BCP-47 LC_ALL that setlocale rejects; tmux then runs in C
# and mangles the emoji in session names, so every -t lookup below misses.
export LC_ALL=en_US.UTF-8
set -uo pipefail

. "${AGENT_STATE_LIB:-$HOME/.local/share/agent-menubar/agent-state.sh}"
JUMP="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"

# Only the states prefix+j stops at: a working session has nothing to answer yet.
rows=$(emit_rows | awk -F"$AGENT_ROW_SEP" '$1 < 3')
[[ -n "$rows" ]] || { echo "Nothing waiting."; exit 0; }

socket=$(printf '%s\n' "$rows" | awk -F"$AGENT_ROW_SEP" '$9 != "" { print $9; exit }')

# Same cycling as prefix+j: land on the target after the one currently in front, so
# pressing the key again advances instead of re-selecting the same pane. A tmux row is
# keyed by session:window, a Rex row by its block.
if [[ "$(front-mux)" == rex ]]; then
  current=$(rex-front | jq -r '.block_id // empty')
else
  current=""
  [[ -n "$socket" ]] && current=$(tmux -S "$socket" display-message -p '#{session_name}:#{window_index}' 2>/dev/null)
fi

pick=$(printf '%s\n' "$rows" | awk -F"$AGENT_ROW_SEP" -v cur="$current" '
  { line[NR] = $0; key[NR] = ($10 != "") ? $10 : $6 ":" $7 }
  END {
    n = NR; want = 1
    for (i = 1; i <= n; i++) if (key[i] == cur) { want = i % n + 1; break }
    print line[want]
  }')

IFS="$AGENT_ROW_SEP" read -r _ state project agent _ sess win pane socket rex _ <<< "$pick"
if [[ -n "$rex" ]]; then
  "$JUMP" --rex "$rex"
  printf '%s %s (%s) → Rex (%s)\n' "$(state_icon "$state")" "$project" "$agent" "$(state_label "$state")"
else
  "$JUMP" "$socket" "$sess" "$win" "$pane"
  printf '%s %s (%s) → %s:%s (%s)\n' "$(state_icon "$state")" "$project" "$agent" "$sess" "$win" "$(state_label "$state")"
fi
