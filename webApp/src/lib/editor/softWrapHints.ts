import { type CodeEditor, monaco } from "./monaco";

/** Marks both sides of soft wraps on the caret's logical lines, as in the Mac editor. */
export function softWrapHints(editor: CodeEditor): monaco.IDisposable {
  const host = editor.getContainerDomNode();
  const layer = document.createElement("div");
  layer.className = "tw-soft-wrap-hints";
  layer.setAttribute("aria-hidden", "true");
  host.append(layer);
  let frame = 0;
  function draw() {
    frame = 0;
    const model = editor.getModel();
    const active = new Set(editor.getSelections()?.map((s) => s.positionLineNumber));
    const origin = host.getBoundingClientRect();
    const left = origin.left + editor.getLayoutInfo().contentLeft;
    const markers: SVGSVGElement[] = [];
    for (const row of host.querySelectorAll<HTMLElement>(".view-line")) {
      const box = row.getBoundingClientRect();
      if (box.bottom <= origin.top || box.top >= origin.bottom) continue;
      const position = editor.getTargetAtClientPoint(left + 1, box.top + box.height / 2)?.position;
      if (!model || !position || !active.has(position.lineNumber)) continue;
      const first = editor.getScrolledVisiblePosition({ lineNumber: position.lineNumber, column: 1 });
      const last = editor.getScrolledVisiblePosition({ lineNumber: position.lineNumber, column: model.getLineMaxColumn(position.lineNumber) });
      const y = box.top - origin.top;
      const range = document.createRange();
      range.selectNodeContents(row);
      const text = range.getBoundingClientRect();
      const add = (x: number, continues: boolean) => {
        const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
        svg.setAttribute("viewBox", "0 0 9 14");
        svg.style.left = x + "px";
        svg.style.top = y + (box.height - 14) / 2 + "px";
        const path = document.createElementNS(svg.namespaceURI, "path");
        path.setAttribute("d", "M4.3 3.1 C7.9 -1.1 10.1 1.7 7 5 L.7 12.6 M.7 6.7 V12.6 H5.6");
        if (continues) path.setAttribute("transform", "translate(9 0) scale(-1 1)");
        svg.append(path);
        markers.push(svg);
      };
      if (first && first.top < y - 1) add(Math.max(left - origin.left - 10, text.left - origin.left - 10), true);
      if (last && last.top > y + 1) add(text.right - origin.left + 1, false);
    }
    layer.replaceChildren(...markers);
  }
  const schedule = () => { frame ||= requestAnimationFrame(draw); };
  const listeners = [
    editor.onDidChangeCursorSelection(schedule), editor.onDidScrollChange(schedule),
    editor.onDidLayoutChange(schedule), editor.onDidChangeModel(schedule),
    editor.onDidChangeModelContent(schedule), editor.onDidChangeConfiguration(schedule),
  ];
  // Monaco can render after its model events, including when folding or concealing changes.
  const observer = new MutationObserver((records) => {
    if (records.some((r) => r.target !== layer && !layer.contains(r.target))) schedule();
  });
  observer.observe(host, { subtree: true, childList: true, attributes: true });
  schedule();
  return { dispose() {
    observer.disconnect();
    listeners.forEach((listener) => listener.dispose());
    cancelAnimationFrame(frame);
    layer.remove();
  } };
}
