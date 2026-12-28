// The panel of the pull requests of the thread: those which are open, then the others,
// the newest first.

import { div } from "gpui-kit";
import { exec, appHome, theme, window, checking } from "herdr";
import { Panel, ago } from "./panel.js";
import { pullState } from "./pull.js";
import { SMALL, openDialog } from "./ui.js";

const ASK_MS = 2_000; // how often to look whether something about them is to be asked
const FRESH_MS = 120_000; // for how long to believe that one is still open
const AT_ONCE = 12;

export class Pulls extends Panel {
  constructor(cx) {
    super(cx, "pulls", 5_000);
    this.known = {}; // url => what pulls.pl says about it
    this.askedAt = {}; // url => when it was asked
    if (!checking()) cx.timer.every(ASK_MS, (cx) => this.askPulls(cx));
  }

  // Looks up what is not known yet about the pull requests, some at a time. For a
  // hidden window only the first ones, to have them when it is shown.
  askPulls(cx) {
    if (this.asking || (window()?.visible === false && Object.keys(this.known).length)) return;
    const wanted = (this.shown.get(this.terminal)?.pulls ?? []).map((pull) => pull.url).filter((url) => {
      const { state } = this.known[url] ?? {};
      return state !== "merged" && Date.now() - (this.askedAt[url] ?? 0) >= FRESH_MS;
    }).slice(0, AT_ONCE);
    if (!wanted.length) return;
    this.asking = true;
    for (const url of wanted) this.askedAt[url] = Date.now();
    cx.spawn(async (cx) => {
      try {
        const result = await exec("/usr/bin/perl", [`${appHome()}/mods/edited/pulls.pl`, "list", ...wanted], { timeout: 60_000 });
        if (result.code === 0) Object.assign(this.known, JSON.parse(result.stdout));
      } catch {
        // They are shown with their number only, until the next time.
      } finally {
        this.asking = false;
      }
      cx.notify();
    });
  }

  pullLine(pull, several, checkouts) {
    const t = theme();
    return this.line(`pull-${pull.url}`, 0, () => openDialog({ pull, checkouts }))
      .child(div().w(10).flex_none().text_center().text_size(9).text_color(pullState(pull.state)[1]).child("●"))
      .child(div().flex_none().text_color(t.muted).child(`#${pull.number}`))
      .child(div().flex_1().min_w(0).truncate().child(pull.title ?? ""))
      .when(several, (el) => el.child(div().flex_none().max_w(110).truncate().text_size(SMALL).text_color(t.dim).child(pull.repo.split("/").pop())))
      .child(div().flex_none().text_size(SMALL).text_color(t.dim).child(ago(pull.at)));
  }

  draw(cx) {
    const t = theme();
    const data = this.data(cx);
    const all = (data?.pulls ?? []).map((pull) => ({ ...pull, ...this.known[pull.url] }));
    const open = all.filter((pull) => ["open", "draft"].includes(pull.state));
    const several = new Set(all.map((pull) => pull.repo)).size > 1;
    const lines = [...open, ...all.filter((pull) => !open.includes(pull))]
      .map((pull) => this.pullLine(pull, several, data.checkouts));
    const count = [open.length && `オープン ${open.length}`, all.length && `全 ${all.length} 件`].filter(Boolean).join(" · ");
    return this.frame("Pull requests", [div().flex_none().text_size(SMALL).text_color(t.muted).child(count)],
      data, lines, "このスレッドの PR はまだありません");
  }
}
