// The pages on servers, without anything of the app (see t/threads-pages.t).

// [{ host, pages }] with the path of each page, in the order the hosts come first.
export function byHost(pages) {
  const hosts = new Map();
  for (const page of pages) {
    const [, host, path] = page.url.match(/^https?:\/\/([^/?#]+)(.*)$/);
    if (!hosts.has(host)) hosts.set(host, []);
    hosts.get(host).push({ ...page, path: path || "/" });
  }
  return [...hosts].map(([host, pages]) => ({ host, pages }));
}
