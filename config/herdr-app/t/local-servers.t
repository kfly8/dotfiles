#!/usr/bin/env perl
# Run with: prove config/herdr-app/t
use strict;
use warnings;
use utf8;

use File::Basename qw(dirname);
use IO::Socket::INET ();
use Test::More;

use lib dirname(__FILE__) . '/../lib';
use LocalServers qw(local_pages port_of servers);

binmode $_, ':encoding(UTF-8)' for map { Test::More->builder->$_ } qw(output failure_output todo_output);

sub pages { [ map { [ $_->{url}, $_->{text} ] } local_pages(join "\n", @_) ] }

my $url = 'http://localhost:3000';

subtest 'what is said about a page' => sub {
    is_deeply pages("- 設定: $url/settings"), [ [ "$url/settings", '設定' ] ], 'a list';
    is_deeply pages("- **確認の場所**: `$url`（pid 1）で動いています。ほかの話。"),
        [ [ $url, '確認の場所:（pid 1）で動いています。' ] ], 'only its sentence';
    is_deeply pages("開発サーバー（$url）は動かしたままです。"), [ [ $url, '開発サーバーは動かしたままです。' ] ], 'in brackets';
    is_deeply pages('| 画面 | PR | URL |', '| --- | --- | --- |', "| 一覧 | #1 | $url/ |"), [ [ "$url/", '一覧 #1' ] ], 'a table';
    is_deeply pages("[一覧]($url/)を見てください"), [ [ "$url/", '一覧を見てください' ] ], 'a link';
    is_deeply pages('直しました。ここで試せます。', '', "**$url/a.**"), [ [ "$url/a", '直しました。ここで試せます。' ] ], 'the line before';
    is_deeply pages('とても長い説明を書いた文です。確認用のサーバーでは、新しい画面を試せます。', $url),
        [ [ $url, '確認用のサーバーでは、新しい画面を試せます。' ] ], 'and only the end of it';
    is_deeply pages($url), [ [ $url, '' ] ], 'nothing';
    is_deeply pages("$url/a と $url/b を比べます"), [ [ "$url/a", '/a と /b を比べます' ], [ "$url/b", '/a と /b を比べます' ] ], 'two in a line';
    is_deeply pages("$url/loginのボタンを押します"), [ [ "$url/login", 'のボタンを押します' ] ], 'without a space';
};

subtest 'which pages' => sub {
    is_deeply [ map { $_->[0] } @{ pages("x $_") } ], [$_], $_
        for 'https://localhost:8443/a?b=c#d', 'http://127.0.0.1:80/', 'http://[::1]:5173', 'http://app.localhost:1355', 'http://192.168.1.5:3000/x', 'http://mac.local:3000';
    is_deeply pages("x $_"), [], $_
        for 'https://example.com/', 'https://127.0.0.1.nip.io/', 'http://localhost.example.com/', 'http://localhost:$PORT/', 'http://169.254.169.254/';
    is_deeply pages('```sh', "curl $url/api", '```'), [], 'not of a command';
    is_deeply pages('一覧の画面です', '```', "$url/", '```'), [ [ "$url/", '一覧の画面です' ] ], 'but alone in a block';
};

is port_of($_->[0]), $_->[1], $_->[0]
    for [ "$url/a:1", 3000 ], [ 'http://[::1]:5173/', 5173 ], [ 'http://localhost/', 80 ], [ 'https://localhost', 443 ];

subtest 'who runs a server' => sub {
    my $server = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1') or die $@;
    my $port   = $server->sockport;
    # The one which listens is a child of the one with the name of the session.
    $^F = 100;    # keep the socket open over exec
    my $pid = fork // die $!;
    if (!$pid) {
        $ENV{CLAUDE_CODE_SESSION_ID} = 'session-1';
        fcntl $server, 2, 0;
        exec $^X, '-e', 'sleep 30' or die $!;
    }
    close $server;
    my $found;
    for (1 .. 50) {
        $found = servers($port, 1)->{$port};
        last if $found && $found eq 'session-1';
        select undef, undef, undef, 0.1;
    }
    is $found, 'session-1';
    is_deeply [ keys %{ servers($port, 1) } ], [$port], 'only the ports in use';
    kill TERM => $pid;
    waitpid $pid, 0;
    is_deeply servers($port), {}, 'stopped';
    is_deeply servers(), {};
};

done_testing;
