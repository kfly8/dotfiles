// The files of a group as a tree, and the icons of their names, without anything of the
// app (see t/edited-tree.t).

const isIgnored = (file) => file.state === "ignored";

// { groups, ignored }: what to show of the groups, and how many files Git ignores there
// are in all. A group with nothing else is left out unless they are shown.
export function visible(groups, showIgnored) {
  const ignored = groups.reduce((n, group) => n + group.files.filter(isIgnored).length + (group.moreIgnored ?? 0), 0);
  const shown = groups.map((group) => showIgnored
    ? { ...group, more: group.more + (group.moreIgnored ?? 0) }
    : { ...group, files: group.files.filter((file) => !isIgnored(file)) });
  return { groups: shown.filter((group) => group.files.length), ignored };
}

// How many of the files are to be committed.
export const changedIn = (files) => files.filter((file) => file.state && !isIgnored(file)).length;

// { folders: Map name => node, files, count, changed, ignored, at } of the files of a
// group: how many there are, how many of them are not committed, whether Git ignores
// all of them, and the newest at, all with what is in its folders. A folder which only
// holds another folder is joined with it.
export function tree(files) {
  const root = { folders: new Map(), files: [] };
  for (const file of files) {
    const parts = file.name.split("/");
    let node = root;
    for (const part of parts.slice(0, -1)) {
      if (!node.folders.has(part)) node.folders.set(part, { folders: new Map(), files: [] });
      node = node.folders.get(part);
    }
    node.files.push({ ...file, base: parts.at(-1) });
  }
  const join = (node) => {
    const folders = new Map();
    for (let [name, child] of node.folders) {
      while (child.files.length === 0 && child.folders.size === 1) {
        const [[next, only]] = child.folders;
        name = `${name}/${next}`;
        child = only;
      }
      folders.set(name, join(child));
    }
    const inside = [...folders.values()];
    return {
      folders,
      files: node.files,
      count: inside.reduce((n, x) => n + x.count, node.files.length),
      changed: inside.reduce((n, x) => n + x.changed, changedIn(node.files)),
      ignored: node.files.every(isIgnored) && inside.every((x) => x.ignored),
      at: [...node.files, ...inside].reduce((at, x) => (x.at > at ? x.at : at), ""),
    };
  };
  return join(root);
}

// The [glyph, color] of a file name in what icons.lua prints, found in the way
// nvim-web-devicons does: the whole name, else its longest known extension.
export function iconOf({ icons, file }, name) {
  let key = name.toLowerCase();
  while (!Object.hasOwn(icons, key)) {
    const dot = key.indexOf(".");
    if (dot < 0) return file;
    key = key.slice(dot + 1);
  }
  return icons[key];
}
