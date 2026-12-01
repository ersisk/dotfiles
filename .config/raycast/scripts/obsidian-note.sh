#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Obsidian Note
# @raycast.mode silent
# @raycast.packageName Tools
# @raycast.icon 📝
# @raycast.description Fuzzy-pick an Obsidian note in a tmux popup and open it in Neovide.

export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
set -uo pipefail

VAULT="${OBSIDIAN_VAULT:-$HOME/obsidian-vault}"

# Second stage, running inside the popup.
if [[ "${1:-}" == "--pick" ]]; then
  cd "$VAULT" || exit 1
  note=$(fd -e md -t f --strip-cwd-prefix | fzf \
    --prompt 'note> ' \
    --preview 'bat --color=always --style=plain --language=md {}' \
    --preview-window 'right,60%') || exit 0
  # --fork detaches Neovide; otherwise tmux closing the popup takes it down too.
  exec neovide --fork --chdir "$VAULT" -- "$note"
fi

SOCKET="${TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}"
JUMP="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"

kitty_windows() {
  aerospace list-windows --all --format '%{window-id} %{app-bundle-id}' 2>/dev/null \
    | awk '$2 == "net.kovidgoyal.kitty" { print $1 }'
}

client=$(tmux -S "$SOCKET" list-clients -F '#{client_name}' 2>/dev/null | head -1)

# No tmux client: the picker gets its own kitty window, which closes when it exits.
if [[ -z "$client" ]]; then
  before=$(kitty_windows)
  # listen_on in kitty.conf is unix:/tmp/kitty; kitty appends -<pid>.
  kitty_pid=$(pgrep -x kitty | head -1)
  if [[ -z "$kitty_pid" ]] || ! kitty @ --to "unix:/tmp/kitty-$kitty_pid" launch --type=os-window \
      --title Obsidian --cwd "$VAULT" "$0" --pick >/dev/null 2>&1; then
    open -a kitty --args "$0" --pick
  fi
  # on-window-detected moves every kitty window to T, so a plain activate can leave
  # focus behind; wait for the new window id and focus it through aerospace.
  for _ in $(seq 20); do
    wid=$(kitty_windows | rg -vFx -f <(printf '%s\n' "$before") | head -1)
    [[ -n "$wid" ]] && { aerospace focus --window-id "$wid" 2>/dev/null; exit 0; }
    sleep 0.1
  done
  exit 0
fi

"$JUMP" "$SOCKET" "" "" ""

# Backgrounded so Raycast does not sit on its spinner until the popup closes.
tmux -S "$SOCKET" display-popup -c "$client" -E -w 88% -h 80% \
    -T ' Obsidian ' "'$0' --pick" &
