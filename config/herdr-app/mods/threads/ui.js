// What both panels share.

import { focused, agents } from "herdr";

export const TEXT = 15; // px before zoom: this is read, not glanced at
export const LINE = "24px"; // a bare number would be a multiplier
export const SMALL = 13;
export const RAIL = 160; // narrower than this, the sidebar is folded and has no room for text

// A click on a part of a card, which can be clicked as well.
export const only = (act) => (_event, cx) => { cx.stop_propagation(); act(cx); };

// Of these threads the one of the focused terminal, else of every agent in the shown tab.
export function ofShownTab(threads) {
  const shown = focused();
  if (!shown) return [];
  const mine = threads.filter((x) => x.terminal === shown.terminal);
  if (mine.length) return mine;
  const tab = new Set(agents().filter((a) => a.tab === shown.tab).map((a) => a.address));
  return threads.filter((x) => tab.has(x.terminal));
}
