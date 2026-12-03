#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Sesh Session
# @raycast.mode compact
# @raycast.packageName Tools
# @raycast.icon 🗂
# @raycast.description Raise the terminal (tmux or Rex) and switch to the matching sesh session.
# @raycast.argument1 { "type": "text", "placeholder": "session", "optional": true }

export PATH="$HOME/.config/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
# Raycast hands scripts a BCP-47 LC_ALL that setlocale rejects; tmux then runs in C
# and mangles the emoji in session names, so client_last_session comes back unusable.
export LC_ALL=en_US.UTF-8
set -uo pipefail

SOCKET="${TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}"
JUMP="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"
query="${1:-}"

# sesh drives Rex when REX_BLOCK is set; any value works from outside a pane. It
# needs the rex CLI on PATH, and Remote Control on in Rex to switch sessions.
if [[ "$(front-mux)" == rex ]]; then
  export REX_BLOCK=rex PATH="$PATH:/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS"
  "$JUMP" --rex ""
  if [[ -z "$query" ]]; then
    out=$(sesh last 2>&1) || { echo "${out:-no last session}"; exit 0; }
    echo "→ last session"
    exit 0
  fi
  target=$(sesh list 2>/dev/null | rg -Fx "$query" | head -1)
  [[ -n "$target" ]] || target=$(sesh list 2>/dev/null | fzf --filter="$query" 2>/dev/null | head -1)
  [[ -n "$target" ]] || { echo "no matching session: $query"; exit 0; }
  out=$(sesh connect --switch "$target" 2>&1) || { echo "$out"; exit 0; }
  echo "→ $target"
  exit 0
fi

# A call with no argument goes to the last used session: the sesh list is already
# ordered by last use, but the first entry may be the one currently attached, so
# tmux's own "last session" record is the better answer.
if [[ -z "$query" ]]; then
  target=$(tmux -S "$SOCKET" display-message -p '#{client_last_session}' 2>/dev/null)
else
  # Exact match first, then fuzzy via fzf: "dot" -> "🧩 Dotfiles"
  target=$(sesh list 2>/dev/null | rg -Fx "$query" | head -1)
  [[ -n "$target" ]] || target=$(sesh list 2>/dev/null | fzf --filter="$query" 2>/dev/null | head -1)
fi
[[ -n "$target" ]] || { echo "no matching session: ${query:-<last>}"; exit 0; }

# If the session does not exist yet sesh creates it; with no attached tty it comes
# up detached, and switch-client moves to it afterwards.
if ! tmux -S "$SOCKET" has-session -t "$target" 2>/dev/null; then
  sesh connect --switch "$target" >/dev/null 2>&1 \
    || tmux -S "$SOCKET" new-session -d -s "$target" 2>/dev/null
fi

# No window/pane is passed: only the session is switched to, the rest is the last
# position tmux remembers. Raising lives in agent-jump, aerospace race and all.
"$JUMP" "$SOCKET" "$target" "" ""
echo "→ $target"
