// A panel about the thread of the shown tab: it follows what collect.pl says about it.

import { div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { theme, focused, agents } from "herdr";
import { Follower } from "./follow.js";
import { TEXT } from "./ui.js";

const ROW = 21;

export function ago(iso) {
  const minutes = Math.floor((Date.now() - Date.parse(iso)) / 60_000);
  if (!Number.isFinite(minutes)) return "";
  if (minutes < 1) return "今";
  if (minutes < 60) return `${minutes}分`;
  if (minutes < 60 * 24) return `${Math.floor(minutes / 60)}時間`;
  return `${Math.floor(minutes / 60 / 24)}日`;
}

export class Panel {
  // part: what to ask collect.pl for, gap: the ms between two times at least
  constructor(cx, part, gap) {
    this.shown = new Map(); // terminal => what the collector said
    this.error = null;
    this.terminal = this.target();
    this.follower = new Follower("edited", (data, error) => {
      // What was asked for, as another tab may be shown by now.
      if (data) this.shown.set(this.asked, data);
      this.error = error;
    }, {
      gap,
      args: () => {
        this.asked = this.terminal;
        return this.asked ? [part, this.asked] : [part];
      },
    });
    this.follower.start(cx);
  }

  close() {
    this.follower.stop();
  }

  // The agent in the focused terminal, else the first one in the shown tab.
  target() {
    const shown = focused();
    const all = agents();
    if (!shown) return null;
    if (all.some((a) => a.address === shown.terminal)) return shown.terminal;
    return all.find((a) => a.tab === shown.tab)?.address ?? null;
  }

  // What is known about the thread of the tab shown now.
  data(cx) {
    const terminal = this.target();
    if (terminal !== this.terminal) {
      this.terminal = terminal;
      this.follower.refresh(cx, true);
    }
    return this.shown.get(terminal);
  }

  line(id, depth, onClick) {
    const t = theme();
    return h_flex()
      .id(id)
      .flex_none()
      .h(ROW)
      .pl(8 + depth * 12)
      .pr(8)
      .gap(5)
      .items_center()
      .rounded(4)
      .text_size(TEXT)
      .when(!!onClick, (el) => el.cursor_pointer().hover((s) => s.bg(t.hover)).on_click((_event, cx) => onClick(cx)));
  }

  // empty: what to say without lines. extras: elements at the right of the title.
  frame(title, extras, data, lines, empty) {
    const t = theme();
    const message = this.error
      ? `読み込めませんでした: ${this.error}`
      : !this.terminal ? "このタブには Claude Code のスレッドがありません"
        : !data ? "読み込んでいます…"
          : !data.session ? "Claude Code のスレッドではありません"
            : lines.length === 0 ? empty : null;
    return v_flex()
      .size_full()
      .bg(t.surface)
      .text_color(t.foreground)
      .child(
        h_flex()
          .flex_none()
          .gap(6)
          .px(14)
          .py(6)
          .min_h(37)
          .items_center()
          .border_b_1()
          .border_color(t.border)
          .child(div().flex_1().min_w(0).truncate().text_size(14).font_semibold().child(title))
          .children(extras))
      .when(message !== null, (el) => el.child(div().px(14).py(12).text_size(TEXT).text_color(t.muted).child(message)))
      .child(v_flex().id("lines").flex_1().min_h_0().overflow_y_scrollbar().p(4).children(lines));
  }
}
