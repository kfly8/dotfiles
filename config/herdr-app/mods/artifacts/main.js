// The artifacts published by Claude Code on this machine, with the ones which
// ask for a confirmation on top. collect.pl reads them from the transcripts.
//
// As a panel (props.part "panel") it follows the thread of the shown tab, and a
// row opens its preview in a dialog. As an overlay the preview replaces the list.
// The panel draws the previews of what it lists ahead of time, one at a time.
//
// "Confirmed" is remembered per published version, so an artifact published
// again comes back as unconfirmed.

import { View, div, image } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import {
  exec, appHome, props, openOverlay, closeOverlay, run, shared, setShared,
  setBadge, notify, theme, settings, focused, agents, window, checking,
} from "herdr";

const DONE = "artifacts.done";
const PREVIEWS = "artifact-previews";
const TICK_MS = 5_000;
const REFRESH_MS = 30_000;
const HIDDEN_REFRESH_MS = 60_000; // still often enough to have the preview ready
const SHOWN_QUESTIONS = 4;
const AHEAD = 5; // previews drawn before they are asked for

function ago(iso) {
  const minutes = Math.floor((Date.now() - Date.parse(iso)) / 60_000);
  if (!Number.isFinite(minutes)) return "";
  if (minutes < 1) return "たった今";
  if (minutes < 60) return `${minutes} 分前`;
  if (minutes < 60 * 24) return `${Math.floor(minutes / 60)} 時間前`;
  return `${Math.floor(minutes / 60 / 24)} 日前`;
}

async function script(name, args = []) {
  const result = await exec("/usr/bin/perl", [`${appHome()}/mods/artifacts/${name}`, ...args], { timeout: 120_000 });
  if (result.code !== 0) throw new Error(result.stderr.trim() || `exit ${result.code}`);
  return JSON.parse(result.stdout);
}

export default class Artifacts extends View {
  init(_props, cx) {
    const given = props() ?? {};
    this.panel = given.part === "panel";
    this.opened = given.url ?? null; // a dialog for this artifact only
    this.url = this.opened;
    this.filter = this.panel ? "thread" : "all";
    this.items = null;
    this.live = {};
    this.error = null;
    this.loading = false;
    this.refreshed = 0;
    this.badge = null;
    this.previews = {};
    this.drawing = false;
    this.width = 0;
    // The panel hands over what it already has, to show before the collector runs.
    if (given.item) {
      this.items = [given.item];
      if (given.preview) this.previews[this.previewKey(given.item)] = given.preview;
    }
    if (checking()) return;
    cx.timer.every(TICK_MS, (cx) => this.tick(cx));
    this.preview(cx);
    this.refresh(cx);
  }

  // Without a pane nothing updates the badge, so do not leave a stale one.
  async close() {
    if (this.badge !== null) setBadge(null);
  }

  tick(cx) {
    // An agent which just started is not known yet.
    const terminal = focused()?.terminal;
    const unknown = terminal && !this.live[terminal] && agents().some((a) => a.address === terminal);
    const every = window()?.visible === false ? HIDDEN_REFRESH_MS : REFRESH_MS;
    if (unknown || Date.now() - this.refreshed >= every) this.refresh(cx);
    this.drawAhead(cx);
  }

  refresh(cx) {
    if (this.loading) return;
    this.loading = true;
    this.refreshed = Date.now();
    cx.spawn(async (cx) => {
      try {
        const data = await script("collect.pl");
        this.announce(data.items);
        this.items = data.items;
        this.live = data.live;
        this.error = null;
        this.preview(cx);
        this.drawAhead(cx);
      } catch (error) {
        this.error = String(error?.message ?? error);
      }
      this.loading = false;
      cx.notify();
    });
  }

  selected() {
    return this.url ? (this.items ?? []).find((i) => i.url === this.url) : null;
  }

  previewKey(item) {
    return `${item.url} ${item.updated}`;
  }

  async draw(item) {
    const key = this.previewKey(item);
    this.previews[key] = { loading: true };
    try {
      this.previews[key] = await script("render.pl", [item.page, `${appHome()}/${PREVIEWS}`, settings().dark ? "dark" : "light"]);
    } catch (error) {
      this.previews[key] = { error: String(error?.message ?? error) };
    }
  }

  // Draw the picture of the shown artifact, once per published version.
  preview(cx) {
    const item = this.selected();
    if (!item?.page || this.previews[this.previewKey(item)]) return;
    cx.spawn(async (cx) => {
      await this.draw(item);
      cx.notify();
    });
  }

  // What a click is likely to ask for: the shown thread's, the unconfirmed, the newest.
  nextAhead() {
    const ids = new Set(this.shownThreads().map((x) => x.id));
    const items = (this.items ?? []).filter((i) => i.page);
    const mine = items.filter((i) => i.threads.some((x) => ids.has(x.id))).slice(0, AHEAD);
    const pending = items.filter((i) => this.isPending(i)).slice(0, AHEAD);
    return [...mine, ...pending, ...items.slice(0, AHEAD)].find((i) => !this.previews[this.previewKey(i)]);
  }

  // One at a time, to leave the machine to the agents.
  drawAhead(cx) {
    if (!this.panel || this.drawing || !this.nextAhead()) return;
    this.drawing = true;
    cx.spawn(async (cx) => {
      for (let item = this.nextAhead(); item; item = this.nextAhead()) {
        await this.draw(item);
      }
      this.drawing = false;
      cx.notify();
    });
  }

  isPending(item) {
    return item.confirm.length > 0 && (shared(DONE) ?? {})[item.url] !== item.updated;
  }

  // The threads of the focused terminal, else of every agent in the shown tab.
  shownThreads() {
    const here = focused();
    if (!here) return [];
    if (this.live[here.terminal]) return [this.live[here.terminal]];
    return agents().filter((a) => a.tab === here.tab).map((a) => this.live[a.address]).filter(Boolean);
  }

  terminalOf(thread) {
    return Object.keys(this.live).find((t) => this.live[t].id === thread?.id);
  }

  // Only a panel or a pane stays around to notice new questions.
  announce(items) {
    if (props()?.overlay || !this.items) return;
    const known = new Set(this.items.filter((i) => i.confirm.length).map((i) => `${i.url} ${i.updated}`));
    for (const item of items) {
      if (this.isPending(item) && !known.has(`${item.url} ${item.updated}`)) {
        notify({ title: "確認事項があります", body: item.title, level: "warning" });
      }
    }
  }

  confirm(items, confirmed, cx) {
    const done = { ...(shared(DONE) ?? {}) };
    for (const item of items) {
      if (confirmed) done[item.url] = item.updated;
      else delete done[item.url];
    }
    setShared(DONE, done);
    cx.notify();
  }

  open(item, cx) {
    if (this.panel) {
      const drawn = this.previews[this.previewKey(item)];
      openOverlay({
        mod: "artifacts",
        props: { url: item.url, item, preview: drawn?.file ? drawn : null },
        kind: "dialog",
        width: 960,
        height: 0.9,
      });
      return;
    }
    this.url = item.url;
    this.preview(cx);
    cx.notify();
  }

  button(id, label, onClick, active = false) {
    const t = theme();
    return div()
      .id(id)
      .flex_none()
      .px(8)
      .py(3)
      .rounded(6)
      .border(1)
      .border_color(t.border)
      .bg(active ? t.selected : t.surface)
      .text_color(active ? t.foreground : t.muted)
      .text_size(12)
      .hover((s) => s.bg(t.hover))
      .on_click((_event, cx) => onClick(cx))
      .child(label);
  }

  mark(label, color) {
    return div().flex_none().px(5).rounded(4).bg(color).text_color(theme().background)
      .text_size(11).font_semibold().child(label);
  }

  doneButton(item) {
    if (!item.confirm.length) return null;
    return this.isPending(item)
      ? this.button(`done-${item.url}`, "確認した", (cx) => this.confirm([item], true, cx))
      : this.button(`undo-${item.url}`, "戻す", (cx) => this.confirm([item], false, cx));
  }

  row(item, showThread) {
    const t = theme();
    const pending = this.isPending(item);
    const finished = !pending && item.confirmed.length > 0 && !item.confirm.length;
    const questions = pending ? item.confirm.filter((q) => q !== item.title) : [];
    const more = questions.length - SHOWN_QUESTIONS;
    const thread = showThread ? item.threads[0]?.title : null;
    const button = this.doneButton(item);
    const meta = [ago(item.updated), !pending && item.confirm.length ? "確認済み" : ""].filter(Boolean).join(" · ");

    const body = v_flex()
      .id(`open-${item.url}`)
      .min_w(0)
      .gap(2)
      .on_click((_event, cx) => this.open(item, cx))
      .child(
        h_flex()
          .gap(6)
          .items_center()
          .when(pending, (el) => el.child(this.mark("要確認", t.blocked)))
          .when(finished, (el) => el.child(this.mark("完了", t.done)))
          .child(div().flex_1().min_w(0).truncate().text_size(13).text_color(pending ? t.foreground : t.muted)
            .when(pending, (el) => el.font_semibold())
            .child(item.title)))
      .children(questions.slice(0, SHOWN_QUESTIONS).map((q) =>
        div().truncate().pl(4).text_size(12).text_color(t.foreground).child(`・${q}`)))
      .when(more > 0, (el) => el.child(div().pl(4).text_size(12).text_color(t.muted).child(`ほか ${more} 件`)))
      .when(!!thread, (el) => el.child(div().truncate().text_size(11).text_color(t.muted).child(`スレッド: ${thread}`)));

    return v_flex()
      .id(`row-${item.url}`)
      .flex_none()
      .gap(4)
      .px(12)
      .py(8)
      .border_b_1()
      .border_color(t.border)
      .hover((s) => s.bg(t.hover))
      .child(body)
      .child(
        h_flex()
          .gap(8)
          .items_center()
          .child(div().flex_1().min_w(0).truncate().text_size(11).text_color(t.dim).child(meta))
          .when(!!button, (el) => el.child(button)));
  }

  list(cx) {
    const t = theme();
    const overlay = props()?.overlay;
    const items = this.items ?? [];
    const pending = items.filter((i) => this.isPending(i));
    const threads = this.shownThreads();
    const ids = new Set(threads.map((x) => x.id));
    const mine = items.filter((i) => i.threads.some((x) => ids.has(x.id)));
    const pendingFirst = (list) => [...list.filter((i) => this.isPending(i)), ...list.filter((i) => !this.isPending(i))];
    const shown = pendingFirst(this.filter === "pending" ? pending : this.filter === "thread" ? mine : items);
    const elsewhere = pending.filter((i) => !mine.includes(i)).length;

    const tab = (id, label) =>
      this.button(`filter-${id}`, label, (cx) => { this.filter = id; cx.notify(); }, this.filter === id);

    const header = v_flex()
      .flex_none()
      .gap(6)
      .px(12)
      .py(8)
      .border_b_1()
      .border_color(t.border)
      .child(
        h_flex()
          .gap(6)
          .items_center()
          .child(div().flex_1().min_w(0).truncate().text_size(14).font_semibold().child("Artifacts"))
          .child(this.button("reload", "更新", (cx) => { this.refresh(cx); cx.notify(); }))
          .when(!!overlay, (el) => el.child(this.button("close", "×", () => closeOverlay(overlay)))))
      .child(
        h_flex()
          .gap(6)
          .flex_wrap()
          .child(tab("thread", `このスレッド ${mine.length}`))
          .child(tab("pending", `要確認 ${pending.length}`))
          .child(tab("all", `すべて ${items.length}`)))
      .when(this.filter === "thread" && threads.length > 0, (el) =>
        el.child(div().truncate().text_size(12).text_color(t.muted).child(threads.map((x) => x.title).join(" / "))))
      .when(this.filter === "pending" && pending.length > 0, (el) =>
        el.child(h_flex().child(this.button("done-all", "すべて確認済みに", (cx) => this.confirm(pending, true, cx)))));

    const empty = {
      thread: threads.length ? "このスレッドのアーティファクトはまだありません" : "このタブには Claude Code のスレッドがありません",
      pending: "確認事項はありません",
      all: "アーティファクトはまだありません",
    };
    const message = this.error
      ? `読み込めませんでした: ${this.error}`
      : this.items === null ? "読み込んでいます…" : shown.length === 0 ? empty[this.filter] : null;

    return v_flex()
      .size_full()
      .child(header)
      .when(message !== null, (el) => el.child(div().px(12).py(12).text_size(13).text_color(t.muted).child(message)))
      .child(
        v_flex()
          .id("list")
          .flex_1()
          .min_h_0()
          .overflow_y_scrollbar()
          .children(shown.map((item) => this.row(item, this.filter !== "thread")))
          .when(this.filter === "thread" && elsewhere > 0, (el) =>
            el.child(h_flex().flex_none().px(12).py(8).child(
              this.button("elsewhere", `ほかのスレッドに要確認 ${elsewhere} 件`, (cx) => { this.filter = "pending"; cx.notify(); })))));
  }

  detail(item) {
    const t = theme();
    const overlay = props()?.overlay;
    const thread = item.threads[0];
    const terminal = this.terminalOf(thread);
    const preview = this.previews[this.previewKey(item)];
    // on_size_change reports window px; sizes are written before zoom.
    const width = Math.max(200, this.width / settings().zoom - 32);
    const button = this.doneButton(item);

    const section = (title, lines) =>
      v_flex().flex_none().gap(2)
        .child(div().text_size(12).font_semibold().text_color(t.muted).child(title))
        .children(lines.map((line) => div().text_size(13).child(`・${line}`)));

    const note = (text) => div().text_size(13).text_color(t.muted).child(text);

    return v_flex()
      .size_full()
      .child(
        h_flex()
          .flex_none()
          .gap(6)
          .px(12)
          .py(8)
          .items_center()
          .border_b_1()
          .border_color(t.border)
          .when(!this.opened, (el) => el.child(this.button("back", "← 一覧", (cx) => { this.url = null; cx.notify(); })))
          .child(div().flex_1().min_w(0).truncate().text_size(14).font_semibold().child(item.title))
          .when(!!button, (el) => el.child(button))
          .child(this.button("browser", "ブラウザーで開く", (cx) => cx.open_url(item.url)))
          .when(!!overlay, (el) => el.child(this.button("close", "×", () => closeOverlay(overlay)))))
      .child(
        v_flex()
          .id("detail")
          .flex_1()
          .min_h_0()
          .overflow_y_scrollbar()
          .gap(12)
          .px(16)
          .py(12)
          .when(!!thread, (el) => el.child(
            h_flex().flex_none().gap(8).items_center()
              .child(div().min_w(0).truncate().text_size(12).text_color(t.muted).child(`スレッド: ${thread.title || thread.id}`))
              .when(!!terminal, (row) => row.child(this.button("jump", "スレッドへ移動", () => {
                run("agent.focus", { terminal });
                if (overlay) closeOverlay(overlay);
              })))))
          .when(item.confirm.length > 0, (el) => el.child(section(this.isPending(item) ? "確認事項" : "確認事項 (確認済み)", item.confirm)))
          .when(item.confirmed.length > 0, (el) => el.child(section("完了した確認", item.confirmed)))
          .when(!item.page, (el) => el.child(note("元のファイルが残っていないため、プレビューできません")))
          .when(!!item.page && (!preview || preview.loading), (el) => el.child(note("プレビューを作っています…")))
          .when(!!preview?.error, (el) => el.child(note(`プレビューを作れませんでした: ${preview.error}`)))
          .when(!!preview?.file, (el) => el.child(
            image(`${PREVIEWS}/${preview.file}`).flex_none().w(width).h(Math.round(width * preview.height / preview.width)))));
  }

  render(cx) {
    const t = theme();
    const overlay = props()?.overlay;

    // The overlay is closed again, so only a panel or a pane keeps the Dock badge.
    const count = (this.items ?? []).filter((i) => this.isPending(i)).length;
    const badge = count ? String(count) : null;
    if (!overlay && this.items && badge !== this.badge) {
      this.badge = badge;
      setBadge(badge);
    }

    const item = this.selected();
    return v_flex()
      .id("root")
      .on_size_change((size, cx) => { this.width = size.width; cx.notify(); })
      .size_full()
      .bg(t.surface)
      .text_color(t.foreground)
      .child(item ? this.detail(item) : this.list(cx));
  }
}
