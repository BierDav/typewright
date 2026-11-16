import { monaco, type CodeEditor } from "./monaco";

type Fix = { title: string; run: () => void | Promise<void> };

/** Separate hit targets leave the scrollbar usable between diagnostics. */
export function diagnosticMarkers(editor: CodeEditor, fixes: (marker: monaco.editor.IMarker) => Fix[]): monaco.IDisposable {
  const host = editor.getContainerDomNode();
  const strip = document.createElement("div"), popup = document.createElement("div");
  strip.className = "tw-diagnostic-markers";
  popup.className = "tw-diagnostic-popup";
  popup.hidden = true;
  popup.setAttribute("role", "dialog");
  popup.setAttribute("aria-label", "Diagnostics");
  host.append(strip, popup);
  let timer: ReturnType<typeof setTimeout> | undefined;
  let hovered: HTMLButtonElement | undefined;
  function hide() {
    clearTimeout(timer);
    hovered?.classList.remove("hovered");
    hovered = undefined;
    popup.hidden = true;
  }
  const hold = () => clearTimeout(timer);
  const leave = () => { timer = setTimeout(hide, 250); };
  popup.addEventListener("pointerenter", hold);
  popup.addEventListener("pointerleave", leave);
  popup.addEventListener("keydown", event => { if (event.key === "Escape") { hide(); editor.focus(); } });
  function update() {
    hide();
    strip.replaceChildren();
    const model = editor.getModel();
    if (!model) return;
    const layout = editor.getLayoutInfo();
    const width = layout.verticalScrollbarWidth || editor.getOption(monaco.editor.EditorOption.scrollbar).verticalScrollbarSize;
    strip.style.width = `${width}px`;
    const height = layout.height - layout.horizontalScrollbarHeight;
    strip.style.height = `${height}px`;
    const groups = new Map<number, monaco.editor.IMarker[]>();
    for (const marker of monaco.editor.getModelMarkers({ resource: model.uri })) {
      if (marker.severity !== monaco.MarkerSeverity.Error && marker.severity !== monaco.MarkerSeverity.Warning) continue;
      const y = Math.max(4, Math.min(height - 4, editor.getTopForLineNumber(marker.startLineNumber) / Math.max(editor.getScrollHeight(), 1) * height));
      const row = Math.round(y / 9);
      groups.set(row, [...(groups.get(row) ?? []), marker]);
    }
    for (const [row, markers] of groups) {
      const button = document.createElement("button");
      button.className = `tw-diagnostic-marker ${markers.some(m => m.severity === monaco.MarkerSeverity.Error) ? "error" : "warning"}`;
      const y = Math.max(4, Math.min(height - 4, row * 9));
      button.style.top = `${y}px`;
      button.setAttribute("aria-label", markers.map(m => `Line ${m.startLineNumber}: ${m.message}`).join("\n"));
      button.addEventListener("click", () => {
        if (editor.getModel() !== model) return;
        hide();
        const position = { lineNumber: markers[0].startLineNumber, column: markers[0].startColumn };
        editor.setPosition(position);
        editor.revealPositionInCenter(position);
        editor.focus();
      });
      const show = () => {
        hold();
        if (hovered === button) return;
        hide();
        hovered = button;
        button.classList.add("hovered");
        popup.replaceChildren();
        for (const marker of markers) {
          const text = document.createElement("p");
          text.textContent = marker.message;
          popup.append(text);
          for (const fix of fixes(marker)) {
            const action = document.createElement("button");
            action.textContent = fix.title;
            action.addEventListener("click", () => { hide(); void fix.run(); });
            popup.append(action);
          }
        }
        popup.hidden = false;
        popup.style.right = `${width + 4}px`;
        popup.style.top = `${Math.max(4, Math.min(height - popup.offsetHeight - 4, y - popup.offsetHeight / 2))}px`;
      };
      button.addEventListener("pointerenter", show);
      button.addEventListener("focus", show);
      button.addEventListener("pointerleave", leave);
      strip.append(button);
    }
  }
  const subscriptions = [editor.onDidLayoutChange(update), editor.onDidContentSizeChange(update), editor.onDidChangeModel(update),
    monaco.editor.onDidChangeMarkers(uris => { if (uris.some(uri => uri.toString() === editor.getModel()?.uri.toString())) update(); })];
  update();
  return { dispose() { hide(); subscriptions.forEach(s => s.dispose()); strip.remove(); popup.remove(); } };
}
