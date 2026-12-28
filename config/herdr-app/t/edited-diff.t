#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;

binmode $_, ':encoding(UTF-8)' for map { Test::More->builder->$_ } qw(output failure_output todo_output);

my $mod  = abs_path(dirname(__FILE__) . '/../mods/edited');
my $dir  = abs_path(tempdir(CLEANUP => 1));
my $repo = "$dir/repo";
make_path("$dir/bin", $repo);
local $ENV{GIT_CONFIG_GLOBAL}  = '/dev/null';
local $ENV{HERDR_EDITED_STATE} = "$dir/state";
local $ENV{PATH}               = "$dir/bin:$ENV{PATH}";

sub git {
    system('git', '-C', $repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', @_) == 0 or die "git @_";
}

sub spew {
    my ($path, $text) = @_;
    open my $fh, '>:encoding(UTF-8)', $path or die $!;
    print {$fh} $text;
    close $fh;
}

sub commit { git('add', '-A'); git('commit', '-q', '-m', 't'); chomp(my $id = `git -C $repo rev-parse HEAD`); return $id }

sub said {
    my ($script, @args) = @_;
    open my $fh, '-|', $^X, "$mod/$script", @args or die $!;
    local $/;
    my $out = <$fh>;
    close $fh or die "$script failed\n";
    return JSON::PP->new->utf8->decode($out);
}

sub rows { [ map { join '|', $_->{kind}, $_->{old} // '', $_->{new} // '', $_->{text} } grep { $_->{kind} ne '@' } @{ $_[0]{rows} } ] }

git('init', '-q', '-b', 'main');
spew("$repo/a.txt", "一\n二\n三\n");
spew("$repo/gone.txt", "x\n");
spew("$repo/long name.txt", "x\n" x 20);
spew("$repo/.gitignore", "ignored.txt\n");
my $first = commit();

subtest 'what is not committed' => sub {
    is_deeply said('diff.pl', "$repo/a.txt")->{files}, [], 'nothing';

    spew("$repo/a.txt", "一\n二の次\n三\n");
    git('add', '-A');
    my $diff = said('diff.pl', "$repo/a.txt");
    is_deeply [ @$diff{qw(root from)} ], [ $repo, $first ];
    is_deeply rows($diff->{files}[0]), [ ' |1|1|一', '-|2||二', '+||2|二の次', ' |3|3|三' ], 'also what is staged, with the lines numbered';
    is_deeply [ @{ $diff->{files}[0] }{qw(name status added removed)} ], [ 'a.txt', 'changed', 1, 1 ];

    unlink "$repo/gone.txt" or die $!;
    is said('diff.pl', "$repo/gone.txt")->{files}[0]{status}, 'deleted';

    spew("$repo/new.txt", "\tn\n");
    my $new = said('diff.pl', "$repo/new.txt")->{files}[0];
    is_deeply [ @$new{qw(name status)}, @{ rows($new) } ], [ 'new.txt', 'created', '+||1|    n' ], 'a file Git does not know yet';
    spew("$repo/ignored.txt", "n\n");
    is_deeply said('diff.pl', "$repo/ignored.txt")->{files}, [], 'an ignored file';
    spew("$dir/outside.txt", "n\n");
    is_deeply said('diff.pl', "$dir/outside.txt"), { files => [], more => 0 }, 'outside of a repository';
};

subtest 'a pull request' => sub {
    git('mv', 'long name.txt', 'other name.txt');
    my $second = commit();
    my $url    = 'https://github.com/o/r/pull/7';
    # Instead of GitHub: it notes that it was asked, and says that the request is merged.
    my $answer = sub {
        my (%more) = @_;
        spew("$dir/answer.json", JSON::PP->new->encode({
            title => 't', state => 'closed', merged => JSON::PP::true, additions => 2, deletions => 2,
            base => { sha => $first }, head => { sha => $second, ref => 'topic' }, %more }));
    };
    spew("$dir/answer.diff", "diff --git a/b.txt b/b.txt\n--- a/b.txt\n+++ b/b.txt\n\@\@ -1 +1 \@\@\n-a\n+b\n");
    spew("$dir/bin/gh", "#!/bin/sh\necho \"\$*\" >> $dir/asked\ncase \"\$*\" in *diff*) cat $dir/answer.diff ;; *) cat $dir/answer.json ;; esac\n");
    chmod 0755, "$dir/bin/gh";
    my $asked = sub { open my $fh, '<', "$dir/asked" or return 0; my @lines = <$fh>; return scalar @lines };

    $answer->();
    my $pull = said('pulls.pl', 'list', $url)->{$url};
    is_deeply [ @$pull{qw(title state branch added removed)} ], [ 't', 'merged', 'topic', 2, 2 ];
    said('pulls.pl', 'list', $url);
    is $asked->(), 1, 'a merged one is remembered';

    my $diff = said('pulls.pl', 'diff', $url, "$dir/nowhere", $repo);
    is_deeply [ map { [ @$_{qw(name status added removed)} ] } @{ $diff->{files} } ],
        [ [ 'a.txt', 'changed', 1, 1 ], [ 'gone.txt', 'deleted', 0, 1 ], [ 'new.txt', 'created', 1, 0 ], [ 'other name.txt', 'renamed', 0, 0 ] ],
        'from the checkout which has it';
    is $diff->{files}[3]{old}, 'long name.txt';
    is $asked->(), 1, 'without GitHub';

    is_deeply [ map { $_->{name} } @{ said('pulls.pl', 'diff', $url)->{files} } ], ['b.txt'], 'from GitHub without a checkout';
    unlink "$dir/state/pulls.json" or die $!;
    $answer->(additions => 100);
    is said('pulls.pl', 'diff', $url, $repo)->{root}, undef, 'and if it says something else than the checkout';
};

done_testing;
