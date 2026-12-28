#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use IO::Socket::INET ();
use JSON::PP ();
use Test::More;

binmode $_, ':encoding(UTF-8)' for map { Test::More->builder->$_ } qw(output failure_output todo_output);

my $script = dirname(__FILE__) . '/../mods/threads/collect.pl';
my $dir    = tempdir(CLEANUP => 1);
mkdir "$dir/$_" or die $! for qw(projects projects/repo sessions);
local $ENV{HERDR_ARTIFACTS_PROJECTS} = "$dir/projects";
local $ENV{HERDR_ARTIFACTS_SESSIONS} = "$dir/sessions";
local $ENV{HERDR_THREADS_STATE}      = "$dir/state.json";

my $json       = JSON::PP->new->utf8;
my $transcript = "$dir/projects/repo/s1.jsonl";

sub spew {
    my ($mode, $path, $text) = @_;
    open my $fh, "$mode:raw", $path or die "$path: $!";
    print {$fh} $text;
    close $fh;
}

sub append { spew('>>', $transcript, join '', map { $json->encode({ sessionId => 's1', %$_ }) . "\n" } @_) }

sub collect {
    open my $fh, '-|', $^X, $script or die $!;
    local $/;
    my $out = <$fh>;
    close $fh or die "collect.pl failed\n";
    return $json->decode($out);
}

# A process which looks like Claude Code in the Herdr terminal t1.
my $pid = fork // die $!;
if (!$pid) {
    $ENV{HC_TERMINAL_ID} = 't1';
    exec $^X, '-e', 'sleep 60' or die $!;
}
END { local $?; kill TERM => $pid if $pid }
spew('>', "$dir/sessions/$pid.json", $json->encode({ pid => $pid, sessionId => 's1' }));
for (1 .. 50) { last if `ps eww -o command= -p $pid` =~ /HC_TERMINAL_ID=t1/; select undef, undef, undef, 0.1 }
plan skip_all => 'ps does not show the environment here' unless `ps eww -o command= -p $pid` =~ /HC_TERMINAL_ID=t1/;

sub thread { collect()->{live}{t1} }

sub reply {
    my ($at, $text, @more) = @_;
    return { type => 'assistant', timestamp => $at, message => { content => [ { type => 'text', text => $text } ] }, @more };
}

subtest 'a thread without a transcript' => sub {
    my $all = collect();
    is $all->{live}{t1}{id}, 's1';
    is_deeply $all->{watch}, ["$dir/sessions"], 'only the sessions are watched';
};

subtest 'before the first recap' => sub {
    append({ type => 'ai-title', aiTitle => '色決め' }, { type => 'last-prompt', lastPrompt => "> 引用\n色を **決めて**" },
        reply('2026-01-01T00:00:00Z', '青です'));
    my $all    = collect();
    my $thread = $all->{live}{t1};
    is $thread->{title},  '色決め';
    is $thread->{prompt}, '色を 決めて', 'plain text, without the quote';
    is $thread->{reply},  '青です';
    ok !exists $thread->{goal} || !defined $thread->{goal}, 'a message does not make a goal';
    is_deeply $all->{files}, ['s1.jsonl'];
    is_deeply $all->{watch}, [ "$dir/projects/repo", "$dir/sessions" ];
};

subtest 'a recap covers what was said before it' => sub {
    append({ type => 'system', subtype => 'away_summary', timestamp => '2026-01-02T00:00:00Z',
        content => '目的は色決めです。 (turn off recaps in /config)' });
    my $thread = thread();
    is $thread->{recap}, '目的は色決めです。', 'without the hint';
    is $thread->{prompt}, undef;
    is $thread->{reply},  undef;

    append({ type => 'last-prompt', lastPrompt => '次は形を' }, reply('2026-01-03T00:00:00Z', '丸です'),
        reply('2026-01-03T00:00:01Z', '下請けの返事', isSidechain => JSON::PP::true));
    $thread = thread();
    is $thread->{prompt}, '次は形を', 'what came after it is listed';
    is $thread->{reply}, '丸です', 'but not what a subagent said';
};

subtest 'a goal' => sub {
    my $status = sub {
        append({ type => 'attachment', timestamp => '2026-01-05T00:00:00Z',
            attachment => { type => 'goal_status', condition => 'CI を通す', @_ } });
        return thread()->{goal};
    };
    my ($yes, $no) = (JSON::PP::true, JSON::PP::false);
    is $status->(met => $no, sentinel => $yes)->{state}, 'active', 'set';
    is $status->(met => $no, reason => 'テストが落ちている')->{reason}, 'テストが落ちている', 'judged';
    append({ type => 'system', subtype => 'informational', content => 'Goal paused · send a message' });
    is thread()->{goal}{state}, 'paused';
    append({ type => 'last-prompt', lastPrompt => '続けて' });
    is thread()->{goal}{state}, 'active', 'a message makes it go on';
    is $status->(met => $yes, reason => '通った')->{state}, 'met';
    is $status->(met => $no, sentinel => $yes)->{reason}, undef, 'set again, it starts anew';
    is $status->(met => $yes, sentinel => $yes), undef, 'cleared';
};

subtest 'a line still being written is read when it is complete' => sub {
    my $line = $json->encode({ type => 'last-prompt', lastPrompt => '最後の指示' });
    spew('>>', $transcript, substr $line, 0, 30);
    is thread()->{prompt}, '続けて';
    spew('>>', $transcript, substr($line, 30) . "\n");
    is thread()->{prompt}, '最後の指示';
};

subtest 'pages on servers of this machine' => sub {
    my $server = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1') or die $@;
    my $base   = 'http://localhost:' . $server->sockport;
    # A port nobody listens on.
    my $closed = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1') or die $@;
    my $gone   = 'http://localhost:' . $closed->sockport;
    close $closed;
    my $say = sub {
        my ($at, $text, $reason) = @_;
        my $reply = reply($at, $text);
        $reply->{message}{stop_reason} = $reason // 'end_turn';
        append($reply);
        return [ map { [ @$_{qw(url text at)} ] } @{ thread()->{pages} } ];
    };
    my ($one, $two) = ('2026-01-06T00:00:00Z', '2026-01-07T00:00:00Z');
    is_deeply $say->($one, "- 一覧: $base/\n- 設定: $base/settings\n- 停止中: $gone/"),
        [ [ "$base/", '一覧', $one ], [ "$base/settings", '設定', $one ] ], 'as long as the server runs';
    is_deeply $say->($one, "起動を待つ: $base/wait", 'tool_use')->[0][0], "$base/", 'only what a report says';
    is_deeply $say->($two, "$base/settings"),
        [ [ "$base/settings", '設定', $two ], [ "$base/", '一覧', $one ] ], 'the last one first, each once';
};

subtest 'nothing is written when nothing changed' => sub {
    utime 1, 1, "$dir/state.json";
    thread();
    is +(stat "$dir/state.json")[9], 1;
};

done_testing;
