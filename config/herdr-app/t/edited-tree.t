#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Test::More;

plan skip_all => 'needs Node.js' if system('command -v node >/dev/null') != 0;

my $tree = abs_path(dirname(__FILE__) . '/../mods/edited/tree.js');
open my $node, '|-', 'node', '--input-type=module', '-', $tree or die $!;
binmode $node, ':encoding(UTF-8)';
print {$node} <<'JS';
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(process.argv[2], "utf8");
const { visible, tree, iconOf } = await import(`data:text/javascript,${encodeURIComponent(source)}`);

const file = (name, state, at = "1") => ({ name, state, at });
const groups = [
  { name: "only", more: 0, moreIgnored: 0, files: [file("a.log", "ignored")] },
  { name: "both", more: 1, moreIgnored: 2, files: [file("b.log", "ignored"), file("c.js", "edited")] },
  { name: "scratch", more: 3, files: [file("plan.md")] },
];
const names = (shown) => shown.groups.map((group) => [group.name, group.more, group.files.map((f) => f.name)]);
assert.deepEqual(names(visible(groups, false)), [["both", 1, ["c.js"]], ["scratch", 3, ["plan.md"]]]);
assert.deepEqual(names(visible(groups, true)),
  [["only", 0, ["a.log"]], ["both", 3, ["b.log", "c.js"]], ["scratch", 3, ["plan.md"]]]);
assert.equal(visible(groups, false).ignored, 4);
assert.equal(visible(groups, true).ignored, 4);
assert.deepEqual(visible([], false), { groups: [], ignored: 0 });

const root = tree([
  file("lib/A/b.pm", "edited", "2"), file("lib/A/c.pm", undefined, "3"),
  file("out/x/y", "ignored"), file("out/z", "ignored"),
  file("t/a.t", "ignored"), file("t/b.t", "created"), file("top"),
]);
assert.deepEqual([...root.folders].map(([name, x]) => [name, x.count, x.changed, x.ignored, x.at]), [
  ["lib/A", 2, 1, false, "3"], ["out", 2, 0, true, "1"], ["t", 2, 1, false, "1"],
]);
assert.deepEqual([root.count, root.changed, root.ignored, root.at], [7, 2, false, "3"]);
assert.deepEqual(root.files.map((f) => f.base), ["top"]);

const icons = { file: ["?"], icons: { "package.json": ["npm"], json: ["json"], "test.ts": ["test"], ts: ["ts"], gitignore: ["git"] } };
const found = (name) => iconOf(icons, name)[0];
assert.equal(found("package.json"), "npm");
assert.equal(found("Package.JSON"), "npm");
assert.equal(found("tsconfig.json"), "json");
assert.equal(found("a.b.test.ts"), "test");
assert.equal(found("a.b.ts"), "ts");
assert.equal(found(".gitignore"), "git");
assert.equal(found("Changes"), "?");
assert.equal(found("a.constructor"), "?");
assert.equal(found("a."), "?");
JS
ok close($node), 'tree.js';

done_testing;
