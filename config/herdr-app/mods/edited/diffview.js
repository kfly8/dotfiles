// Draws the changes of one file or of several, in one column or side by side.

import { div } from "gpui-kit";
import { v_flex, h_flex, v_virtual_list, Scrollbar, VirtualListScrollHandle } from "gpui-base";
import { settings, theme } from "herdr";
import { askNeovim, scheme } from "./colors.js";
import { columns, flatten, ranges, sideBySide, styled, wrap } from "./rows.js";
import { SMALL, isSplit } from "./ui.js";

const CELL = 0.62; // the width of a character of the code font, of its size
const STATUS = { created: "新規", deleted: "削除", renamed: "名前の変更" };

export class DiffView {
  // Not in a render, for the scroll handle.
  constructor() {
    this.scroll = VirtualListScrollHandle.new();
    this.diff = null;
  }

  release() {
    this.scroll.release();
  }

  // diff: { root, from, to, files, more }, see lib/GitDiff.pm. "to" is the commit with
  // the new version, if it is not the file as it is now.
  set(diff, titles = false) {
    this.diff = diff;
    this.rows = flatten(diff.files, titles);
    this.colors = null; // see colors.lua, two versions per file: the new and the old one
    this.split = null;
    let last = 0;
    this.longest = 0;
    for (const row of this.rows) {
      last = Math.max(last, row.new ?? row.old ?? 0);
      if (row.text) this.longest = Math.max(this.longest, columns(row.text));
    }
    this.digits = Math.max(3, String(last).length);
  }

  // Whether there is something new to draw.
  async color() {
    const { diff } = this;
    const files = diff.files.flatMap(({ name, old, rows }) => [
      { name, commit: diff.to, lines: ranges(rows.filter((row) => row.kind !== "-"), "new") },
      { name: old ?? name, commit: diff.from, lines: diff.from ? ranges(rows.filter((row) => row.kind === "-"), "old") : "" },
    ]);
    const colors = await askNeovim(diff.root ? { root: diff.root, files } : null);
    if (diff !== this.diff) return false;
    this.colors = colors;
    return colors !== null;
  }

  // Scrolls to a file.
  show(file) {
    const at = isSplit()
      ? this.split?.lines.findIndex((x) => x.head?.kind === "file" && x.head.file === file)
      : this.rows.findIndex((row) => row.kind === "file" && row.file === file);
    if (at >= 0) this.scroll.scroll_to_item(at);
  }

  // width: the logical px there are.
  draw(width) {
    const t = theme();
    const { font_family, font_size } = settings();
    const size = font_size - 1;
    const height = Math.round(size * 1.55);
    const { rows, digits } = this;
    const { files, more } = this.diff;
    const gutter = Math.ceil(digits * size * CELL) + 8;
    const sign = 26;
    const c = scheme();
    const faint = `${c.dim.slice(0, 7)}30`;
    const strong = `${c.dim.slice(0, 7)}80`;

    const number = (n) => div().w(gutter).flex_none().text_right().text_color(c.dim).child(n === undefined ? "" : String(n));
    const color = (row) => ({ "+": c.addedText, "-": c.removedText })[row.kind];
    const mark = (row) => div().w(sign).flex_none().text_center().text_color(color(row) ?? c.dim).child(row.kind);
    const head = (row) => {
      const line = h_flex().w_full().h(height).flex_none().px(12).gap(10).bg(row.kind === "file" ? strong : faint).text_color(c.dim);
      if (row.kind !== "file") return line.child(div().min_w(0).truncate().child(row.text));
      const file = files[row.file];
      return line
        .child(div().min_w(0).truncate().font_semibold().text_color(c.fg).child(file.old ? `${file.old} → ${file.name}` : file.name))
        .when(!!STATUS[file.status], (el) => el.child(div().flex_none().child(STATUS[file.status])))
        .child(div().flex_none().text_color(c.addedText).child(`+${file.added}`))
        .child(div().flex_none().text_color(c.removedText).child(`−${file.removed}`));
    };
    const tint = (el, row) => el.when(row.kind !== " ", (el) => el.bg(row.kind === "+" ? c.added : c.removed));
    // A line, or the part of it from start.
    const code = (row, text = row.text, start = 0) => {
      const colored = this.colors?.files;
      const runs = row.kind === "-" ? colored?.[row.file * 2 + 1]?.[row.old] : colored?.[row.file * 2]?.[row.new];
      const box = h_flex().h(height).flex_none().whitespace_nowrap();
      if (!runs?.length) return box.child(text);
      return box.children(styled(text, start, runs).map(([part, n]) => {
        const style = this.colors.styles[n - 1];
        return div().flex_none().whitespace_nowrap()
          .when(!!style, (el) => el.text_color(style.fg))
          .when(!!style?.bold, (el) => el.font_bold())
          .when(!!style?.italic, (el) => el.italic())
          .child(part);
      }));
    };

    let list;
    let least = 0;
    if (isSplit()) {
      // Half of it for each side. Lines are wrapped here, as the list has to
      // know the height of every row.
      const half = Math.floor(width / 2);
      const fit = Math.max(10, Math.floor((half - gutter - sign - 8) / (size * CELL)));
      if (this.split?.fit !== fit) {
        const pieces = (row) => (row ? wrap(row.text, fit) : []);
        const lines = sideBySide(rows).map((x) => (x.head !== undefined ? x : { ...x, l: pieces(x.left), r: pieces(x.right) }));
        this.split = { fit, lines, heights: lines.map((x) => (x.head !== undefined ? 1 : Math.max(x.l.length, x.r.length))) };
      }
      const side = (row, pieces, n) => {
        const box = h_flex().w(half).h_full().flex_none().items_start().overflow_hidden();
        if (!row) return box.bg(faint);
        return tint(box, row)
          .child(number(n))
          .child(mark(row))
          .child(v_flex().flex_1().min_w(0).children(pieces.map((text, i) =>
            code(row, text, pieces.slice(0, i).reduce((n, piece) => n + piece.length, 0)))));
      };
      const { lines, heights } = this.split;
      list = v_virtual_list("diff-split", lines.length, heights.map((n) => n * height), (i) => String(i),
        (range) => lines.slice(range.start, range.end).map((x, i) => x.head !== undefined ? head(x.head)
          : h_flex().w_full().h(heights[range.start + i] * height).flex_none()
            .child(side(x.left, x.l, x.left?.old))
            .child(side(x.right, x.r, x.right?.new))));
    } else {
      least = Math.ceil(this.longest * size * CELL) + gutter * 2 + sign + 20;
      list = v_virtual_list("diff", rows.length, height, (i) => String(i),
        (range) => rows.slice(range.start, range.end).map((row) => !"+- ".includes(row.kind) ? head(row)
          : tint(h_flex().w_full().h(height).flex_none(), row)
            .child(number(row.old))
            .child(number(row.new))
            .child(mark(row))
            .child(code(row))));
    }
    const id = isSplit() ? "diff-split" : "diff";
    return v_flex().flex_1().min_h(0).bg(c.bg).text_color(c.fg)
      .child(div().flex_1().min_h(0).relative().font_family(font_family ?? "JetBrains Mono").text_size(size).line_height(`${height}px`)
        .child(div().id(`${id}-x`).size_full().overflow_x_scrollbar()
          .child(div().w_full().min_w(least).h_full().child(list.track_scroll(this.scroll).size_full())))
        .child(Scrollbar.vertical(id).viewport_from_layout().absolute().inset_0()))
      .when(more > 0, (el) => el.child(div().flex_none().px(16).py(6).text_size(SMALL).text_color(t.muted).child(`長いため、残り ${more} 行は省略しました`)));
  }
}
