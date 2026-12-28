// What the Claude Code thread of the shown tab has done, in two panels and the dialogs
// they open. Which one it is depends on the props:
//
//   (none)           panel   the files it has edited (explorer.js)
//   part: "pulls"    panel   its pull requests (pulls.js)
//   path             dialog  a file (preview.js)
//   pull             dialog  a pull request (pull.js)

import { View } from "gpui-kit";
import { props } from "herdr";
import { Explorer } from "./explorer.js";
import { Preview } from "./preview.js";
import { Pull } from "./pull.js";
import { Pulls } from "./pulls.js";

export default class Edited extends View {
  init(_props, cx) {
    const given = props() ?? {};
    const Part = given.path ? Preview : given.pull ? Pull : given.part === "pulls" ? Pulls : Explorer;
    this.part = new Part(cx);
  }

  close() {
    this.part.close();
  }

  render(cx) {
    return this.part.draw(cx);
  }
}
