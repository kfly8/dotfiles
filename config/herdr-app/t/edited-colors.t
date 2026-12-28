#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;

plan skip_all => 'needs Neovim' if system('command -v nvim >/dev/null') != 0;

my $script = abs_path(dirname(__FILE__) . '/../mods/edited/colors.lua');
my $dir    = abs_path(tempdir(CLEANUP => 1));

sub spew {
    my ($name, $text) = @_;
    open my $fh, '>:encoding(UTF-8)', "$dir/$name" or die $!;
    print {$fh} $text;
    close $fh;
}

# What it says, of { name, commit, lines } if any.
sub colors {
    my (@files) = @_;
    my @env = @files ? 'EDITED_FILES=' . JSON::PP->new->utf8->encode({ root => $dir, files => \@files }) : ();
    open my $fh, '-|', 'env', @env,
        'nvim', '--clean', '--headless', '--cmd', 'set eventignore=all', '-c', "luafile $script", '-c', 'qa!' or die $!;
    local $/;
    my $out = <$fh>;
    close $fh;
    return JSON::PP->new->utf8->decode($out);
}

# [[text, whether it has a color], ...]
sub parts {
    my ($text, $runs) = @_;
    my ($at, @out) = (0);
    for (my $i = 0; $i < @$runs; $i += 2) {
        push @out, [ substr($text, $at, $runs->[$i]), $runs->[ $i + 1 ] ? 1 : 0 ];
        $at += $runs->[$i];
    }
    return \@out;
}

like colors()->{scheme}{syntax}{keyword}, qr/\A#[0-9a-f]{6}\z/, 'the color scheme alone';

spew('a.lua', "-- 注釈\nlocal x = '日本'\n");
spew('a.pl', "=pod\n\n" . ("text\n" x 300) . "if unless\n\n=cut\n\n\tif (1) { }\n");
my ($lua, $missing, $perl) = @{ colors(
    { name => 'a.lua', lines => '1-9' }, { name => 'missing.lua', lines => '1-9' }, { name => 'a.pl', lines => '303-303,307-307' },
)->{files} };
is_deeply [ sort keys %$lua ], [ 1, 2 ], 'not more lines than there are';
is_deeply parts('-- 注釈', $lua->{1}), [ [ '-- 注釈', 1 ] ], 'the length is in characters';
is_deeply $missing, {}, 'a missing file does not matter to the others';
is scalar(@{ $perl->{303} }), 2, 'Pod is not taken for code, also far below its beginning';
is_deeply parts('    if (1) { }', $perl->{307})->[0], [ '    ', 0 ], 'a tab is 4 spaces';
is $perl->{304}, undef, 'only the wanted lines';

is system('git', '-C', $dir, 'init', '-q'), 0;
system('git', '-C', $dir, 'add', '-A');
system('git', '-C', $dir, '-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '-q', '-m', 't');
spew('a.lua', "x = 1\n");
my ($new, $old) = @{ colors({ name => 'a.lua', lines => '1-1' }, { name => 'a.lua', commit => 'HEAD', lines => '1-1' })->{files} };
is_deeply parts('-- 注釈', $old->{1}), [ [ '-- 注釈', 1 ] ], 'the older version';
isnt $new->{1}[0], 5, 'and the newer one';

done_testing;
