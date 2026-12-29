// What the person has said in the thread of the shown tab, the last message first: it is
// scrolled away in the terminal once the agent works on it.

import { div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { theme, settings } from "herdr";
import { Follower } from "./follow.js";
import { ago, clip } from "./text.js";
import { TEXT, LINE, SMALL, RAIL, only, ofShownTab } from "./ui.js";

const LINES = 2; // of an earlier message, until it is clicked
const LONG = 400; // the last message is shown whole, unless it is longer than this
const BESIDE = 110; // px before zoom which a line does not have: the margins and the time

export class Said {
  constructor(cx) {
    this.live = null;
    this.error = null;
    this.width = null;
    this.open = new Map(); // message => whether it was opened or closed by hand
    this.follower = new Follower("threads", (data, error) => {
      if (data) this.live = data.live;
      this.error = error;
    }, { args: () => ["said"] });
    this.follower.start(cx);
  }

  close() {
    this.follower.stop();
  }

  message({ text, short, at }, last, thread) {
    const t = theme();
    const key = `${thread.id} ${at}`;
    const columns = Math.max(20, ((this.width ?? 400) / settings().zoom - BESIDE) / (TEXT / 2)) * LINES;
    const cut = clip(short, columns);
    const whole = cut === text;
    const open = whole || (this.open.get(key) ?? (last && text.length <= LONG));
    return h_flex()
      .id(`said-${key}`)
      .flex_none()
      .gap(10)
      .px(14)
      .py(last ? 10 : 5)
      .items_start()
      .when(last, (el) => el.bg(t.surface).border_b_1().border_color(t.border))
      .when(!whole, (el) => el
        .cursor_pointer()
        .hover((s) => s.bg(t.hover))
        .on_click(only((cx) => { this.open.set(key, !open); cx.notify(); })))
      .child(div().flex_1().min_w(0).text_size(TEXT).line_height(LINE)
        .text_color(last || (open && !whole) ? t.foreground : t.muted)
        .child(open ? text : cut))
      .child(div().flex_none().text_size(SMALL).line_height(LINE).text_color(t.dim).child(ago(at)));
  }

  thread(thread, named) {
    return v_flex()
      .flex_none()
      .when(named, (el) => el.child(
        div().px(14).pt(10).truncate().text_size(SMALL).font_semibold().text_color(theme().muted).child(thread.title ?? "")))
      .children(thread.said.map((message, i) => this.message(message, i === 0, thread)));
  }

  draw() {
    const t = theme();
    const threads = ofShownTab(Object.entries(this.live ?? {}).map(([terminal, thread]) => ({ said: [], ...thread, terminal })));
    const count = threads.reduce((sum, thread) => sum + thread.said.length, 0);

    const message = this.error
      ? `読み込めませんでした: ${this.error}`
      : this.live === null
        ? "読み込んでいます…"
        : threads.length === 0
          ? "このタブには Claude Code のスレッドがありません"
          : count === 0 ? "まだ発言がありません" : null;

    const root = v_flex()
      .id("root")
      .on_size_change((size, cx) => { this.width = size.width; cx.notify(); })
      .size_full()
      .text_color(t.foreground);
    if (this.width !== null && this.width / settings().zoom < RAIL) return root;

    return root
      .child(
        h_flex()
          .flex_none()
          .gap(6)
          .px(14)
          .py(8)
          .items_center()
          .border_b_1()
          .border_color(t.border)
          .child(div().flex_1().min_w(0).truncate().text_size(TEXT).font_semibold().child("自分の発言"))
          .when(count > 0, (el) => el.child(div().flex_none().text_size(SMALL).text_color(t.muted).child(`${count} 件`))))
      .when(message !== null, (el) => el.child(div().px(14).py(12).text_size(TEXT).text_color(t.muted).child(message)))
      .child(
        v_flex()
          .id("said")
          .flex_1()
          .min_h_0()
          .overflow_y_scrollbar()
          .children(threads.map((thread) => this.thread(thread, threads.length > 1))));
  }
}
