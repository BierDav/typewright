import { onCleanup, createSignal, For, type JSX, Match, Show, Switch } from "solid-js";
import { alert, copyText, isMac, openSpace, prompt, setOverlay, showHistory, showRecentlyDeleted, toggleSpaces, setSpacesOpen } from "~/lib/app";
import { setSettings, settings } from "~/lib/settings";
import * as commands from "~/lib/commands";
import { pickFiles } from "~/lib/drop";
import { isPreviewable, mimeType } from "~/lib/kinds";
import { cleanName, download, renameSpace, spacePath, zipSpace } from "~/lib/spaces";
import * as fs from "~/lib/storage";
import * as syncService from "~/lib/sync";
import { type FileNode, PREVIEW_NEXT, Workspace } from "~/lib/workspace";
import { ArrowUpRight, BookOpen, ChevronRight, Copy, Download, Ellipsis, Eye, EyeOff, File, FileCode, FileImage, FilePlus, FileSearch, FileText, Files, Folder, FolderPlus, History, Link, Move, Pencil, Pin, Plus, SquareStack, Trash2, Type, Upload, UserPlus } from "./icons";
import { SidebarToggle } from "./Sidebar";
import { type MenuItem, showMenu } from "./Menu";
import { SyncBadge } from "./SyncBadge";

import { FILE_DRAG as DRAG_TYPE, FILE_ORIGIN, acceptsFiles, dropFiles } from "~/lib/fileDrop";

function NodeIcon(props: { node: FileNode }): JSX.Element {
  return (
    <Switch fallback={<File size={15} />}>
      <Match when={props.node.children}>
        <Folder size={15} class="folder-icon" />
        <ChevronRight size={13} class="chevron" />
      </Match>
      <Match when={props.node.kind === "typst"}>
        <span class="badge-icon typst">t</span>
      </Match>
      <Match when={props.node.kind === "text" && /\.(md|markdown)$/i.test(props.node.name)}>
        <span class="badge-icon markdown">m</span>
      </Match>
      <Match when={props.node.kind === "image"}>
        <FileImage size={15} />
      </Match>
      <Match when={props.node.kind === "font"}>
        <Type size={15} />
      </Match>
      <Match when={/\.bib$/i.test(props.node.name)}>
        <BookOpen size={15} />
      </Match>
      <Match when={/\.pdf$/i.test(props.node.name)}>
        <FileText size={15} />
      </Match>
      <Match when={props.node.kind === "text"}>
        <FileCode size={15} />
      </Match>
    </Switch>
  );
}

export default function FileSidebar(props: { workspace: Workspace }) {
  const ws = props.workspace;
  const [dropTarget, setDropTarget] = createSignal<string | null>(null);

  async function newFile(dir = "") {
    const name = await prompt(`New File in ${dir || ws.name}`, "", "Create", undefined, "Name, e.g. chapter.typ");
    if (name !== null) await ws.createFile(dir, name);
  }

  async function newFolder(dir = "") {
    const name = await prompt(`New Folder in ${dir || ws.name}`, "", "Create", undefined, "Folder name");
    if (name !== null) await ws.createFolder(dir, name);
  }

  async function upload(dir = "") {
    const files = await pickFiles();
    if (files.length) await ws.importFiles(dir, files);
  }

  async function rename(node: FileNode) {
    const name = await prompt(`Rename ${node.name}`, node.name, "Rename");
    if (name !== null) await ws.rename(node.path, name);
    focusTree();
  }

  async function moveTo(node: FileNode) {
    setOverlay({ type: "palette", page: `move:${node.path}` });
  }

  /** No confirmation: deleting commits, and undo or Recently Deleted brings it back. */
  async function remove(node: FileNode) {
    await ws.delete(node.path);
    focusTree();
  }

  let tree: HTMLDivElement | undefined;
  let upTimer: ReturnType<typeof setTimeout> | undefined;
  const cancelUp = () => { clearTimeout(upTimer); upTimer = undefined; };
  onCleanup(cancelUp);
  function hoverUp(event: DragEvent) {
    if (!acceptsFiles(event.dataTransfer)) return;
    event.preventDefault();
    if (!upTimer) upTimer = setTimeout(() => { setSpacesOpen(true); upTimer = undefined; }, 600);
  }

  /** After a change made in the tree, ⌘Z there undoes it. */
  function focusTree() {
    tree?.focus({ preventScroll: true });
  }

  function onTreeKey(event: KeyboardEvent) {
    const mod = isMac ? event.metaKey : event.ctrlKey;
    if (!mod || event.altKey) return;
    const redo = (event.code === "KeyZ" && event.shiftKey) || (!isMac && event.code === "KeyY");
    if (event.code !== "KeyZ" && !redo) return;
    event.preventDefault();
    event.stopPropagation();
    void (redo ? ws.fileUndo.redo() : ws.fileUndo.undo());
  }

  async function save(node: FileNode) {
    if (node.children) {
      // Folders download as a zip of their files.
      const { zipSync } = await import("fflate");
      const files: Record<string, Uint8Array> = {};
      for (const entry of await fs.walk(fs.join(ws.root, node.path))) {
        if (entry.kind === "file") files[`${node.name}/${entry.path}`] = (await fs.readFile(fs.join(ws.root, node.path, entry.path)))!;
      }
      download(`${node.name}.zip`, zipSync(files), "application/zip");
    } else {
      const bytes = await fs.readFile(fs.join(ws.root, node.path));
      if (bytes) download(node.name, bytes, mimeType(node.path));
    }
  }

  function menuFor(node: FileNode): MenuItem[] {
    const dir = node.children ? node.path : fs.dirname(node.path);
    const items: MenuItem[] = [];
    if (!node.children) items.push({ label: "Open", icon: ArrowUpRight, action: () => void ws.select(node.path) });
    if (isPreviewable(node.path)) {
      const previewed = ws.state.preview === node.path;
      items.push({
        label: previewed ? PREVIEW_NEXT[ws.state.previewMode] : "Preview",
        icon: previewed ? (ws.state.previewMode === "following" ? Pin : EyeOff) : Eye,
        action: () => togglePreview(node.path),
      });
    }
    if (node.kind === "typst") items.push({ label: "Find Usages", icon: FileSearch, action: () => setOverlay({ type: "palette", page: `usages:${node.path}` }) });
    if (!node.children) items.push({ label: "Show History…", icon: History, action: () => showHistory(ws.repoPath(node.path)) });
    items.push(
      { separator: true },
      { label: "New File Here…", icon: FilePlus, action: () => void newFile(dir) },
      { label: "New Folder Here…", icon: FolderPlus, action: () => void newFolder(dir) },
      { label: "Upload Files Here…", icon: Upload, action: () => void upload(dir) },
      { separator: true },
      { label: "Rename…", icon: Pencil, action: () => void rename(node) },
      { label: "Move To…", icon: Move, action: () => void moveTo(node) },
      { label: "Copy Relative Path", icon: Copy, action: () => void copyText(node.path, "Path copied") },
      { label: node.children ? "Download as Zip" : "Download", icon: Download, action: () => void save(node) },
      { label: "Duplicate", icon: Files, action: () => void ws.duplicate(node.path).then(focusTree) },
      { separator: true },
    );
    if (node.children) items.push({ label: "Show Recently Deleted in This Folder", icon: Trash2, action: () => showRecentlyDeleted(ws.repoPath(node.path)) });
    items.push(
      { label: "Share…", icon: UserPlus, disabled: !syncService.isRunning(), action: () => void commands.share(ws.repoPath(node.path)) },
      { separator: true },
      { label: "Delete", icon: Trash2, destructive: true, action: () => void remove(node) },
    );
    return items;
  }

  function spaceMenu(): MenuItem[] {
    return [
      { label: "New File…", icon: FilePlus, action: () => void newFile() },
      { label: "New Folder…", icon: FolderPlus, action: () => void newFolder() },
      { label: "Upload Files…", icon: Upload, action: () => void upload() },
      {
        label: "Upload Folder…",
        icon: Upload,
        action: async () => {
          const files = await pickFiles({ directory: true });
          if (files.length) await ws.importFiles("", files);
        },
      },
      { separator: true },
      { label: "Rename Space…", icon: Pencil, action: () => void renameCurrentSpace(ws) },
      { label: "Show Recently Deleted", icon: Trash2, action: () => showRecentlyDeleted(ws.folder) },
      { label: "Download Space as Zip", icon: Download, action: async () => download(`${ws.folder}.zip`, await zipSpace(ws.folder), "application/zip") },
      { separator: true },
      { label: "Share…", icon: UserPlus, disabled: !syncService.isRunning(), action: () => void commands.share(ws.folder) },
    ];
  }

  async function onDrop(event: DragEvent, dir: string) {
    event.preventDefault();
    event.stopPropagation();
    setDropTarget(null);
    cancelUp();
    if (event.dataTransfer) await dropFiles(event.dataTransfer, ws.folder, dir);
    focusTree();
  }

  function dropProps(dir: string) {
    return {
      onDragOver: (e: DragEvent) => {
        e.preventDefault();
        e.stopPropagation();
        setDropTarget(dir);
      },
      onDragLeave: () => setDropTarget((t) => (t === dir ? null : t)),
      onDrop: (e: DragEvent) => void onDrop(e, dir),
    };
  }

  function togglePreview(path: string) {
    ws.togglePreview(path);
    if (settings.split === 0) setSettings("split", 0.5);
  }

  function Row(rowProps: { node: FileNode; depth: number }): JSX.Element {
    const node = rowProps.node;
    const open = () => ws.state.expanded.includes(node.path);
    const previewed = () => ws.state.preview === node.path;
    const folderDrop = node.children ? dropProps(node.path) : dropProps(fs.dirname(node.path));
    return (
      <>
        <div
          class="tree-row"
          classList={{
            selected: ws.state.selected === node.path,
            folder: !!node.children,
            open: open(),
            "drop-target": !!node.children && dropTarget() === node.path,
          }}
          style={{ "padding-left": `${10 + rowProps.depth * 14}px` }}
          draggable={true}
          onDragStart={(e) => {
            e.stopPropagation();
            e.dataTransfer?.setData(DRAG_TYPE, node.path);
            e.dataTransfer?.setData(FILE_ORIGIN, ws.folder);
            if (e.dataTransfer) e.dataTransfer.effectAllowed = "move";
          }}
          {...folderDrop}
          onClick={() => (node.children ? ws.toggleExpanded(node.path) : void ws.select(node.path))}
          onDblClick={() => !node.children && ws.previewSelected(node.path)}
          onContextMenu={(e) => showMenu(e, menuFor(node))}
          title={node.path}
        >
          <span class="row-icon">
            <NodeIcon node={node} />
          </span>
          <span class="tree-name">{node.name}</span>
          <SyncBadge path={ws.repoPath(node.path)} />
          <Show when={node.children}>
            <button class="row-action" title="More" onClick={(e) => showMenu(e, menuFor(node))}>
              <Ellipsis size={14} />
            </button>
          </Show>
          <Show when={!node.children && isPreviewable(node.path)}>
            <button
              class="row-action"
              classList={{ active: previewed() }}
              title={previewed() ? PREVIEW_NEXT[ws.state.previewMode] : "Preview this file"}
              onClick={(e) => {
                e.stopPropagation();
                togglePreview(node.path);
              }}
            >
              <Show when={previewed() && ws.state.previewMode === "pinned"} fallback={<Eye size={14} />}>
                <Pin size={14} />
              </Show>
            </button>
          </Show>
        </div>
        <Show when={node.children && open()}>
          <div class="tree-children">
            <For each={node.children}>{(child) => <Row node={child} depth={rowProps.depth + 1} />}</For>
          </div>
        </Show>
      </>
    );
  }

  function createMenu(): MenuItem[] {
    return [
      { label: "New File…", icon: FilePlus, action: () => void newFile() },
      { label: "New Folder…", icon: FolderPlus, action: () => void newFolder() },
      { separator: true },
      { label: "Upload Files…", icon: Upload, action: () => void upload() },
      {
        label: "Upload Folder…",
        icon: Upload,
        action: async () => {
          const files = await pickFiles({ directory: true });
          if (files.length) await ws.importFiles("", files);
        },
      },
    ];
  }

  return (
    <div class="sidebar-content">
      <header class="sidebar-header" onDragEnter={hoverUp} onDragOver={hoverUp} onDragLeave={(e) => { if (!e.currentTarget.contains(e.relatedTarget as Node | null)) cancelUp(); }} onDrop={cancelUp}>
        <div class="space-header" classList={{ "drop-target": dropTarget() === "" }} {...dropProps("")} onContextMenu={(e) => showMenu(e, spaceMenu())}>
          <button class="space-title" title="Spaces" onClick={() => toggleSpaces()} onDblClick={() => void renameCurrentSpace(ws)}>
            <span class="row-icon">
              <Folder size={15} class="filled" />
            </span>
            <span class="tree-name">{ws.name}</span>
          </button>
          <SyncBadge path={ws.folder} />
          <button class="row-action" title="More" onClick={(e) => showMenu(e, spaceMenu())}>
            <Ellipsis size={14} />
          </button>
        </div>
      </header>
      <div
        class="tree"
        ref={tree}
        tabIndex={-1}
        aria-label="Files"
        {...dropProps("")}
        onKeyDown={onTreeKey}
        onMouseDown={() => focusTree()}
        onContextMenu={(e) => showMenu(e, spaceMenu())}
      >
        <For each={ws.state.tree}>{(node) => <Row node={node} depth={0} />}</For>
        <Show when={ws.state.loaded && ws.state.tree.length === 0}>
          <div class="empty-state small">
            <p class="secondary">No files yet. Drop files here or create one.</p>
          </div>
        </Show>
      </div>
      <footer class="sidebar-footer">
        <button class="round-button" title={`Spaces (${isMac ? "⇧⌘S" : "Ctrl+Shift+S"})`} onClick={() => toggleSpaces()}>
          <SquareStack size={15} />
        </button>
        <SidebarToggle />
        <div class="spacer" />
        <button class="round-button" title="New file or folder" onClick={(e) => showMenu(e, createMenu())}>
          <Plus size={16} />
        </button>
      </footer>
    </div>
  );
}

export async function renameCurrentSpace(ws: Workspace) {
  const name = await prompt(`Rename “${ws.folder}”`, ws.folder, "Rename");
  const clean = name ? cleanName(name) : "";
  if (!clean || clean === ws.folder) return;
  if (await fs.exists(spacePath(clean))) return alert(`There's already a space named “${clean}”.`);
  await ws.flushSaves();
  const old = ws.folder;
  openSpace(null);
  // Sync follows the move (`renameSpace` reports it), so the share never looks deleted.
  const renamed = await renameSpace(old, clean);
  if (renamed) Workspace.renameState(old, renamed);
  openSpace(renamed ?? old);
}
