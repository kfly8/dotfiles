// What the panel and both dialogs share.

import { div } from "gpui-kit";
import { openOverlay, closeOverlay, props, shared, setShared, theme } from "herdr";

export const TEXT = 13;
export const SMALL = 11;

const SPLIT = "edited.split"; // shared: whether changes are shown side by side
const WIDTH = { unified: 1000, split: 1360 }; // of a dialog

export const isSplit = () => !!shared(SPLIT);

// A dialog of this mod: with { path } for a file, with { pull } for a pull request.
export function openDialog(props, split = isSplit()) {
  openOverlay({ mod: "edited", props, kind: "dialog", width: WIDTH[split ? "split" : "unified"], height: 0.92 });
}

// Side by side needs a wider dialog, and an open one cannot be resized.
function layOut(split, view) {
  if (split === isSplit()) return;
  setShared(SPLIT, split);
  const { overlay, ...rest } = props() ?? {};
  if (!overlay) return;
  closeOverlay(overlay);
  openDialog({ ...rest, view }, split);
}

export function button(id, label, onClick, active = false) {
  const t = theme();
  return div()
    .id(id)
    .flex_none()
    .px(9)
    .py(3)
    .rounded(6)
    .border(1)
    .border_color(t.border)
    .bg(active ? t.selected : t.surface)
    .text_color(active ? t.foreground : t.muted)
    .text_size(SMALL)
    .hover((s) => s.bg(t.hover))
    .on_click((_event, cx) => onClick(cx))
    .child(label);
}

export const space = () => div().w(8).flex_none();

// How much was changed, and the choice of how to show it.
export function changeButtons({ added, removed }, view) {
  const t = theme();
  return [
    div().flex_none().text_size(12).font_semibold().text_color(t.ansi2).child(`+${added}`),
    div().flex_none().mr(6).text_size(12).font_semibold().text_color(t.ansi1).child(`−${removed}`),
    button("unified", "1 列", () => layOut(false, view), !isSplit()),
    button("split", "横並び", () => layOut(true, view), isSplit()),
    space(),
  ];
}

export function closeButtons() {
  const overlay = props()?.overlay;
  return overlay ? [button("close", "×", () => closeOverlay(overlay))] : [];
}

export function note(text) {
  return div().p(16).text_size(TEXT).text_color(theme().muted).child(text);
}
