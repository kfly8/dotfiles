// The panel of the files the thread has edited, in its repositories and outside of
// them: plans and notes go to a scratchpad folder under /tmp.

import { div, svg } from "gpui-kit";
import { theme } from "herdr";
import { Panel, ago } from "./panel.js";
import { IMAGE, MARKDOWN } from "./preview.js";
import { SMALL, button, openDialog } from "./ui.js";

const SMALL_GROUP = 12; // files: a group up to this shows its folders open
const PER_FOLDER = 15; // files shown until asked for more
const NAMES = { scratch: "作業用 (tmp)", tmp: "/tmp", other: "リポジトリの外" };

// { folders: Map name => node, files, count, changed, at } of the files of a group:
// how many there are, how many of them are not committed, and the newest at, all with
// what is in its folders. A folder which only holds another folder is joined with it.
function tree(files) {
  const root = { folders: new Map(), files: [] };
  for (const file of files) {
    const parts = file.name.split("/");
    let node = root;
    for (const part of parts.slice(0, -1)) {
      if (!node.folders.has(part)) node.folders.set(part, { folders: new Map(), files: [] });
      node = node.folders.get(part);
    }
    node.files.push({ ...file, base: parts.at(-1) });
  }
  const join = (node) => {
    const folders = new Map();
    for (let [name, child] of node.folders) {
      while (child.files.length === 0 && child.folders.size === 1) {
        const [[next, only]] = child.folders;
        name = `${name}/${next}`;
        child = only;
      }
      folders.set(name, join(child));
    }
    const inside = [...node.files.map((f) => ({ count: 1, changed: f.state ? 1 : 0, at: f.at })), ...folders.values()];
    return {
      folders,
      files: node.files,
      count: inside.reduce((n, x) => n + x.count, 0),
      changed: inside.reduce((n, x) => n + x.changed, 0),
      at: inside.reduce((at, x) => (x.at > at ? x.at : at), ""),
    };
  };
  return join(root);
}

export class Explorer extends Panel {
  constructor(cx) {
    super(cx, "files", 1_500);
    this.byTime = false;
    this.open = new Map(); // folder => whether it was opened or closed by hand
    this.whole = new Set(); // the folders of which every file is shown
  }

  fileLine(group, file, depth, label) {
    const t = theme();
    const gone = file.state === "deleted";
    const mark = { deleted: ["D", t.ansi1], created: ["A", t.ansi2], edited: ["M", t.blocked] }[file.state];
    return this.line(`file-${file.path}`, depth, () => openDialog({
      path: file.path, folder: group.kind === "repo" ? group.root : null,
    }))
      .child(div().w(10).flex_none())
      .child(svg("mods/files/file.svg").size(12).flex_none().text_color(IMAGE.test(file.path) ? t.ansi5 : MARKDOWN.test(file.path) ? t.ansi4 : t.muted))
      .child(div().flex_1().min_w(0).truncate().when(gone, (el) => el.line_through().text_color(t.dim)).child(label))
      .child(div().flex_none().text_size(SMALL).text_color(t.dim).child(ago(file.at)))
      .when(!!mark, (el) => el.child(div().flex_none().text_size(SMALL).text_color(mark[1]).child(mark[0])));
  }

  isOpen(key, otherwise) {
    return this.open.get(key) ?? otherwise;
  }

  folderLine(key, name, depth, open, { count, changed = 0, at }) {
    const t = theme();
    return this.line(`folder-${key}`, depth, (cx) => { this.open.set(key, !open); cx.notify(); })
      .child(svg(`mods/files/chevron-${open ? "down" : "right"}.svg`).size(10).flex_none().text_color(t.dim))
      .when(depth > 0, (el) => el.child(svg("mods/files/folder.svg").size(12).flex_none().text_color(t.muted)))
      .child(div().flex_1().min_w(0).truncate().when(depth === 0, (el) => el.font_semibold()).child(name))
      .child(div().flex_none().text_size(SMALL).text_color(t.dim).child(open ? String(count) : `${count} · ${ago(at)}`))
      .when(!open && changed > 0, (el) => el.child(div().flex_none().text_size(SMALL).text_color(t.blocked).child(`M${changed}`)));
  }

  // The files of a folder, sorted; only the newest ones until asked for all.
  fileLines(group, files, key, depth, label, sort, out) {
    const t = theme();
    const all = files.length <= PER_FOLDER + 2 || this.whole.has(key);
    const shown = all ? [...files] : [...files].sort((a, b) => b.at.localeCompare(a.at)).slice(0, PER_FOLDER);
    for (const file of shown.sort(sort)) out.push(this.fileLine(group, file, depth, label(file)));
    if (all) return;
    out.push(this.line(`more-${key}`, depth, (cx) => { this.whole.add(key); cx.notify(); })
      .child(div().w(10).flex_none())
      .child(div().text_size(SMALL).text_color(t.muted).child(`ほか ${files.length - shown.length} 件を表示`)));
  }

  treeLines(group, node, prefix, depth, out) {
    for (const name of [...node.folders.keys()].sort((a, b) => a.localeCompare(b))) {
      const key = `${prefix}/${name}`;
      const folder = node.folders.get(name);
      const open = this.isOpen(key, group.files.length <= SMALL_GROUP || (folder.changed > 0 && group.changed <= SMALL_GROUP));
      out.push(this.folderLine(key, name, depth, open, folder));
      if (open) this.treeLines(group, folder, key, depth + 1, out);
    }
    this.fileLines(group, node.files, prefix, depth, (f) => f.base, (a, b) => a.base.localeCompare(b.base), out);
  }

  // Only the first group, the repository edited last, is open at first.
  groupLines(group, first, out) {
    const t = theme();
    const key = `group:${group.root}`;
    const open = this.isOpen(key, first);
    group.changed = group.files.filter((file) => file.state).length;
    out.push(this.folderLine(key, NAMES[group.kind] ?? group.name, 0, open, {
      count: group.files.length + group.more, changed: group.changed, at: group.files[0].at,
    }));
    if (!open) return;
    if (this.byTime) this.fileLines(group, group.files, key, 1, (f) => f.name, (a, b) => b.at.localeCompare(a.at), out);
    else this.treeLines(group, tree(group.files), key, 1, out);
    if (group.more) out.push(div().flex_none().px(23).py(2).text_size(SMALL).text_color(t.dim).child(`古いもの ${group.more} 件は省略しています`));
  }

  draw(cx) {
    const data = this.data(cx);
    const lines = [];
    for (const [i, group] of (data?.groups ?? []).entries()) this.groupLines(group, i === 0, lines);
    const mode = (id, label, byTime) =>
      button(id, label, (cx) => { this.byTime = byTime; cx.notify(); }, this.byTime === byTime);
    return this.frame("Explorer", [mode("mode-tree", "ツリー", false), mode("mode-time", "新しい順", true)],
      data, lines, "このスレッドが編集したファイルはまだありません");
  }
}
