// The colors of the person's Neovim (see colors.lua). Without it, those of the app.

import { exec, appHome, shared, setShared, theme } from "herdr";

const SCHEME = "edited.scheme"; // shared: the color scheme, to have it at once

// The colors to draw a file with.
export function scheme() {
  const t = theme();
  const own = shared(SCHEME) ?? {};
  return {
    fg: own.fg ?? t.foreground,
    bg: own.bg ?? t.surface,
    dim: own.dim ?? t.dim,
    added: own.added ?? `${t.ansi2}22`,
    removed: own.removed ?? `${t.ansi1}22`,
    addedText: own.addedText ?? t.ansi2,
    removedText: own.removedText ?? t.ansi1,
    syntax: {
      keyword: t.ansi5, string: t.ansi2, comment: t.dim, function: t.ansi4, type: t.ansi3, number: t.ansi1,
      constant: t.ansi6, heading: t.ansi4, link: t.ansi6, code: t.ansi2, quote: t.muted, ...own.syntax,
    },
  };
}

// What a Lua script of this mod prints as JSON in the person's Neovim. Fails without it.
export async function neovim(script, env = []) {
  const result = await exec("/usr/bin/env", [
    ...env, "nvim", "--headless", "--cmd", "set eventignore=all", "-c", `luafile ${appHome()}/mods/edited/${script}`, "-c", "qa!",
  ], { timeout: 15_000 });
  return JSON.parse(result.stdout.slice(result.stdout.indexOf("{")));
}

// Asks Neovim for its colors, and how it highlights these files (what colors.lua gets
// and prints), if any. Null if it cannot tell. The scheme is kept for scheme().
export async function askNeovim(files) {
  try {
    const colors = await neovim("colors.lua", files ? [`EDITED_FILES=${JSON.stringify(files)}`] : []);
    if (JSON.stringify(colors.scheme) !== JSON.stringify(shared(SCHEME))) setShared(SCHEME, colors.scheme);
    return colors;
  } catch {
    return null;
  }
}
