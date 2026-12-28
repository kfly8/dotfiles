// The rows of a diff, without anything of the app (see t/edited-rows.t).

// All rows of the files, each with the index of its file. With titles there is one of
// the kind "file" before each file.
export function flatten(files, titles) {
  return files.flatMap((file, i) => [
    ...(titles ? [{ kind: "file", file: i }] : []),
    ...file.rows.map((row) => ({ ...row, file: i })),
    ...(titles && !file.rows.length ? [{ kind: "note", text: file.binary ? "バイナリファイル" : "中身の変更はありません", file: i }] : []),
  ]);
}

const cells = (char) => (char.codePointAt(0) > 0x2e7f ? 2 : 1);

export function columns(text) {
  let n = 0;
  for (const char of text) n += cells(char);
  return n;
}

// The text in pieces which fit into that many columns, cut after a space if there is
// one in the second half of a piece.
export function wrap(text, width) {
  const pieces = [];
  let piece = "";
  let used = 0;
  for (const char of text) {
    if (used + cells(char) > width) {
      const cut = piece.lastIndexOf(" ") + 1;
      const at = cut > piece.length / 2 ? cut : piece.length;
      pieces.push(piece.slice(0, at));
      piece = piece.slice(at);
      used = columns(piece);
    }
    piece += char;
    used += cells(char);
  }
  return [...pieces, piece];
}

// The rows of a diff side by side: removed lines next to the added ones which
// follow them. [{ head } | { left, right }], where a side can be missing and a head is
// a row that goes across.
export function sideBySide(rows) {
  const out = [];
  let removed = [];
  let added = [];
  const flush = () => {
    for (let i = 0; i < Math.max(removed.length, added.length); i++) out.push({ left: removed[i], right: added[i] });
    removed = [];
    added = [];
  };
  for (const row of rows) {
    if (row.kind === "-") {
      if (added.length) flush();
      removed.push(row);
    } else if (row.kind === "+") added.push(row);
    else {
      flush();
      out.push(row.kind === " " ? { left: row, right: row } : { head: row });
    }
  }
  flush();
  return out;
}

// The numbers of the lines on one side of a diff, like "1-20,45-60".
export function ranges(rows, side) {
  const out = [];
  for (const row of rows) {
    const n = row[side];
    if (n === undefined) continue;
    if (out.length && out.at(-1)[1] === n - 1) out.at(-1)[1] = n;
    else out.push([n, n]);
  }
  return out.map(([from, to]) => `${from}-${to}`).join(",");
}

// A part of a line as [text, style] pairs. runs: [length, style, ...], see colors.lua.
export function styled(text, start, runs) {
  const out = [];
  const end = start + text.length;
  let at = 0;
  for (let i = 0; i < runs.length && at < end; i += 2) {
    const from = Math.max(at, start);
    at += runs[i];
    if (at > from) out.push([text.slice(from - start, at - start), runs[i + 1]]);
  }
  if (at < end) out.push([text.slice(Math.max(0, at - start)), 0]);
  return out;
}
