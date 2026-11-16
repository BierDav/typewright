import { isMac } from "../app";
import { settings, setSettings } from "../settings";
import { type CodeEditor, monaco } from "./monaco";

export function wrapGuide(editor: CodeEditor): monaco.IDisposable {
  const host = editor.getContainerDomNode();
  let dragging = false;
  let pointer: PointerEvent | null = null;
  let modifier = false;
  const highlight = () => host.classList.toggle("tw-wrap-guide-active", dragging || !!pointer && near(pointer));

  const width = () => editor.getOption(monaco.editor.EditorOption.fontInfo).typicalHalfwidthCharacterWidth;
  const column = (event: PointerEvent) => (event.clientX - host.getBoundingClientRect().left
    - editor.getLayoutInfo().contentLeft + editor.getScrollLeft()) / width();
  const near = (event: PointerEvent) => settings.wrapGuide && modifier
    && Math.abs(column(event) - settings.wrapColumn) * width() <= 6;
  const down = (event: PointerEvent) => {
    pointer = event;
    modifier = (isMac ? event.metaKey : event.ctrlKey) && !event.altKey && !event.shiftKey;
    if (event.button !== 0 || !near(event)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    dragging = true;
    host.setPointerCapture(event.pointerId);
    highlight();
  };
  const move = (event: PointerEvent) => {
    pointer = event;
    modifier = (isMac ? event.metaKey : event.ctrlKey) && !event.altKey && !event.shiftKey;
    highlight();
    if (!dragging) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    setSettings("wrapColumn", Math.max(20, Math.min(400, Math.round(column(event)))));
  };
  const up = (event: PointerEvent) => {
    if (!dragging) return;
    dragging = false;
    highlight();
    if (host.hasPointerCapture(event.pointerId)) host.releasePointerCapture(event.pointerId);
    event.stopImmediatePropagation();
  };
  const keys = (event: KeyboardEvent) => {
    modifier = (isMac ? event.metaKey : event.ctrlKey) && !event.altKey && !event.shiftKey;
    highlight();
  };
  const leave = () => { pointer = null; highlight(); };
  const blur = () => { pointer = null; modifier = false; dragging = false; highlight(); };
  const changes = editor.onDidChangeConfiguration(highlight);
  window.addEventListener("keydown", keys);
  window.addEventListener("keyup", keys);
  window.addEventListener("blur", blur);
  host.addEventListener("pointerleave", leave);
  host.addEventListener("pointerdown", down, true);
  host.addEventListener("pointermove", move, true);
  host.addEventListener("pointerup", up, true);
  host.addEventListener("pointercancel", up, true);
  host.addEventListener("lostpointercapture", up);
  return { dispose() {
    host.removeEventListener("pointerdown", down, true);
    host.removeEventListener("pointermove", move, true);
    host.removeEventListener("pointerup", up, true);
    host.removeEventListener("pointercancel", up, true);
    host.removeEventListener("lostpointercapture", up);
    changes.dispose();
    window.removeEventListener("keydown", keys);
    window.removeEventListener("keyup", keys);
    window.removeEventListener("blur", blur);
    host.removeEventListener("pointerleave", leave);
    host.classList.remove("tw-wrap-guide-active");
  } };
}
