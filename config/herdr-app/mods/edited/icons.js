// The icons of files and folders: those of the person's Neovim (see icons.lua), drawn
// with the Nerd Font the app comes with. Without them, the plain ones of the app.

import { div, svg } from "gpui-kit";
import { theme } from "herdr";
import { neovim } from "./colors.js";
import { iconOf } from "./tree.js";

const FONT = "Symbols Nerd Font";
const FOLDER = { open: "\uf07c", closed: "\uf07b" };
const WIDTH = 16;

let known = null; // what icons.lua said
let asked = null;

// Asks Neovim once, for all panels.
export function loadIcons() {
  asked ??= neovim("icons.lua").then((icons) => { known = icons; }, () => {});
  return asked;
}

function glyph(text, color) {
  return div().w(WIDTH).flex_none().text_center().font_family(FONT).text_size(13).text_color(color).child(text);
}

function plain(name) {
  return div().w(WIDTH).flex_none().child(svg(`mods/files/${name}.svg`).size(12).text_color(theme().muted));
}

export function fileIcon(name) {
  return known ? glyph(...iconOf(known, name)) : plain("file");
}

export function folderIcon(open) {
  return known ? glyph(FOLDER[open ? "open" : "closed"], known.folder ?? theme().ansi4) : plain("folder");
}
