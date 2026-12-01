import {
  Action,
  ActionPanel,
  closeMainWindow,
  getPreferenceValues,
  Icon,
  Keyboard,
  List,
  showToast,
  Toast,
} from "@raycast/api";
import { spawn } from "node:child_process";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join } from "node:path";
import { useMemo, useState } from "react";

// Raycast starts commands with a bare PATH, and Neovide has to find nvim on it.
const PATH = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
const NEOVIDE = "/opt/homebrew/bin/neovide";

type Note = { rel: string; abs: string; modified: Date };

function vaultPath(): string {
  const { vault } = getPreferenceValues<{ vault: string }>();
  return vault.replace(/^~(?=\/|$)/, homedir());
}

// Recently edited first; dot folders (.obsidian, .trash) are not notes.
function listNotes(vault: string): Note[] {
  return readdirSync(vault, { recursive: true, encoding: "utf8" })
    .filter((rel) => rel.endsWith(".md") && !rel.split("/").some((part) => part.startsWith(".")))
    .map((rel) => {
      const abs = join(vault, rel);
      return { rel, abs, modified: statSync(abs).mtime };
    })
    .sort((a, b) => b.modified.getTime() - a.modified.getTime());
}

function preview(path: string): string {
  try {
    return readFileSync(path, "utf8").replace(/^---\n[\s\S]*?\n---\n/, "");
  } catch (e) {
    return `_${(e as Error).message}_`;
  }
}

// The characters fnameescape() escapes, so an Ex command takes the path literally.
function exEscape(path: string): string {
  return path.replace(/[ \t\n*?[{`$\\%#'"|!<]/g, "\\$&");
}

async function openInNeovide(vault: string, abs: string) {
  // Neovide 0.17 adds a file argument as a second buffer and leaves focus on an empty
  // one; editing it from a startup command loads it into the first buffer instead.
  // --fork plus a detached child: the window outlives this command's process.
  const child = spawn(NEOVIDE, ["--fork", "--chdir", vault, "--", `+edit ${exEscape(abs)}`], {
    cwd: vault,
    detached: true,
    stdio: "ignore",
    env: { ...process.env, PATH },
  });
  child.on("error", (e) => showToast({ style: Toast.Style.Failure, title: "Neovide failed", message: e.message }));
  child.unref();
  await closeMainWindow();
}

export default function Command() {
  const vault = useMemo(vaultPath, []);
  const notes = useMemo(() => {
    try {
      return listNotes(vault);
    } catch {
      return null;
    }
  }, [vault]);
  const [selected, setSelected] = useState<string | null>(null);

  if (!notes) {
    return (
      <List>
        <List.EmptyView icon={Icon.Warning} title="Vault not found" description={vault} />
      </List>
    );
  }

  // Only the selected note is read; the rest of the list costs one stat each.
  const shown = selected ?? notes[0]?.rel;
  return (
    <List isShowingDetail searchBarPlaceholder="Search notes" onSelectionChange={setSelected}>
      {notes.map((note) => {
        const folder = dirname(note.rel);
        return (
          <List.Item
            key={note.rel}
            id={note.rel}
            icon={Icon.Document}
            title={basename(note.rel, ".md")}
            keywords={note.rel.split("/")}
            detail={
              <List.Item.Detail
                markdown={note.rel === shown ? preview(note.abs) : undefined}
                metadata={
                  <List.Item.Detail.Metadata>
                    <List.Item.Detail.Metadata.Label title="Folder" text={folder === "." ? "/" : folder} />
                    <List.Item.Detail.Metadata.Label title="Modified" text={note.modified.toLocaleString()} />
                  </List.Item.Detail.Metadata>
                }
              />
            }
            actions={
              <ActionPanel>
                <Action title="Open in Neovide" icon={Icon.Code} onAction={() => openInNeovide(vault, note.abs)} />
                <Action.Open
                  title="Open in Obsidian"
                  icon={Icon.Document}
                  target={`obsidian://open?path=${encodeURIComponent(note.abs)}`}
                  shortcut={{ modifiers: ["cmd"], key: "o" }}
                />
                <Action.CopyToClipboard title="Copy Path" content={note.abs} shortcut={Keyboard.Shortcut.Common.Copy} />
                <Action.ShowInFinder path={note.abs} />
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
