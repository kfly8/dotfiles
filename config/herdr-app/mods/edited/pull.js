// The dialog of a pull request: its changes, and the way to it on GitHub.

import { div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { exec, appHome, props, theme, settings, checking } from "herdr";
import { DiffView } from "./diffview.js";
import { SMALL, TEXT, button, changeButtons, closeButtons, note, space } from "./ui.js";

const FILES = 220; // the width of the list of files

export function pullState(state) {
  const t = theme();
  return {
    open: ["オープン", t.ansi2], draft: ["下書き", t.muted], merged: ["マージ済み", t.ansi5], closed: ["クローズ", t.ansi1],
  }[state] ?? ["", t.dim];
}

export class Pull {
  // props: { pull: what the collector says about it, checkouts }
  constructor(cx) {
    this.pull = props().pull;
    this.data = null; // what pulls.pl says
    this.error = null;
    this.width = null;
    this.changes = new DiffView();
    if (!checking()) this.load(cx);
  }

  close() {
    this.changes.release();
  }

  load(cx) {
    cx.spawn(async (cx) => {
      try {
        const args = [`${appHome()}/mods/edited/pulls.pl`, "diff", this.pull.url, ...(props().checkouts ?? [])];
        const result = await exec("/usr/bin/perl", args, { timeout: 60_000 });
        if (result.code !== 0) throw new Error(result.stderr.trim() || `exit ${result.code}`);
        const data = JSON.parse(result.stdout);
        this.changes.set(data, true);
        this.data = data;
      } catch (error) {
        this.error = String(error?.message ?? error);
      }
      cx.notify();
      if (this.data && await this.changes.color()) cx.notify();
    });
  }

  files() {
    const t = theme();
    return v_flex().id("files").w(FILES).flex_none().h_full().overflow_y_scrollbar().p(6).border_r_1().border_color(t.border)
      .children(this.data.files.map((file, i) => {
        const cut = file.name.lastIndexOf("/");
        return v_flex().id(`file-${i}`).flex_none().px(8).py(3).rounded(4).cursor_pointer().hover((s) => s.bg(t.hover))
          .on_click((_event, cx) => { this.changes.show(i); cx.notify(); })
          .child(h_flex().gap(6).items_center().text_size(TEXT)
            .child(div().flex_1().min_w(0).truncate().when(file.status === "deleted", (el) => el.line_through()).child(file.name.slice(cut + 1)))
            .child(div().flex_none().text_size(SMALL).text_color(t.ansi2).child(`+${file.added}`))
            .child(div().flex_none().text_size(SMALL).text_color(t.ansi1).child(`−${file.removed}`)))
          .when(cut > 0, (el) => el.child(div().truncate().text_size(SMALL).text_color(t.dim).child(file.name.slice(0, cut))));
      }));
  }

  body() {
    if (this.error) return note(`差分を読み込めませんでした: ${this.error}`);
    if (!this.data) return note("読み込んでいます…");
    if (!this.data.files.length) return note("変更はありません");
    const width = (this.width ?? 1000) / settings().zoom;
    const several = this.data.files.length > 1;
    return h_flex().flex_1().min_h(0).items_stretch()
      .when(several, (el) => el.child(this.files()))
      .child(v_flex().flex_1().min_w(0).h_full().child(this.changes.draw(width - (several ? FILES : 0))));
  }

  draw() {
    const t = theme();
    const { url, repo, number } = this.pull;
    const known = this.data ?? this.pull;
    const [state, color] = pullState(known.state);
    return v_flex()
      .id("root")
      .on_size_change((size, cx) => { this.width = size.width; cx.notify(); })
      .size_full()
      .bg(t.surface)
      .text_color(t.foreground)
      .child(
        h_flex()
          .flex_none()
          .gap(6)
          .px(16)
          .py(9)
          .items_center()
          .border_b_1()
          .border_color(t.border)
          .child(
            v_flex().flex_1().min_w(0)
              .child(h_flex().gap(6).text_size(15).font_semibold()
                .child(div().flex_none().text_color(t.muted).child(`#${number}`))
                .child(div().min_w(0).truncate().child(known.title ?? "")))
              .child(h_flex().gap(8).text_size(SMALL).text_color(t.dim)
                .child(div().flex_none().text_color(color).child(state))
                .child(div().min_w(0).truncate().child([repo, known.branch].filter(Boolean).join(" · ")))))
          .when(!!this.data, (el) => el.children(changeButtons(this.data)))
          .child(button("github", "GitHub で開く", (cx) => cx.open_url(url)))
          .child(space())
          .children(closeButtons()))
      .child(this.body());
  }
}
