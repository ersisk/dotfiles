# agent-state — reader for ~/.local/state/agent-menubar/sessions.
#
# The contract is written down in README.md next to this file. The reader lives here because the
# app that defines it (AgentMenubar.swift) is in this directory too; two separate
# callers source it:
#   agent-next.sh                      (tmux prefix + j, Rex cmd+shift+j)
#   .config/raycast/scripts/agent-jump.sh
# The tmux side used to carry its own copy, justified as "do not source a file on a
# keypress". Measured: no difference (empty bash 2.2 ms, with the source 2.0 ms).

STATE_DIR="${AGENT_MENUBAR_STATE_DIR:-$HOME/.local/state/agent-menubar/sessions}"

# Field separator for emit_rows. Not a tab: bash treats a tab as IFS whitespace, so a
# run of them collapses into one and a single empty field shifts every field after it.
# agent-tmux-notify hit the same trap and settled on 0x1F for the same reason.
AGENT_ROW_SEP=$(printf '\037')

# The leading { or , is required: a quote inside a field value must not produce a
# false key match. Both, not only the comma: the app writes its recovered entries from
# an unordered Swift dictionary, so any key can turn up first in the object.
json_field() {
  local re="[{,]\"$2\":\"([^\"]*)\""
  [[ "$1" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
}

json_num() {
  local re="[{,]\"$2\":([0-9]+)"
  [[ "$1" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
}

# Attention order, not the menu bar's icon order: what needs looking at comes first,
# so the top row is always the right jump target. prio < 3 = waiting for an answer.
state_prio() {
  case "$1" in
    waiting)    printf 0 ;;
    done-bg)    printf 1 ;;
    done)       printf 2 ;;
    bg-running) printf 3 ;;
    working)    printf 4 ;;
    *)          printf 5 ;;
  esac
}

state_icon() {
  case "$1" in
    waiting) printf '🔔' ;; done-bg) printf '☑️' ;; done) printf '✅' ;;
    bg-running) printf '⏳' ;; working) printf '🔄' ;; *) printf '⚪' ;;
  esac
}

state_label() {
  case "$1" in
    waiting) printf 'needs input' ;; done-bg) printf 'bg task done' ;;
    done) printf 'finished' ;; bg-running) printf 'bg task' ;;
    working) printf 'working' ;; *) printf 'idle' ;;
  esac
}

short_age() {
  local secs=$(( ${2:-$(date +%s)} - ${1:-0} ))
  (( secs < 0 )) && secs=0
  if   (( secs < 60 ));    then printf '%ds' "$secs"
  elif (( secs < 3600 ));  then printf '%dm' $(( secs / 60 ))
  elif (( secs < 86400 )); then printf '%dh' $(( secs / 3600 ))
  else printf '%dd' $(( secs / 86400 )); fi
}

# prio, state, project, agent, age, session, window, pane, socket, rex_block, detail —
# joined with $AGENT_ROW_SEP. A Rex row has rex_block and no tmux fields.
# detail stays last: it is the one field whose text this reader does not control.
emit_rows() {
  local f line state sess rex agent now
  now=$(date +%s)   # once, not per row
  for f in "$STATE_DIR"/*.json; do
    [[ -r "$f" ]] || continue
    line=$(< "$f")
    state=$(json_field "$line" state)
    sess=$(json_field "$line" tmux_session)
    rex=$(json_field "$line" rex_block)
    [[ -n "$sess" || -n "$rex" ]] || continue
    # Files written before the field existed are Claude Code's.
    agent=$(json_field "$line" agent)
    printf "%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s${AGENT_ROW_SEP}%s\n" \
      "$(state_prio "$state")" "$state" \
      "$(json_field "$line" project)" \
      "${agent:-claude}" \
      "$(short_age "$(json_num "$line" updated_at)" "$now")" \
      "$sess" \
      "$(json_field "$line" tmux_window)" \
      "$(json_field "$line" tmux_pane)" \
      "$(json_field "$line" tmux_socket)" \
      "$rex" \
      "$(json_field "$line" detail)"
  done | sort -t"$AGENT_ROW_SEP" -k1,1n -k6,6
}
