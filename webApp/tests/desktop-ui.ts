// Usage: bun tests/desktop-ui.ts [vite URL]; a fresh profile exercises desktop-facing UI in both engines.
import { chromium, webkit } from "playwright-core";
import { strict as assert } from "node:assert";
import * as fs from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

for (const engine of [chromium, webkit]) {
  const library = await fs.mkdtemp(join(tmpdir(), "typewright-ui-"));
  await fs.mkdir(join(library, "Spaces"));
  const browser = await engine.launch({ headless: true });
  const nativeButtonRects: { x: number; y: number; width: number; height: number }[] = [];
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 820 } });
    await page.exposeFunction("nativeInvoke", async (command: string, args: any) => {
      const path = (rel: string) => join(library, rel.replace(/^spaces(?=\/|$)/, "Spaces"));
      if (command === "disk_write") { await fs.writeFile(path(args.path), new Uint8Array(args.data)); return; }
      if (command === "disk_read") return Array.from(await fs.readFile(path(args.path)));
      if (command === "disk_op") {
        const target = path(args.path);
        switch (args.op) {
          case "stat": { const info = await fs.stat(target).catch(() => null); return info ? { dir: info.isDirectory(), size: info.size, mtime: info.mtimeMs } : null; }
          case "list": return (await fs.readdir(target, { withFileTypes: true })).map(e => ({ name: e.name, dir: e.isDirectory() }));
          case "write": await fs.writeFile(target, new Uint8Array(args.data)); break;
          case "mkdir": await fs.mkdir(target, { recursive: true }); break;
          case "remove": await fs.rm(target, { recursive: args.recursive }); break;
          case "rename": await fs.rename(target, path(args.to)); break;
        }
      }
      if (command === "hover_buttons") { nativeButtonRects.push(args); return; }
      if (command === "package_links") return [];
      if (command === "repository") return { ok: true, value: args.request.op === "open" ? { mode: "native" } : args.request.fn === "twj_conflicts" ? [] : null, written: [] };
      return null;
    });
    await page.addInitScript((library) => {
      const w = window as any;
      w.__TYPEWRIGHT_NATIVE__ = { library, platform: "darwin", nativeScroll: true };
      const callbacks = new Map<number, Function>(), events = new Map<string, number>();
      let next = 0;
      w.__TAURI_EVENT_PLUGIN_INTERNALS__ = { unregisterListener() {} };
      w.__TAURI_INTERNALS__ = {
        transformCallback: (callback: Function) => { callbacks.set(++next, callback); return next; },
        unregisterCallback: (id: number) => callbacks.delete(id),
        invoke: async (command: string, args: any, options: any) => {
          if (command === "disk_write") args = { path: decodeURIComponent(options.headers["x-typewright-path"]), data: Array.from(args) };
          if (command === "plugin:event|listen") { events.set(args.event, args.handler); return ++next; }
          if (command === "plugin:event|unlisten") return;
          const result = await w.nativeInvoke(command, args);
          return command === "disk_read" ? new Uint8Array(result).buffer : result;
        },
      };
      w.sendNativeEvent = (event: string, payload: unknown) => callbacks.get(events.get(event)!)?.({ event, payload });
    }, library);
    const errors: string[] = [];
    page.on("console", msg => { if (msg.type() === "error") console.error(msg.text()); });
    page.on("pageerror", (error) => { errors.push(error.message); console.error(error.message); });
    await page.goto(process.argv[2] ?? "http://localhost:5393/");
    await page.waitForSelector(".app.ready");
    await page.evaluate(async () => {
      const { monaco, applyTheme } = await import(String("/src/lib/editor/monaco.ts"));
      const { carets } = await import(String("/src/lib/editor/carets.ts"));
      const { connectedSelection } = await import(String("/src/lib/editor/selection.ts"));
      const host = document.createElement("div");
      host.id = "test-editor";
      host.style.cssText = "position:fixed;inset:100px;z-index:100";
      document.body.append(host);
      applyTheme(true);
      const editor = monaco.editor.create(host, { value: "ab\n\ncdef", language: "plaintext", fontSize: 14, multiCursorModifier: "ctrlCmd", roundedSelection: false, minimap: { enabled: false } });
      carets(editor, () => {});
      connectedSelection(editor);
      (window as any).testEditor = editor;
      editor.focus();
    });
    const pos = await page.evaluate(async () => {
      const editor = (window as any).testEditor;
      const host = editor.getContainerDomNode().getBoundingClientRect();
      const a = editor.getScrolledVisiblePosition({ lineNumber: 1, column: 3 })!;
      const b = editor.getScrolledVisiblePosition({ lineNumber: 3, column: 5 })!;
      return { x: host.left + Math.max(a.left, b.left) + 30, y: host.top + a.top + a.height / 2, endY: host.top + b.top + b.height / 2 };
    });
    await page.keyboard.down("Alt");
    await page.mouse.move(pos.x, pos.y);
    await page.mouse.down();
    await page.mouse.move(pos.x + 30, pos.endY, { steps: 8 });
    await page.mouse.up();
    await page.keyboard.up("Alt");
    await page.waitForFunction(() => (window as any).testEditor.getSelections().length === 3);
    const ends = await page.evaluate(async () => {
      const editor = (window as any).testEditor;
      return editor.getSelections()!.map((s: any) => [s.positionLineNumber, s.positionColumn]).sort((a: number[], b: number[]) => a[0] - b[0]);
    });
    assert.deepEqual(ends, [[1, 3], [2, 1], [3, 5]], `${engine.name()} empty rectangle`);
    await page.evaluate(async () => {
      const { monaco } = await import(/* @vite-ignore */ String("/src/lib/editor/monaco.ts"));
      (window as any).testEditor.setSelections([new monaco.Selection(1, 1, 1, 3), new monaco.Selection(2, 1, 3, 3)]);
    });
    await page.waitForFunction(() => !!document.querySelector(".tw-selection-shape path")?.getAttribute("d"));
    assert.equal(await page.locator(".tw-selection-shape path").evaluate((path) => getComputedStyle(path).fill), "rgba(128, 128, 128, 0.4)");
    const pixel = await page.locator("#test-editor .selected-text").last().evaluate(node => {
      const box = node.getBoundingClientRect();
      return { x: Math.round(box.left + box.width / 2), y: Math.round(box.bottom - 2) };
    });
    const png = (await page.screenshot()).toString("base64");
    const rendered = await page.evaluate(async ({ png, pixel }) => {
      const image = new Image();
      image.src = `data:image/png;base64,${png}`;
      await image.decode();
      const canvas = document.createElement("canvas");
      canvas.width = image.width; canvas.height = image.height;
      const context = canvas.getContext("2d")!;
      context.drawImage(image, 0, 0);
      return [...context.getImageData(pixel.x, pixel.y, 1, 1).data];
    }, { png, pixel });
    assert.ok(rendered[0] > 80 && rendered[0] < 245 && rendered[0] === rendered[1], "gray selection paints above the editor background");
    await page.evaluate(async () => {
      const { diagnosticMarkers } = await import(String("/src/lib/editor/diagnosticMarkers.ts"));
      const { monaco } = await import(String("/src/lib/editor/monaco.ts"));
      const editor = (window as any).testEditor;
      editor.updateOptions({ scrollbar: { verticalScrollbarSize: 10 }, overviewRulerLanes: 0 });
      const model = monaco.editor.createModel(editor.getValue(), "plaintext");
      editor.setModel(null);
      (window as any).markerOverlay = diagnosticMarkers(editor, () => [{ title: "Test fix", run: () => { (window as any).fixApplied = true; } }]);
      editor.setModel(model);
      monaco.editor.setModelMarkers(editor.getModel(), "test", [{ startLineNumber: 3, startColumn: 2, endLineNumber: 3, endColumn: 4, message: "Test incident", severity: monaco.MarkerSeverity.Error }]);
    });
    const marker = page.locator("#test-editor .tw-diagnostic-marker");
    await marker.waitFor();
    assert.equal(await marker.evaluate(el => el.getBoundingClientRect().width), 10);
    await marker.hover();
    await page.locator(".tw-diagnostic-popup").filter({ hasText: "Test incident" }).waitFor();
    await page.getByRole("button", { name: "Test fix", exact: true }).click();
    assert.equal(await page.evaluate(() => (window as any).fixApplied), true);
    await marker.click();
    assert.deepEqual(await page.evaluate(() => { const p = (window as any).testEditor.getPosition(); return [p.lineNumber, p.column]; }), [3, 2]);
    await page.evaluate(() => (window as any).markerOverlay.dispose());
    if (process.env.TYPEWRIGHT_UI_SCREENSHOT) await page.screenshot({ path: `${process.env.TYPEWRIGHT_UI_SCREENSHOT}-${engine.name()}.png` });
    await page.evaluate(async () => {
      (window as any).testEditor.dispose();
      document.getElementById("test-editor")!.remove();
      (await import(String("/src/lib/app.ts"))).showSettings("packages");
    });
    await page.getByText("Installed", { exact: true }).waitFor().catch(async error => {
      console.error("Settings at timeout:", await page.locator("body").innerText());
      throw error;
    });
    await page.evaluate(async () => {
      const app = await import(String("/src/lib/app.ts"));
      const spaces = await import(String("/src/lib/spaces.ts"));
      app.closeSettings();
      app.openSpace(await spaces.createSpace("Gesture test"));
    });
    const rect = await page.locator(".sidebar").boundingBox();
    assert.ok(rect);
    await page.waitForTimeout(400);
    assert.equal(await page.locator(".window-control").count(), 0, "Only AppKit renders window buttons");
    const anchor = await page.locator(".window-controls").boundingBox();
    assert.ok(anchor);
    const nativeRect = nativeButtonRects.at(-1)!;
    assert.ok(Math.abs(nativeRect.x - anchor.x) < 1 && Math.abs(nativeRect.y - anchor.y) < 1);
    assert.equal(nativeRect.width, anchor.width);
    assert.equal(nativeRect.height, anchor.height);
    const send = (phase: number, dx = 0, momentum = 0) => page.evaluate((event) => (window as any).sendNativeEvent("scroll-phase", event), { phase, momentum, dx, dy: 0, x: rect.x + 30, y: rect.y + 100 });
    await send(1);
    for (const delta of [50, 20, 10, 5]) await send(4, delta);
    await page.waitForTimeout(200);
    assert.notEqual(await page.evaluate(async () => (await import(String("/src/lib/app.ts"))).swipe()), null, "decreasing deltas and a pause are not a release");
    await send(2);
    await page.waitForTimeout(200);
    assert.notEqual(await page.evaluate(async () => (await import(String("/src/lib/app.ts"))).swipe()), null, "stationary fingers keep holding the sidebar");
    await send(8);
    assert.equal(await page.evaluate(async () => (await import(String("/src/lib/app.ts"))).swipe()), null);

    await page.evaluate(async () => {
      const settings = await import(String("/src/lib/settings.ts"));
      const app = await import(String("/src/lib/app.ts"));
      const storage = await import(String("/src/lib/storage.ts"));
      const spaces = await import(String("/src/lib/spaces.ts"));
      app.closeSpaces();
      settings.setSettings("sidebarVisible", false);
      await storage.writeFile(spaces.spacePath(app.workspace()!.folder, "transfer.txt"), new TextEncoder().encode("Cross-space text"));
      await app.workspace()!.reloadTree();
      await spaces.createSpace("Destination", false);
      window.dispatchEvent(new CustomEvent("desktop-pointer", { detail: { x: 3, y: 160 } }));
    });
    await page.waitForFunction(() => document.querySelector(".sidebar")!.classList.contains("shown"));
    const card = await page.locator(".sidebar").boundingBox();
    assert.ok(card);
    await page.mouse.move(card.x + card.width + 12, card.y + 160);
    await page.waitForTimeout(450);
    assert.ok(await page.locator(".sidebar").evaluate(el => el.classList.contains("shown")), "Invisible right buffer holds the card open");
    await page.evaluate(() => {
      const data = new DataTransfer();
      const row = [...document.querySelectorAll<HTMLElement>(".sidebar-layer.files .tree-row")].find(el => el.title === "transfer.txt")!;
      row.dispatchEvent(new DragEvent("dragstart", { bubbles: true, dataTransfer: data }));
      (window as any).fileTransfer = data;
      const tree = document.querySelector(".sidebar-layer.files .tree")!;
      tree.dispatchEvent(new DragEvent("dragover", { bubbles: true, cancelable: true, dataTransfer: data }));
      if (tree.classList.contains("drop-target")) throw new Error("Root drops must not highlight the whole file tree");
      document.querySelector(".sidebar-layer.files .sidebar-header")!.dispatchEvent(new DragEvent("dragenter", { bubbles: true, cancelable: true, dataTransfer: data }));
    });
    await page.waitForFunction(async () => (await import(String("/src/lib/app.ts"))).spacesOpen());
    await page.waitForTimeout(400);
    await page.evaluate(() => {
      const row = [...document.querySelectorAll<HTMLElement>(".space-row")].find(el => el.textContent?.includes("Destination"))!;
      row.dispatchEvent(new DragEvent("dragover", { bubbles: true, cancelable: true, dataTransfer: (window as any).fileTransfer }));
      row.dispatchEvent(new DragEvent("drop", { bubbles: true, cancelable: true, dataTransfer: (window as any).fileTransfer }));
    });
    await page.waitForFunction(async () => {
      const fs = await import(String("/src/lib/storage.ts"));
      return await fs.exists("spaces/Destination/transfer.txt") && !await fs.exists("spaces/Gesture test/transfer.txt");
    });
    await page.evaluate(async () => { const app = await import(String("/src/lib/app.ts")); await app.workspace()!.fileUndo.undo(); });
    await page.waitForFunction(async () => {
      const fs = await import(String("/src/lib/storage.ts"));
      return await fs.exists("spaces/Gesture test/transfer.txt") && !await fs.exists("spaces/Destination/transfer.txt");
    });
    // Docked dev tools resize the viewport; both transitions must leave the editor usable.
    await page.setViewportSize({ width: 850, height: 620 });
    await page.setViewportSize({ width: 1280, height: 820 });
    await page.evaluate(async () => { (await import(/* @vite-ignore */ String("/src/lib/app.ts"))).closeSettings(); });
    await page.waitForSelector(".sidebar");
    assert.deepEqual(errors, [], `${engine.name()} page errors`);
    console.log(`${engine.name()}: editor gestures, diagnostic interactions, sidebar hover, cross-space move/undo and resize passed`);
  } finally { await browser.close(); await fs.rm(library, { recursive: true }); }
}
