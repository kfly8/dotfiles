#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Test::More;

plan skip_all => 'needs Node.js' if system('command -v node >/dev/null') != 0;

my $text = abs_path(dirname(__FILE__) . '/../mods/threads/text.js');
open my $node, '|-', 'node', '--input-type=module', '-', $text or die $!;
binmode $node, ':encoding(UTF-8)';
print {$node} <<'JS';
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(process.argv[2], "utf8");
const { ago, clip } = await import(`data:text/javascript,${encodeURIComponent(source)}`);

assert.equal(clip("はい", 4), "はい");
assert.equal(clip("はい、次", 4), "はい…");
assert.equal(clip("push して", 5), "push…", "no space before the mark");
assert.equal(clip("ab👍👍", 4), "ab👍…", "an emoji is not cut in half");

const now = Date.parse("2026-01-02T00:00:00Z");
assert.deepEqual(["2026-01-01T23:59:30Z", "2026-01-01T23:01:00Z", "2026-01-01T01:00:00Z", "2025-12-30T00:00:00Z", undefined]
  .map((at) => ago(at, now)), ["たった今", "59 分前", "23 時間前", "3 日前", ""]);
JS
ok close($node), 'text.js';

done_testing;
