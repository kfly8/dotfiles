// What the Claude Code threads are up to, so that it does not have to be remembered, in
// two panels. Which one it is depends on the props:
//
//   (none)         what each thread is doing (summary.js)
//   part: "said"   what the person has said in the shown one (said.js)
//
// collect.pl reads both from the transcripts, as soon as one of them changes.

import { View } from "gpui-kit";
import { props } from "herdr";
import { Said } from "./said.js";
import { Summary } from "./summary.js";

export default class Threads extends View {
  init(_props, cx) {
    this.part = new (props()?.part === "said" ? Said : Summary)(cx);
  }

  close() {
    this.part.close();
  }

  render(cx) {
    return this.part.draw(cx);
  }
}
