#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Test::More;

plan skip_all => 'needs Node.js' if system('command -v node >/dev/null') != 0;

my $rows = abs_path(dirname(__FILE__) . '/../mods/edited/rows.js');
open my $node, '|-', 'node', '--input-type=module', '-', $rows or die $!;
binmode $node, ':encoding(UTF-8)';
print {$node} <<'JS';
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(process.argv[2], "utf8");
const { flatten, wrap, columns, sideBySide, ranges, styled } =
  await import(`data:text/javascript,${encodeURIComponent(source)}`);

assert.deepEqual(wrap("", 5), [""]);
assert.deepEqual(wrap("up to the end of", 11), ["up to the ", "end of"]);
assert.deepEqual(wrap("abcdefgh", 3), ["abc", "def", "gh"]);
assert.deepEqual(wrap("日本語だ", 5), ["日本", "語だ"]);
for (let width = 2; width < 30; width++) {
  const text = "    foo(bar, 日本語 baz) + quux_long_identifier  end";
  assert.equal(wrap(text, width).join(""), text);
  assert.ok(wrap(text, width).every((piece) => columns(piece) <= width));
}

const row = (kind, text) => ({ kind, text });
assert.deepEqual(
  sideBySide([row("@", "h"), row(" ", "a"), row("-", "b"), row("-", "c"), row("+", "d"), row("-", "e")])
    .map((x) => x.head?.text ?? [x.left?.text, x.right?.text]),
  ["h", ["a", "a"], ["b", "d"], ["c", undefined], ["e", undefined]]);

assert.equal(ranges([{}, { new: 1 }, { new: 2 }, { old: 9 }, { new: 7 }], "new"), "1-2,7-7");

assert.deepEqual(styled("use Foo;", 0, [4, 1, 4, 0]), [["use ", 1], ["Foo;", 0]]);
assert.deepEqual(styled("Foo;", 4, [4, 1, 4, 0]), [["Foo;", 0]]);
assert.deepEqual(styled("e F", 2, [4, 1, 4, 0]), [["e ", 1], ["F", 0]]);
assert.deepEqual(styled("abc", 0, [2, 1]), [["ab", 1], ["c", 0]]);

assert.deepEqual(flatten([{ rows: [row("+", "a")] }, { rows: [], binary: true }], true).map((x) => [x.kind, x.file]),
  [["file", 0], ["+", 0], ["file", 1], ["note", 1]]);
assert.deepEqual(flatten([{ rows: [row("+", "a")] }], false), [{ kind: "+", text: "a", file: 0 }]);
JS
ok close($node), 'rows.js';

done_testing;
