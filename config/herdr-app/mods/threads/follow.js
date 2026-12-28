// Runs the collect.pl of a mod whenever the transcripts it reads change. A mod can
// only import its own files, so each mod which uses this has a copy: change them all
// (t/follow.t compares them).
//
// The collector prints JSON with, next to its data, what to follow:
//   watch: the folders to watch
//   files: the names of the files in them which matter
//   whole: the folders of which every file matters (optional)

import { exec, appHome, window, watchFolder, checking } from "herdr";

const TICK_MS = 1_000;
const REFRESH_MS = 30_000; // in case a watch missed something, and for the ages

export class Follower {
  // onData(data, error) gets the output of the collector, or null and why not.
  // args() are its arguments, gap the ms between two runs: a working agent writes
  // all the time.
  constructor(mod, onData, { args = () => [], gap = 700 } = {}) {
    Object.assign(this, { mod, onData, args, gap });
    this.reading = false;
    this.stale = false; // something changed since the last read
    this.readAt = 0;
    this.files = new Set();
    this.whole = new Set();
    this.watches = new Map(); // folder => pending watch
    this.stopped = false;
  }

  start(cx) {
    if (checking()) return;
    cx.timer.every(TICK_MS, (cx) => this.tick(cx));
    this.refresh(cx);
  }

  stop() {
    this.stopped = true;
    this.watch([]);
  }

  // Nobody looks at a hidden window: what changed is read when it is shown again.
  tick(cx) {
    if (window()?.visible === false) return;
    if (this.stale || Date.now() - this.readAt >= REFRESH_MS) this.refresh(cx);
  }

  refresh(cx, now = false) {
    if (now) this.readAt = 0;
    this.stale = true;
    if (this.reading || this.stopped || checking()) return;
    this.reading = true;
    cx.spawn(async (cx) => {
      try {
        while (this.stale && !this.stopped) {
          const wait = this.readAt + this.gap - Date.now();
          if (wait > 0) await cx.sleep(wait);
          this.stale = false;
          this.readAt = Date.now();
          await this.read(cx);
          cx.notify();
        }
      } finally {
        this.reading = false;
      }
    });
  }

  async read(cx) {
    try {
      const args = [`${appHome()}/mods/${this.mod}/collect.pl`, ...this.args()];
      const result = await exec("/usr/bin/perl", args, { timeout: 60_000 });
      if (result.code !== 0) throw new Error(result.stderr.trim() || `exit ${result.code}`);
      const data = JSON.parse(result.stdout);
      this.files = new Set(data.files);
      this.whole = new Set(data.whole);
      this.onData(data, null);
      if (!this.stopped) this.watch(data.watch, cx);
    } catch (error) {
      this.onData(null, String(error?.message ?? error));
    }
  }

  // Watches exactly these folders.
  watch(folders, cx) {
    for (const [folder, pending] of this.watches) {
      if (folders.includes(folder)) continue;
      this.watches.delete(folder);
      pending.cancel();
    }
    for (const folder of folders) {
      if (this.watches.has(folder)) continue;
      this.stale = true; // it may have changed before the watch began
      this.watches.set(folder, watchFolder(folder));
      cx.spawn((cx) => this.follow(folder, cx));
    }
  }

  async follow(folder, cx) {
    let pending = this.watches.get(folder);
    try {
      while (pending && this.watches.get(folder) === pending) {
        const paths = await pending;
        if (this.watches.get(folder) !== pending) return;
        if (!paths.length) break; // taken away by the app: the next read starts it again
        pending = watchFolder(folder);
        this.watches.set(folder, pending);
        if (!paths.some((path) => this.matters(folder, path))) continue;
        if (window()?.visible === false) this.stale = true;
        else this.refresh(cx);
      }
    } catch {
      // Not watchable now: the timer still reads it.
    }
    if (this.watches.get(folder) === pending) this.watches.delete(folder);
  }

  // The folder itself stands for "too many changes to list". A project folder also
  // holds the transcripts of other sessions.
  matters(folder, path) {
    const name = path.slice(path.lastIndexOf("/") + 1);
    return path === folder || this.whole.has(folder) || this.files.has(name);
  }
}
