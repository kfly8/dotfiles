// Texts of the panels, without anything of the app (see t/threads-text.t).

export function ago(iso, now = Date.now()) {
  const minutes = Math.floor((now - Date.parse(iso)) / 60_000);
  if (!Number.isFinite(minutes)) return "";
  if (minutes < 1) return "たった今";
  if (minutes < 60) return `${minutes} 分前`;
  if (minutes < 60 * 24) return `${Math.floor(minutes / 60)} 時間前`;
  return `${Math.floor(minutes / 60 / 24)} 日前`;
}

// What fits into so many columns, of which a Japanese character takes two.
export function clip(text, columns) {
  let used = 0;
  let end = 0;
  for (const char of text) {
    used += char.codePointAt(0) < 0x1100 ? 1 : 2;
    if (used > columns) return `${text.slice(0, end).trimEnd()}…`;
    end += char.length;
  }
  return text;
}
