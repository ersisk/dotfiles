#!/bin/bash

# @raycast.schemaVersion 1
# @raycast.title Agent Cost
# @raycast.mode fullOutput
# @raycast.packageName Claude
# @raycast.icon 💸
# @raycast.description What agent sessions cost per Jira key / PR (agentcost).
# @raycast.argument1 { "type": "dropdown", "placeholder": "since", "optional": true, "data": [{"title": "today", "value": "today"}, {"title": "24h", "value": "24h"}, {"title": "7d", "value": "7d"}, {"title": "30d", "value": "30d"}] }
# @raycast.argument2 { "type": "dropdown", "placeholder": "by", "optional": true, "data": [{"title": "key", "value": "key"}, {"title": "repo", "value": "repo"}, {"title": "day", "value": "day"}, {"title": "model", "value": "model"}, {"title": "tool", "value": "tool"}] }

export PATH="$HOME/.config/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
set -uo pipefail

agentcost -s "${1:-today}" -b "${2:-key}"
