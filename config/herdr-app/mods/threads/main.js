// What each running Claude Code thread is up to, so that it does not have to be
// remembered. The recaps Claude Code writes by itself are shown, so that no
// tokens are spent on it. The collector of the artifacts mod reads them.

import { View, div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { exec, appHome, run, theme, settings, focused, agents, window, checking } from "herdr";

const TICK_MS = 5_000;
const REFRESH_MS = 30_000;
const HIDDEN_REFRESH_MS = 60_000;
const TEXT = 15; // px before zoom: this is read, not glanced at
const LINE = "24px"; // a bare number would be a multiplier
const SMALL = 13;
const MET_FOR_MS = 24 * 60 * 60_000; // how long a met goal stays
const GOALS = { active: ["進行中", "working"], paused: ["一時停止", "blocked"], met: ["達成", "done"] };
const RAIL = 160; // narrower than this, the sidebar is folded and has no room for text

const LABELS = { blocked: "返事待ち", done: "完了・未読", working: "作業中", idle: "待機" };
const RANK = { blocked: 0, done: 1, idle: 2, working: 3 }; // who waits for the person first

function ago(iso) {
  const minutes = Math.floor((Date.now() - Date.parse(iso)) / 60_000);
  if (!Number.isFinite(minutes)) return "";
  if (minutes < 1) return "たった今";
  if (minutes < 60) return `${minutes} 分前`;
  if (minutes < 60 * 24) return `${Math.floor(minutes / 60)} 時間前`;
  return `${Math.floor(minutes / 60 / 24)} 日前`;
}

export default class Threads extends View {
  init(_props, cx) {
    this.filter = "here";
    this.live = null;
    this.error = null;
    this.loading = false;
    this.refreshed = 0;
    this.width = null;
    if (checking()) return;
    cx.timer.every(TICK_MS, (cx) => this.tick(cx));
    this.refresh(cx);
  }

  tick(cx) {
    // An agent which just started is not known yet.
    const terminal = focused()?.terminal;
    const unknown = terminal && !this.live?.[terminal] && agents().some((a) => a.address === terminal);
    const every = window()?.visible === false ? HIDDEN_REFRESH_MS : REFRESH_MS;
    if (unknown || Date.now() - this.refreshed >= every) this.refresh(cx);
  }

  refresh(cx) {
    if (this.loading) return;
    this.loading = true;
    this.refreshed = Date.now();
    cx.spawn(async (cx) => {
      try {
        const result = await exec("/usr/bin/perl", [`${appHome()}/mods/artifacts/collect.pl`], { timeout: 120_000 });
        if (result.code !== 0) throw new Error(result.stderr.trim() || `exit ${result.code}`);
        this.live = JSON.parse(result.stdout).live;
        this.error = null;
      } catch (error) {
        this.error = String(error?.message ?? error);
      }
      this.loading = false;
      cx.notify();
    });
  }

  running() {
    const statuses = new Map(agents().map((a) => [a.address, a.status]));
    const at = (x) => x.reply_at ?? x.recap_at ?? "";
    return Object.entries(this.live ?? {})
      .filter(([terminal]) => statuses.has(terminal))
      .map(([terminal, thread]) => ({ terminal, status: statuses.get(terminal), ...thread }))
      .sort((a, b) => (RANK[a.status] ?? 4) - (RANK[b.status] ?? 4) || at(b).localeCompare(at(a)));
  }

  // The thread of the focused terminal, else of every agent in the shown tab.
  here(running) {
    const shown = focused();
    if (!shown) return [];
    const mine = running.filter((x) => x.terminal === shown.terminal);
    if (mine.length) return mine;
    const tab = new Set(agents().filter((a) => a.tab === shown.tab).map((a) => a.address));
    return running.filter((x) => tab.has(x.terminal));
  }

  button(id, label, onClick, active = false) {
    const t = theme();
    return div()
      .id(id)
      .flex_none()
      .px(9)
      .py(3)
      .rounded(6)
      .border(1)
      .border_color(t.border)
      .bg(active ? t.selected : t.surface)
      .text_color(active ? t.foreground : t.muted)
      .text_size(SMALL)
      .hover((s) => s.bg(t.hover))
      .on_click((_event, cx) => onClick(cx))
      .child(label);
  }

  // The /goal of the thread, and why it is not met yet.
  goal(goal) {
    if (!goal || (goal.state === "met" && !(Date.now() - Date.parse(goal.at) < MET_FOR_MS))) return null;
    const t = theme();
    const [label, color] = GOALS[goal.state] ?? GOALS.active;
    return v_flex()
      .gap(4)
      .px(10)
      .py(8)
      .rounded(6)
      .border(1)
      .border_color(t[color])
      .child(div().text_size(SMALL).font_semibold().text_color(t[color]).child(`ゴール · ${label}`))
      .child(div().text_size(TEXT).line_height(LINE).child(goal.condition))
      .when(goal.state !== "met" && !!goal.reason, (el) => el
        .child(div().text_size(SMALL).font_semibold().text_color(t.muted).child("まだ達成していない理由"))
        .child(div().text_size(TEXT).line_height(LINE).child(goal.reason)));
  }

  // What the thread was doing: the recap, then what was said after it.
  card(thread, jump) {
    const t = theme();
    const text = (body) => div().text_size(TEXT).line_height(LINE).child(body);
    const after = (label, body) =>
      v_flex().gap(2)
        .child(div().text_size(SMALL).font_semibold().text_color(t.muted).child(label))
        .child(text(body));

    const goal = this.goal(thread.goal);

    return v_flex()
      .id(`thread-${thread.terminal}`)
      .flex_none()
      .gap(10)
      .px(14)
      .py(12)
      .border_b_1()
      .border_color(t.border)
      .when(jump, (el) => el.hover((s) => s.bg(t.hover)).on_click(() => run("agent.focus", { terminal: thread.terminal })))
      .child(
        h_flex()
          .gap(8)
          .items_center()
          .when(!!LABELS[thread.status], (el) => el.child(
            div().flex_none().px(6).rounded(4).bg(t[thread.status]).text_color(t.background)
              .text_size(SMALL).font_semibold().child(LABELS[thread.status])))
          .child(div().flex_1().min_w(0).truncate().text_size(TEXT).font_semibold().child(thread.title ?? ""))
          .child(div().flex_none().text_size(SMALL).text_color(t.muted).child(thread.recap_at ? ago(thread.recap_at) : "")))
      .when(!!goal, (el) => el.child(goal))
      .when(!!thread.recap, (el) => el.child(text(thread.recap)))
      .when(!!thread.prompt, (el) => el.child(after(thread.recap ? "そのあとの指示" : "最後の指示", thread.prompt)))
      .when(!!thread.reply, (el) => el.child(after(thread.recap ? "そのあとの返答" : "最後の返答", thread.reply)));
  }

  render(cx) {
    const t = theme();
    const running = this.running();
    const here = this.here(running);
    const all = this.filter === "all";
    const shown = all ? running : here;

    const tab = (id, label) =>
      this.button(`filter-${id}`, label, (cx) => { this.filter = id; cx.notify(); }, this.filter === id);

    const message = this.error
      ? `読み込めませんでした: ${this.error}`
      : this.live === null
        ? "読み込んでいます…"
        : shown.length === 0
          ? all ? "動いているスレッドはありません" : "このタブには Claude Code のスレッドがありません"
          : null;

    const folded = this.width !== null && this.width / settings().zoom < RAIL;
    const root = v_flex()
      .id("root")
      .on_size_change((size, cx) => { this.width = size.width; cx.notify(); })
      .size_full()
      .text_color(t.foreground);
    if (folded) return root;

    return root
      .child(
        h_flex()
          .flex_none()
          .flex_wrap()
          .gap(6)
          .px(14)
          .py(8)
          .items_center()
          .border_b_1()
          .border_color(t.border)
          .child(div().flex_1().min_w(0).truncate().text_size(TEXT).font_semibold().child("サマリー"))
          .child(tab("here", "このスレッド"))
          .child(tab("all", `全スレッド ${running.length}`)))
      .when(message !== null, (el) => el.child(div().px(14).py(12).text_size(TEXT).text_color(t.muted).child(message)))
      .child(
        v_flex()
          .id("cards")
          .flex_1()
          .min_h_0()
          .overflow_y_scrollbar()
          .children(shown.map((thread) => this.card(thread, all))));
  }
}
