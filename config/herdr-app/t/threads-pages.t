#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Test::More;

plan skip_all => 'needs Node.js' if system('command -v node >/dev/null') != 0;

my $pages = abs_path(dirname(__FILE__) . '/../mods/threads/pages.js');
open my $node, '|-', 'node', '--input-type=module', '-', $pages or die $!;
binmode $node, ':encoding(UTF-8)';
print {$node} <<'JS';
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(process.argv[2], "utf8");
const { byHost } = await import(`data:text/javascript,${encodeURIComponent(source)}`);

const page = (url) => ({ url, text: "t" });
assert.deepEqual(byHost([]), []);
assert.deepEqual(
  byHost([page("http://localhost:1/a?b#c"), page("https://localhost:2"), page("http://localhost:1/"), page("http://localhost:10?x")])
    .map(({ host, pages }) => [host, pages.map((p) => p.path)]),
  [["localhost:1", ["/a?b#c", "/"]], ["localhost:2", ["/"]], ["localhost:10", ["?x"]]]);
assert.equal(byHost([page("http://[::1]:5173/")])[0].host, "[::1]:5173");
assert.equal(byHost([page("http://localhost:1/a")])[0].pages[0].text, "t");
JS
ok close($node), 'pages.js';

done_testing;
