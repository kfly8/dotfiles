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
use POSIX qw(strftime);
use Test::More;

binmode $_, ':encoding(UTF-8)' for map { Test::More->builder->$_ } qw(output failure_output todo_output);

my $script = dirname(__FILE__) . '/../mods/edited/collect.pl';
my $dir    = abs_path(tempdir(CLEANUP => 1));
my ($repo, $home, $scratch) = ("$dir/src/repo", "$dir/home", "$dir/s/1/scratchpad");
make_path("$dir/projects/p", "$dir/sessions", $repo, $home, $scratch);
local $ENV{HOME}                     = $home;
local $ENV{HERDR_ARTIFACTS_PROJECTS} = "$dir/projects";
local $ENV{HERDR_ARTIFACTS_SESSIONS} = "$dir/sessions";
local $ENV{HERDR_EDITED_STATE}       = "$dir/state";

local $ENV{GIT_CONFIG_GLOBAL}        = '/dev/null';
system('git', 'init', '-q', $repo) == 0 or die 'git init';

my $json = JSON::PP->new->utf8;
my $T    = 1_767_225_600;    # 2026-01-01T00:00:00Z
sub at { strftime('%Y-%m-%dT%H:%M:%S.000Z', gmtime $T + $_[0]) }

sub spew {
    my ($path, $text, $mtime) = @_;
    make_path(dirname($path));
    open my $fh, '>>:raw', $path or die "$path: $!";
    print {$fh} $text;
    close $fh;
    utime $T + $mtime, $T + $mtime, $path if defined $mtime;
}

sub append {
    my ($file, @entries) = @_;
    spew("$dir/projects/p/$file", $json->canonical->encode($_) . "\n") for @entries;
}

sub bash {
    my ($id, $from, $to, $command, %result) = @_;
    return (
        { timestamp => at($from), cwd => $repo, message => { content => [
            { type => 'tool_use', id => $id, name => 'Bash', input => { command => $command } } ] } },
        { timestamp => at($to), cwd => $repo, toolUseResult => \%result, message => { content => [
            { type => 'tool_result', tool_use_id => $id, content => 'ok' } ] } },
    );
}

# A process which looks like Claude Code in the Herdr terminal t1.
my $pid = fork // die $!;
if (!$pid) {
    $ENV{HC_TERMINAL_ID} = 't1';
    exec $^X, '-e', 'sleep 60' or die $!;
}
END { local $?; kill TERM => $pid if $pid }
spew("$dir/sessions/$pid.json", $json->encode({ pid => $pid, sessionId => 's1' }));
for (1 .. 50) { last if `ps eww -o command= -p $pid` =~ /HC_TERMINAL_ID=t1/; select undef, undef, undef, 0.1 }
plan skip_all => 'ps does not show the environment here' unless `ps eww -o command= -p $pid` =~ /HC_TERMINAL_ID=t1/;

sub collect {
    open my $fh, '-|', $^X, $script, @_ or die $!;
    local $/;
    my $out = <$fh>;
    close $fh or die "collect.pl failed\n";
    return $json->decode($out);
}

# { root => { name => state } }
sub edited {
    return { map { my $g = $_; $g->{root} => { map { $_->{name} => $_->{state} } @{ $g->{files} } } } @{ collect('files', 't1')->{groups} // [] } };
}

is_deeply edited(), {}, 'nothing was said yet';
is collect('files', 't2')->{session}, undef, 'not a thread';

sub git {
    system('git', '-C', $repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', @_) == 0 or die "git @_";
}

subtest 'files edited with a tool' => sub {
    spew("$repo/$_", 'x', 0) for qw(done.pl lib/a.pl removed.pl);
    git('add', '-A');
    git('commit', '-q', '-m', 't');
    spew("$repo/$_", 'y', 0) for qw(new.md lib/a.pl);
    unlink "$repo/removed.pl" or die $!;
    append('s1.jsonl',
        (map { { timestamp => at(1), toolUseResult => { filePath => "$repo/$_", structuredPatch => [] } } }
            qw(done.pl new.md removed.pl for-a-moment.pl)),
        { timestamp => at(3), toolUseResult => { type => 'create', filePath => "$repo/new.md", structuredPatch => [] } });
    append('s1/subagents/agent-1.jsonl',
        { timestamp => at(4), isSidechain => JSON::PP::true, toolUseResult => { filePath => "$repo/lib/a.pl", structuredPatch => [ {} ] } });
    is_deeply edited(), { $repo => {
        'done.pl' => undef, 'new.md' => 'created', 'lib/a.pl' => 'edited', 'removed.pl' => 'deleted',
    } }, 'also by a subagent, with what is not committed';
    is_deeply [ map { $_->{at} } @{ collect('files', 't1')->{groups}[0]{files} } ], [ at(4), at(3), at(1), at(1) ], 'the last one first';

    git('add', '-A');
    git('commit', '-q', '-m', 't');
    is_deeply edited(), { $repo => { 'done.pl' => undef, 'new.md' => undef, 'lib/a.pl' => undef } },
        'after a commit, and without what is gone';
};

subtest 'files Git ignores' => sub {
    spew("$repo/.git/info/exclude", "/out/\n*.log\n");
    spew("$repo/$_", 'x', 0) for 'out/a', 'out/tracked', 'lib/日 本.log';
    git('add', '-f', 'out/tracked');
    git('commit', '-q', '-m', 't');
    append('s1.jsonl', map { { timestamp => at(5), toolUseResult => { filePath => "$repo/$_", structuredPatch => [] } } }
        'out/a', 'out/tracked', 'lib/日 本.log');
    my $edited = edited()->{$repo};
    is $edited->{'out/a'},         'ignored', 'in an ignored folder';
    is $edited->{'lib/日 本.log'}, 'ignored', 'by its name';
    is $edited->{'out/tracked'},   undef,     'not what is committed anyway';
};

subtest 'files changed by a shell command' => sub {
    spew("$repo/noted.pl", 'x', 0);
    append('s1.jsonl', bash('b1', 10, 12, 'make', bashEditDiff => { createdFiles => ["$repo/noted.pl"], files => [] }));
    ok exists edited()->{$repo}{'noted.pl'}, 'noted by Claude Code';

    spew("$repo/lib/sed.pl",      'x', 21);
    spew("$repo/lib/read.pl",     'x', 5);
    spew("$repo/lib/unnamed.pl",  'x', 21);
    spew("$home/plans/plan.md",   'x', 22);
    append('s1.jsonl', bash('b2', 20, 23,
        "D=~/plans; cd lib && sed -i '' s/a/b/ sed.pl; cat read.pl > \$D/plan.md"));
    my $edited = edited();
    ok exists $edited->{$repo}{'lib/sed.pl'}, 'named, and modified while it ran';
    ok !exists $edited->{$repo}{'lib/read.pl'},    'only named';
    ok !exists $edited->{$repo}{'lib/unnamed.pl'}, 'only modified';
    is_deeply $edited->{$home}, { 'plans/plan.md' => undef }, 'outside of a repository, through a variable';
};

subtest 'pull requests' => sub {
    my $url = 'https://github.com/o/r/pull/';
    append('s1.jsonl', map { { type => 'pr-link', prNumber => $_->[0], prUrl => "$url$_->[0]", prRepository => 'o/r', timestamp => at($_->[1]) } }
        [ 1, 1 ], [ 2, 2 ], [ 1, 3 ]);
    is_deeply collect('pulls', 't1')->{pulls},
        [ map { { url => "$url$_", repo => 'o/r', number => $_, at => at($_) } } 2, 1 ], 'each once, the newest first';
    is_deeply collect('pulls', 't1')->{checkouts}, [$repo];
};

subtest 'the scratchpad' => sub {
    append('s1.jsonl', { type => 'attachment', attachment => { type => 'environment', snapshot => { scratchpadDirectory => $scratch } } });
    spew("$scratch/plan.md",        'x', 30);
    spew("$scratch/notes/a.md",     'x', 31);
    spew("$scratch/clone/.git/HEAD", 'x', 31);
    spew("$scratch/clone/b.md",     'x', 31);
    my $all = collect('files', 't1');
    is_deeply edited()->{$scratch}, { 'plan.md' => undef, 'notes/a.md' => undef }, 'without checkouts';
    ok +(grep { $_ eq $scratch } @{ $all->{watch} }), 'it is watched';
    is_deeply [ map { $_->{kind} } @{ $all->{groups} } ], [qw(repo scratch other)];
};

done_testing;
