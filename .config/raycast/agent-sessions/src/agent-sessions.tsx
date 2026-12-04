import { Action, ActionPanel, closeMainWindow, Color, Icon, List, showToast, Toast } from "@raycast/api";
import { spawn } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { useEffect, useState } from "react";

// The contract is .local/share/agent-menubar/README.md; agent-state.sh is the bash reader.
const STATE_DIR = join(homedir(), ".local/state/agent-menubar/sessions");
const JUMP = join(homedir(), ".local/bin/agent-jump");
// Raycast starts commands with a bare PATH; agent-jump needs rex, tmux, jq and aerospace.
const PATH = `${homedir()}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin`;

type State = {
  file: string;
  state: string;
  project: string;
  agent: string;
  detail: string;
  cwd: string;
  tmux_socket: string;
  tmux_session: string;
  tmux_window: string;
  tmux_pane: string;
  rex_block: string;
  updated_at: number;
};

// Attention order, as in agent-state.sh: what needs an answer comes first.
const PHASES: Record<string, { prio: number; label: string; icon: Icon; color: Color }> = {
  waiting: { prio: 0, label: "needs input", icon: Icon.Bell, color: Color.Red },
  "done-bg": { prio: 1, label: "bg task done", icon: Icon.CheckCircle, color: Color.Blue },
  done: { prio: 2, label: "finished", icon: Icon.CheckCircle, color: Color.Green },
  "bg-running": { prio: 3, label: "bg task", icon: Icon.Hourglass, color: Color.Yellow },
  working: { prio: 4, label: "working", icon: Icon.CircleProgress50, color: Color.Orange },
};
const IDLE = { prio: 5, label: "idle", icon: Icon.Circle, color: Color.SecondaryText };

const phase = (s: State) => PHASES[s.state] ?? IDLE;

// A file mid-rename or half written is skipped; the next refresh picks it up.
function readSessions(): State[] {
  let files: string[];
  try {
    files = readdirSync(STATE_DIR).filter((f) => f.endsWith(".json"));
  } catch {
    return [];
  }
  const rows: State[] = [];
  for (const file of files) {
    try {
      const raw = JSON.parse(readFileSync(join(STATE_DIR, file), "utf8"));
      rows.push({
        file,
        state: raw.state ?? "",
        project: raw.project ?? "",
        agent: raw.agent || "claude",
        detail: raw.detail ?? "",
        cwd: raw.cwd ?? "",
        tmux_socket: raw.tmux_socket ?? "",
        tmux_session: raw.tmux_session ?? "",
        tmux_window: raw.tmux_window ?? "",
        tmux_pane: raw.tmux_pane ?? "",
        rex_block: raw.rex_block ?? "",
        updated_at: Number(raw.updated_at) || 0,
      });
    } catch {
      continue;
    }
  }
  return rows.sort((a, b) => phase(a).prio - phase(b).prio || b.updated_at - a.updated_at);
}

function age(updatedAt: number): string {
  const secs = Math.max(0, Math.floor(Date.now() / 1000) - updatedAt);
  if (secs < 60) return `${secs}s`;
  if (secs < 3600) return `${Math.floor(secs / 60)}m`;
  if (secs < 86400) return `${Math.floor(secs / 3600)}h`;
  return `${Math.floor(secs / 86400)}d`;
}

// The same argv the menu bar app passes.
function jumpArgs(s: State): string[] | null {
  if (s.rex_block) return ["--rex", s.rex_block];
  if (s.tmux_socket && s.tmux_session) return [s.tmux_socket, s.tmux_session, s.tmux_window, s.tmux_pane];
  return null;
}

async function jump(args: string[]) {
  // Detached: raising the terminal outlives this command's process.
  const child = spawn(JUMP, args, { detached: true, stdio: "ignore", env: { ...process.env, PATH } });
  child.on("error", (e) => showToast({ style: Toast.Style.Failure, title: "agent-jump failed", message: e.message }));
  child.unref();
  await closeMainWindow();
}

export default function Command() {
  const [sessions, setSessions] = useState(readSessions);

  // The hook rewrites these files on every agent event; a short poll keeps states live.
  useEffect(() => {
    const timer = setInterval(() => setSessions(readSessions()), 2000);
    return () => clearInterval(timer);
  }, []);

  return (
    <List searchBarPlaceholder="Search agent sessions">
      <List.EmptyView icon={Icon.Terminal} title="No agent sessions" />
      {sessions.map((s) => {
        const p = phase(s);
        const args = jumpArgs(s);
        return (
          <List.Item
            key={s.file}
            icon={{ source: p.icon, tintColor: p.color }}
            title={s.project || s.cwd}
            subtitle={s.detail}
            keywords={[s.agent, s.state, s.tmux_session, s.cwd].filter(Boolean)}
            accessories={[{ tag: { value: p.label, color: p.color } }, { text: s.agent }, { text: age(s.updated_at) }]}
            actions={
              <ActionPanel>
                {args && <Action title="Jump to Session" icon={Icon.ArrowRight} onAction={() => jump(args)} />}
                {s.cwd && <Action.CopyToClipboard title="Copy Directory" content={s.cwd} />}
                {s.cwd && <Action.ShowInFinder path={s.cwd} />}
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
