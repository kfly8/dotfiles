// What each running Claude Code thread is up to, so that it does not have to be
// remembered. The recaps Claude Code writes by itself are shown, so that no
// tokens are spent on it. collect.pl reads them from the transcripts, as soon as
// one of them changes.

import { View, div, svg } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { exec, appHome, run, theme, settings, focused, agents } from "herdr";
import { Follower } from "./follow.js";
import { byHost } from "./pages.js";

const TEXT = 15; // px before zoom: this is read, not glanced at
const LINE = "24px"; // a bare number would be a multiplier
const SMALL = 13;
const MET_FOR_MS = 24 * 60 * 60_000; // how long a met goal stays
const GOALS = { active: ["進行中", "working"], paused: ["一時停止", "blocked"], met: ["達成", "done"] };
const SHOWN_PAGES = 3; // of a server, until asked for more
const VIEW = "mods/threads/../../lib/view.pl"; // from the folder this mod is linked to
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

// A click on a part of a card, which can be clicked as well.
const only = (act) => (_event, cx) => { cx.stop_propagation(); act(cx); };

export default class Threads extends View {
  init(_props, cx) {
    this.filter = "here";
    this.live = null;
    this.error = null;
    this.width = null;
    this.open = new Map(); // server of a thread => whether it was opened or closed by hand
    this.whole = new Set(); // the ones of which every page is shown
    this.follower = new Follower("threads", (data, error) => {
      if (data) this.live = data.live;
      this.error = error;
    });
    this.follower.start(cx);
  }

  close() {
    this.follower.stop();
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
      .on_click(onClick)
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

  // Opens a page in a window in front of the app (lib/view.pl), else in the browser.
  look(page, thread, cx) {
    const { zoom, dark } = settings();
    const shown = this.here(this.running()).some((x) => x.terminal === thread.terminal);
    const request = { url: page.url, title: page.text, terminal: shown ? undefined : thread.terminal, zoom, dark };
    cx.spawn(async (cx) => {
      const opened = await exec("/usr/bin/perl", [`${appHome()}/${VIEW}`, "open", JSON.stringify(request)], { timeout: 120_000 }).catch(() => null);
      if (opened?.code !== 0) cx.open_url(page.url);
    });
  }

  page(page, address, thread) {
    const t = theme();
    return v_flex()
      .id(`page-${thread.id}-${page.url}`)
      .px(8)
      .py(3)
      .rounded(6)
      .cursor_pointer()
      .hover((s) => s.bg(t.hover))
      .on_click(only((cx) => this.look(page, thread, cx)))
      .when(!!page.text, (el) => el.child(div().text_size(TEXT).line_height(LINE).child(page.text)))
      .child(h_flex()
        .gap(8)
        .child(div().flex_1().min_w(0).truncate().text_size(SMALL).text_color(t.accent).child(address))
        .child(div().flex_none().text_size(SMALL).text_color(t.dim).child(ago(page.at))));
  }

  // The pages of a server. Only the server named last is open at first.
  host({ host, pages }, first, thread) {
    const t = theme();
    if (pages.length === 1) return this.page(pages[0], `${host}${pages[0].path}`, thread);
    const key = `${thread.id} ${host}`;
    const open = this.open.get(key) ?? first;
    const all = this.whole.has(key) || pages.length <= SHOWN_PAGES + 1;
    const shown = !open ? [] : all ? pages : pages.slice(0, SHOWN_PAGES);
    return v_flex()
      .child(h_flex()
        .id(`host-${key}`)
        .gap(6)
        .px(8)
        .py(3)
        .rounded(6)
        .items_center()
        .cursor_pointer()
        .hover((s) => s.bg(t.hover))
        .on_click(only((cx) => { this.open.set(key, !open); cx.notify(); }))
        .child(svg(`mods/files/chevron-${open ? "down" : "right"}.svg`).size(11).flex_none().text_color(t.dim))
        .child(div().flex_1().min_w(0).truncate().text_size(TEXT).font_semibold().child(host))
        .child(div().flex_none().text_size(SMALL).text_color(t.dim).child(open ? `${pages.length} 件` : `${pages.length} 件 · ${ago(pages[0].at)}`)))
      .when(open, (el) => el.child(v_flex()
        .pl(17)
        .children(shown.map((page) => this.page(page, page.path, thread)))
        .when(!all, (el) => el.child(h_flex().px(8).pt(2).child(
          this.button(`more-${key}`, `ほか ${pages.length - shown.length} 件`, only((cx) => { this.whole.add(key); cx.notify(); })))))));
  }

  // What the thread wants to be looked at, on servers which are running.
  pages(thread) {
    if (!thread.pages?.length) return null;
    return v_flex()
      .gap(2)
      .child(div().text_size(SMALL).font_semibold().text_color(theme().muted).child("確認できるページ"))
      .children(byHost(thread.pages).map((host, i) => this.host(host, i === 0, thread)));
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
    const pages = this.pages(thread);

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
      .when(!!pages, (el) => el.child(pages))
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
      this.button(`filter-${id}`, label, only((cx) => { this.filter = id; cx.notify(); }), this.filter === id);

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
