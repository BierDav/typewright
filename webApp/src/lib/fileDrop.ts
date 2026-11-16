import { alert, workspace } from "./app";
import * as fs from "./storage";
import { readDrop } from "./drop";
import { importFiles, spacePath } from "./spaces";
import * as jj from "./jj";

export const FILE_DRAG = "application/x-typewright-path";
export const FILE_ORIGIN = "application/x-typewright-space";

export function acceptsFiles(data: DataTransfer | null): boolean {
  return !!data && (data.types.includes(FILE_DRAG) || data.types.includes("Files"));
}

export async function dropFiles(data: DataTransfer, folder: string, dir = "") {
  const path = data.getData(FILE_DRAG);
  const origin = data.getData(FILE_ORIGIN);
  const active = workspace();
  if (path) {
    if (!origin || origin === folder) {
      if (active?.folder === folder) await active.move(path, dir);
      return;
    }
    if (!active || [origin, folder, ...path.split("/"), ...dir.split("/")].some(p => p === ".." || p === ".") || origin.includes("/") || folder.includes("/")) return;
    const from = fs.join(origin, path), to = fs.join(folder, dir, fs.basename(path));
    if (await fs.exists(spacePath(folder, fs.join(dir, fs.basename(path))))) return alert("An item with that name already exists.");
    await active.fileUndo.perform({ kind: "transfer", from, to }, `Move “${fs.basename(path)}”`, `Move ${from} to ${to}`);
  } else {
    const files = await readDrop(data);
    if (active?.folder === folder) await active.importFiles(dir, files);
    else {
      await importFiles(folder, dir, files);
      await jj.commit(`Add files to ${folder}`);
    }
  }
}
