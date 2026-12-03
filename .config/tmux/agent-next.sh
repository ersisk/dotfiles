#!/usr/bin/env bash
# agent-next — jump to the next Claude pane that wants attention.
#
# Bound to prefix + j in tmux and cmd+shift+j in Rex. Cycles through the sessions agent-tmux-notify flagged as
# needing attention, in a stable global order, always landing on the one after the
# current window so repeated presses advance.
#
# Working states (working, bg-running) are deliberately excluded — Claude is still
# going, there is nothing to answer yet.
#
# Reads the agent-menubar state files rather than @agent_state window options: one
# file per session instead of one glyph per window, and each file already carries the
# pane id, so neither the per-pane ps scan nor the show-option round trips are needed
# any more.
#
# Nothing is printed after a successful jump: it used to preview the pane's last
# message, which is redundant when the whole point is that you are now looking at that
# pane. The "no pane waiting" message stays — that is the one case where pressing the
# key visibly does nothing.

set -uo pipefail

# The reader is shared: the Raycast scripts parse the same JSON contract, and a
# third copy buys nothing (measured: empty bash 2.2 ms, with the source 2.0 ms).
. "${AGENT_STATE_LIB:-$HOME/.local/share/agent-menubar/agent-state.sh}"

# prio < 3: waiting / done-bg / done. A running session has nothing to answer.
mapfile -t rows < <(emit_rows | awk -F"$AGENT_ROW_SEP" '$1 < 3')

if (( ${#rows[@]} == 0 )); then
  if [[ -n "${TMUX:-}" ]]; then
    tmux display-message -d 1500 "#[fg=#16161d,bg=#7e9cd8,bold] 󰘦  CLAUDE #[fg=#7e9cd8,bg=#1f1f28,nobold]#[fg=#dcd7ba,bg=#1f1f28] no pane waiting "
    exit 0
  fi
  # Run from a Rex action, which turns a failure's stderr into a toast.
  echo "no pane waiting" >&2
  exit 1
fi

# A tmux row is keyed by session:window, a Rex row by its block.
targets=()
for row in "${rows[@]}"; do
  IFS="$AGENT_ROW_SEP" read -r _ _ _ _ _ sess widx _ _ rex _ <<< "$row"
  if [[ -n "$rex" ]]; then targets+=("$rex"); else targets+=("${sess}:${widx}"); fi
done

if [[ -n "${TMUX:-}" ]]; then
  current=$(tmux display-message -p '#{session_name}:#{window_index}' 2>/dev/null)
else
  current="${REX_BLOCK:-}"
fi

# Pick the first target after the current window; wrap to the first otherwise.
idx=0
for i in "${!targets[@]}"; do
  if [[ "${targets[i]}" == "$current" ]]; then
    idx=$(( (i + 1) % ${#targets[@]} ))
    break
  fi
done

IFS="$AGENT_ROW_SEP" read -r _ _ _ _ _ sess widx pane socket rex _ <<< "${rows[idx]}"
target="${targets[idx]}"

# From outside tmux, or to a Rex row, agent-jump raises the right app first.
if [[ -n "$rex" || -z "${TMUX:-}" ]]; then
  jump="${AGENT_JUMP:-$HOME/.local/bin/agent-jump}"
  if [[ -n "$rex" ]]; then "$jump" --rex "$rex"; else "$jump" "$socket" "$sess" "$widx" "$pane"; fi
  exit 0
fi

tmux switch-client -t "${target%%:*}" 2>/dev/null
tmux select-window -t "$target" 2>/dev/null
# The pane id comes from the record: with several panes in a window, the right one is picked.
[[ -n "$pane" ]] && tmux select-pane -t "$pane" 2>/dev/null

exit 0
