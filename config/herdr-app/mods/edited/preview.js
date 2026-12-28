// The dialog of a file: what is not committed yet, and the file itself, Markdown
// rendered or as text, images as images, and the rest as code.

import { div, image } from "gpui-kit";
import { v_flex, h_flex, Editor, EditorState, TextView } from "gpui-base";
import { exec, appHome, props, closeOverlay, run, readTextFile, theme, settings, window, checking } from "herdr";
import { askNeovim, scheme } from "./colors.js";
import { DiffView } from "./diffview.js";
import { SMALL, button, changeButtons, closeButtons, note, space } from "./ui.js";

const PREVIEWS = "edited-previews"; // in the app's folder, where images have to be
const RELOAD_MS = 2_000; // a previewed file may still be written
const MAX_CHARS = 400_000;

// Herdr runs it in the shell of the person, so $EDITOR is known; it can hold
// arguments as well. That shell would stay open afterwards, and the tab with it, so
// it is ended too, unless the editor failed and there is a message to read.
const EDIT = 'eval "${EDITOR:-vi} \\"\\$1\\"" && case "$(ps -o comm= -p $PPID)" in *sh) kill -HUP $PPID ;; esac';

export const IMAGE = /\.(?:png|jpe?g|gif|webp|svg|bmp|tiff?|heic)$/i;
export const MARKDOWN = /\.(?:md|markdown)$/i;
const LANGUAGES = { ts: "js", tsx: "js", mts: "js", cts: "js", jsx: "js", mjs: "js", cjs: "js", toml: "yaml", yml: "yaml", jsonc: "json", svelte: "html", vue: "html", pl: "perl", pm: "perl", t: "perl", markdown: "md" };

export class Preview {
  constructor(cx) {
    const { path, view } = props();
    this.path = path;
    this.kind = IMAGE.test(this.path) ? "image" : MARKDOWN.test(this.path) ? "markdown" : "text";
    this.view = view ?? null; // diff, page, image or text, once chosen
    this.diff = undefined; // the changes not committed yet: not known, or null without any
    this.changes = new DiffView();
    this.text = undefined; // not read yet; null if it cannot be shown
    this.code = null;
    this.picture = null;
    this.problem = null;
    this.width = null;
    if (checking()) return;
    // An SVG is an image, but its source is worth a look as well.
    this.source = this.kind !== "image" || /\.svg$/i.test(this.path);
    if (this.kind === "image") this.loadImage(cx);
    this.loadDiff(cx);
    if (this.source) this.loadText(cx);
    let turn = 0;
    cx.timer.every(RELOAD_MS, (cx) => {
      if (window()?.visible === false) return;
      if (this.source) this.loadText(cx);
      // A commit does not change the file.
      if (++turn % 5 === 0) this.loadDiff(cx);
    });
  }

  close() {
    this.code?.release();
    this.changes.release();
  }

  loadImage(cx) {
    cx.spawn(async (cx) => {
      try {
        const result = await exec("/usr/bin/perl", [`${appHome()}/mods/edited/image.pl`, this.path, `${appHome()}/${PREVIEWS}`], { timeout: 30_000 });
        if (result.code !== 0) throw new Error(result.stderr.trim());
        this.picture = JSON.parse(result.stdout);
      } catch (error) {
        this.problem = `画像を表示できません: ${error?.message ?? error}`;
      }
      cx.notify();
    });
  }

  loadDiff(cx) {
    cx.spawn(async (cx) => {
      let said = null;
      try {
        const result = await exec("/usr/bin/perl", [`${appHome()}/mods/edited/diff.pl`, this.path], { timeout: 20_000 });
        if (result.code === 0) said = result.stdout;
      } catch {
        // The file is shown without it.
      }
      if (said === this.said) return;
      const first = this.said === undefined;
      this.said = said;
      const diff = said === null ? null : JSON.parse(said);
      this.tracked = !!diff?.root;
      this.diff = diff?.files[0]?.rows.length ? diff.files[0] : null;
      if (this.diff) this.changes.set(diff);
      cx.notify();
      if (!this.diff && !first) return;
      const before = JSON.stringify(scheme());
      if (this.diff) await this.changes.color();
      else await askNeovim();
      if (this.code && JSON.stringify(scheme()) !== before) {
        this.code.release();
        this.code = this.newCode();
      }
      cx.notify();
    });
  }

  loadText(cx) {
    cx.spawn(async (cx) => {
      let text = null;
      let problem = null;
      try {
        text = await readTextFile(this.path);
        if (text === null) problem = "ファイルがありません";
        else if (text.includes("\0")) problem = "テキストではないため、表示できません";
      } catch {
        problem = "表示できません(テキストではない、または大きすぎます)";
      }
      if (problem) text = null;
      if (text === this.text) return;
      if (this.text !== undefined) this.loadDiff(cx);
      if (this.kind !== "image") this.problem = problem;
      this.text = text;
      this.code?.release();
      this.code = this.text === null ? null : this.newCode();
      cx.notify();
    });
  }

  // The app does not let a render create this.
  newCode() {
    const extension = this.path.includes(".") ? this.path.split(".").pop().toLowerCase() : "txt";
    const code = EditorState.new({
      language: LANGUAGES[extension] ?? extension,
      readonly: true,
      value: this.clipped(),
      syntax: scheme().syntax,
    });
    if (this.kind === "markdown") code.set_soft_wrap(true);
    return code;
  }

  editor() {
    const { font_family, font_size } = settings();
    const { fg, bg } = scheme();
    return Editor.new(this.code).font_family(font_family).text_size(font_size).flex_1().min_h(0).bg(bg).text_color(fg);
  }

  clipped() {
    return this.text.length > MAX_CHARS ? `${this.text.slice(0, MAX_CHARS)}\n… (長いため省略しました)` : this.text;
  }

  // Changes come first, unless all of the file is new. Undefined until it is known
  // whether there are any.
  shownView() {
    if (this.view && !(this.view === "diff" && this.diff === null)) return this.view;
    if (this.diff === undefined) return undefined;
    if (this.diff && this.diff.status !== "created") return "diff";
    return this.kind === "markdown" ? "page" : this.kind;
  }

  body(view) {
    const width = (this.width ?? 1000) / settings().zoom;
    const { fg, bg } = scheme();
    const scroll = (child) => v_flex().id("preview").flex_1().min_h_0().overflow_y_scrollbar().p(16).bg(bg).text_color(fg).child(child);

    if (view === "diff" && this.diff) return this.changes.draw(width);
    if (view === "image" && this.picture) {
      const shown = Math.min(width - 32, this.picture.width);
      const height = Math.round(shown * this.picture.height / this.picture.width);
      return scroll(image(`${PREVIEWS}/${this.picture.file}`).flex_none().w(shown).h(height));
    }
    if (view !== undefined && this.problem) return note(this.problem);
    if (view === undefined || view === "image" || !this.code) return note("読み込んでいます…");
    if (view === "page") {
      return scroll(div().text_size(15).line_height("25px").child(
        TextView.markdown("markdown", this.clipped()).raw_html(false).selectable(true)));
    }
    return this.editor();
  }

  // In a new tab, which closes when the editor does.
  edit() {
    const cut = this.path.lastIndexOf("/");
    run("tab.new", {
      name: this.path.slice(cut + 1),
      folder: props()?.folder ?? this.path.slice(0, cut),
      argv: ["/bin/sh", "-c", EDIT, "edit", this.path],
    });
    if (props()?.overlay) closeOverlay(props().overlay);
  }

  draw() {
    const t = theme();
    const cut = this.path.lastIndexOf("/");
    const view = this.shownView();
    const views = [
      ...(this.diff ? [["diff", "差分"]] : []),
      ...(this.kind === "markdown" ? [["page", "表示"]] : this.kind === "image" ? [["image", "画像"]] : []),
      ...(this.source ? [["text", "テキスト"]] : []),
    ];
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
              .child(div().truncate().text_size(15).font_semibold().child(this.path.slice(cut + 1)))
              .child(div().truncate().text_size(SMALL).text_color(t.dim).child(this.path.slice(0, cut))))
          .when(this.tracked, (el) => el.child(div().flex_none().text_size(SMALL).text_color(t.muted)
            .child(this.diff ? "未コミットの変更" : "未コミットの変更なし")))
          .when(view === "diff" && !!this.diff, (el) => el.children(changeButtons(this.diff, "diff")))
          .when(views.length > 1, (el) => el.children(views.map(([id, label]) =>
            button(`view-${id}`, label, (cx) => { this.view = id; cx.notify(); }, view === id))))
          .when(this.text !== null, (el) => el.child(space()).child(button("edit", "Editor で開く", () => this.edit())))
          .child(button("reveal", "Finder で表示", (cx) => cx.spawn(() => exec("/usr/bin/open", ["-R", this.path]))))
          .children(closeButtons()))
      .child(this.body(view));
  }
}
