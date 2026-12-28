#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use Digest::SHA;
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;

my $mod = abs_path(dirname(__FILE__) . '/../mods/artifacts');
my $dir = abs_path(tempdir(CLEANUP => 1));
local $ENV{HERDR_ARTIFACTS_STATE} = $dir;

sub spew {
    my ($name, $text) = @_;
    open my $fh, '>:encoding(UTF-8)', "$dir/$name" or die $!;
    print {$fh} $text;
    close $fh;
}

sub slurp {
    my ($name) = @_;
    open my $fh, '<:encoding(UTF-8)', "$dir/$name" or return;
    local $/;
    return scalar <$fh>;
}

# In place of the viewer built from the source: it notes what it was asked for.
my $viewer = 'viewer-' . substr Digest::SHA->new(1)->addfile("$mod/viewer.swift")->hexdigest, 0, 12;
spew($viewer, "#!/bin/sh\nprintf %s \"\$1\" > '$dir/new' && mv '$dir/new' '$dir/asked'\n");
chmod 0755, "$dir/$viewer" or die $!;
spew('index.html', '<title>題名</title>');

my $json = JSON::PP->new->utf8;
is system($^X, "$mod/view.pl", 'build'), 0, 'built already';
is system($^X, "$mod/view.pl", 'open', $json->encode({ page => "$dir/index.html", title => '題名', zoom => 1.5 })), 0;
for (1 .. 50) { last if -e "$dir/asked"; select undef, undef, undef, 0.1 }
open my $fh, '<:raw', "$dir/asked" or die "not started: $!";
is_deeply $json->decode(do { local $/; <$fh> }), { page => "$dir/_view.html", title => '題名', zoom => 1.5 };
is slurp('_view.html'),
    '<!DOCTYPE html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>題名</title>',
    'with what claude.ai adds';

open my $none, '-|', "$^X '$mod/view.pl' open '{\"page\":\"$dir/none.html\"}' 2>&1" or die $!;
like do { local $/; <$none> }, qr/none\.html: No such file/, 'without a page';
ok !close $none;

done_testing;
