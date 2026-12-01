#!/usr/bin/env bash
# Builds AgentMenubar.swift into ~/.local/bin/agent-menubar and restarts the
# LaunchAgent when one is loaded. The binary is not versioned (see .gitignore).
set -euo pipefail

src_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${HOME}/.local/bin/agent-menubar"
label="com.ersanisik.agent-menubar"

mkdir -p "$(dirname "$out")"
# Built beside the target and renamed over it: rewriting the running binary in place
# leaves the kernel's cached signature for that inode stale, and launchd then refuses
# to spawn it (OS_REASON_CODESIGNING).
swiftc -O -framework AppKit -framework Carbon -o "${out}.new" "${src_dir}/AgentMenubar.swift"
mv -f "${out}.new" "$out"
echo "built $out"

if launchctl print "gui/$(id -u)/${label}" &>/dev/null; then
  launchctl kickstart -k "gui/$(id -u)/${label}"
  echo "restarted ${label}"
fi
