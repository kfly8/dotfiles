#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;

use File::Basename qw(dirname);
use File::Compare qw(compare);
use Test::More;

my ($first, @others) = glob dirname(__FILE__) . '/../mods/*/follow.js';
ok @others, 'more than one mod follows the transcripts';
is compare($first, $_), 0, "$_ is the same as $first" for @others;

done_testing;
