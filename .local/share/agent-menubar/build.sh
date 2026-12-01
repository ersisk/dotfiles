#!/usr/bin/env bash
# Builds AgentMenubar.swift into ~/.local/bin/agent-menubar and restarts the
# LaunchAgent when one is loaded. The binary is not versioned (see .gitignore).
set -euo pipefail

src_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="${HOME}/.local/bin/agent-menubar"
label="com.ersanisik.agent-menubar"
domain="gui/$(id -u)"

mkdir -p "$(dirname "$out")"
# Built beside the target and renamed over it: rewriting the running binary in place
# leaves the kernel's cached signature for that inode stale. Same file name in a temp
# dir, because the linker takes the ad-hoc signing identifier from it.
tmp="$(mktemp -d "$(dirname "$out")/.agent-menubar.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
swiftc -O -framework AppKit -framework Carbon -o "${tmp}/agent-menubar" "${src_dir}/AgentMenubar.swift"
mv -f "${tmp}/agent-menubar" "$out"
echo "built $out"

# Not kickstart: the job's launch constraint pins the old binary's ad-hoc cdhash, so
# AMFI refuses the new one (OS_REASON_CODESIGNING) until background task management
# notices ~10s later. Registering the job again recomputes the constraint at once.
if launchctl print "${domain}/${label}" &>/dev/null; then
  launchctl bootout "${domain}/${label}"
  # bootout returns before the job is gone; bootstrapping too early fails with EIO.
  for _ in $(seq 50); do
    launchctl print "${domain}/${label}" &>/dev/null || break
    sleep 0.1
  done
  launchctl bootstrap "$domain" "${HOME}/Library/LaunchAgents/${label}.plist"
  echo "restarted ${label}"
fi
