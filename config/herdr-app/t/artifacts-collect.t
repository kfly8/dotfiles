#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;

my $script = dirname(__FILE__) . '/../mods/artifacts/collect.pl';
my $dir    = tempdir(CLEANUP => 1);
mkdir "$dir/projects" or die $!;
local $ENV{HERDR_ARTIFACTS_PROJECTS} = "$dir/projects";
local $ENV{HERDR_ARTIFACTS_STATE}    = "$dir/state.json";
local $ENV{HERDR_ARTIFACTS_SESSIONS} = "$dir/sessions";

my $json = JSON::PP->new->utf8;

sub append {
    my (@entries) = @_;
    open my $fh, '>>:raw', "$dir/projects/session.jsonl" or die $!;
    # Claude Code writes compact JSON with "name" before "input".
    print {$fh} $json->canonical(0)->encode($_), "\n" for @entries;
    close $fh;
}

sub call {
    my ($id, $tool, $input) = @_;
    return { message => { content => [ {
        type => 'tool_use', id => $id,
        name => "mcp__claude-artifacts__$tool", input => $input,
    } ] } };
}

sub answer {
    my ($id, $at, %answer) = @_;
    return {
        timestamp => $at,
        cwd       => '/src/example',
        message   => { content => [ {
            type => 'tool_result', tool_use_id => $id,
            content => [ { type => 'text', text => JSON::PP->new->encode(\%answer) } ],
        } ] },
    };
}

sub publish {
    my ($id, $at, $slug, $title, $html) = @_;
    append(
        call($id, 'publish_version', { content => $html }),
        answer($id, $at, slug => $slug, title => $title, url => "https://claude.ai/artifact/$slug"),
    );
}

sub items {
    open my $fh, '-|', $^X, $script or die $!;
    local $/;
    my $out = <$fh>;
    close $fh or die "collect.pl failed\n";
    return { map { $_->{title} => $_ } @{ $json->decode($out)->{items} } };
}

sub listing {
    my $items = items();
    return { map { $_ => $items->{$_}{confirm} } keys %$items };
}

publish('t1', '2026-01-01T00:00:00Z', 'a', '画面のラフ',
    '<h1>ラフ</h1><h2>決めていただきたいこと</h2><h3>1. この形でよいですか</h3><h2>そのほか</h2>');
publish('t2', '2026-01-01T00:00:00Z', 'b', '相談: 名前', '<h1>名前は、これに決まりました</h1>');
publish('t3', '2026-01-01T00:00:00Z', 'c', '相談: 色',
    '<meta name="confirm" content=""><h2>決めていただきたいこと</h2>');
publish('t4', '2026-01-01T00:00:00Z', 'd', '手順', '<meta name="confirm" content="公開してよいか">');
publish('t5', '2026-01-01T00:00:00Z', 'e', '先読みの判断', '<h1>先読み</h1>');

is_deeply listing(), {
    '画面のラフ'   => ['1. この形でよいですか'],
    '相談: 名前'   => [],
    '相談: 色'     => [],
    '手順'         => ['公開してよいか'],
    '先読みの判断' => ['先読みの判断'],
}, 'questions of headings, meta and titles';

publish('t6', '2026-01-02T00:00:00Z', 'a', '画面のラフ', '<h1>この形で、決まりました</h1>');
is_deeply listing()->{'画面のラフ'}, [], 'a later publish appended to a transcript is read';

append({ type => 'ai-title', sessionId => 's1', aiTitle => '色を決める' });
append({
    %{ call('t7', 'publish_version', { content => '<meta name="confirmed" content="色 → 青">' }) },
    sessionId => 's1',
});
append({ %{ answer('t7', '2026-01-03T00:00:00Z', slug => 'f', title => '相談: 色の続き',
    url => 'https://claude.ai/artifact/f') }, sessionId => 's1' });
my $item = items()->{'相談: 色の続き'};
is_deeply $item->{confirm},   [],           'confirmed replaces the question';
is_deeply $item->{confirmed}, ['色 → 青'], 'what was decided is listed';
is_deeply $item->{threads}, [ { id => 's1', title => '色を決める' } ], 'the publishing thread';
ok -f $item->{page}, 'the page is kept for the preview';

my @lines = (
    { type => 'system', subtype => 'away_summary', sessionId => 's1', timestamp => '2026-01-04T00:00:00Z',
      content => '目的は色決めです。 (turn off recaps in /config)' },
    { type => 'last-prompt', sessionId => 's1', lastPrompt => "> 色は青\n次は **形** を" },
);
append(@lines);
items();
my $thread = do {
    open my $fh, '<:raw', "$dir/state.json" or die $!;
    local $/;
    $json->decode(<$fh>)->{threads}{s1};
};
is $thread->{recap}, '目的は色決めです。', 'the recap, without the hint';
is $thread->{prompt}, '次は 形 を', 'the instruction after the recap, without the quote';
ok $thread->{prompted}, 'which the recap does not know yet';
ok !exists $thread->{goal}, 'a message does not make a goal';

sub goal_status {
    return {
        type => 'attachment', sessionId => 's2', timestamp => '2026-01-05T00:00:00Z',
        attachment => { type => 'goal_status', condition => 'CI を通す', @_ },
    };
}

sub goal {
    items();
    open my $fh, '<:raw', "$dir/state.json" or die $!;
    local $/;
    return $json->decode(<$fh>)->{threads}{s2}{goal};
}

append(goal_status(met => \0, sentinel => \1));
is goal()->{state}, 'active', 'a goal which is set';
append(goal_status(met => \0, reason => 'テストが落ちている'));
is goal()->{reason}, 'テストが落ちている', 'why it is not met yet';
append({ type => 'system', subtype => 'informational', sessionId => 's2', content => 'Goal paused · send a message' });
is goal()->{state}, 'paused', 'a paused goal';
append(goal_status(met => \1, reason => '通った'));
is goal()->{state}, 'met', 'a met goal';
append(goal_status(met => \1, sentinel => \1));
is goal(), undef, 'a cleared goal is gone';

done_testing;
