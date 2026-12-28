#!/usr/bin/env perl
# Usage: pulls.pl list <url>...
#        pulls.pl diff <url> [checkout]...
#
# "list" prints what GitHub says about pull requests, as JSON:
#
#   { <url>: { title, state: open | draft | merged | closed, branch, added, removed,
#              from, to, checked } }
#
# It is remembered: a merged one is not asked for again, the others after a while.
#
# "diff" prints one of them with its changes: { ..., root, files, more }, see
# parse_diff in lib/GitDiff.pm. If one of the checkouts has its commits, git tells
# them, and root is that checkout. Else GitHub does.
use strict;
use warnings;
use utf8;

use FindBin;
use JSON::PP ();
use lib "$FindBin::RealBin/../../lib";
use ClaudeSessions qw($json load_state save_state);
use GitDiff qw(git git_line parse_diff @DIFF);

my $FILE     = ($ENV{HERDR_EDITED_STATE} // "$ENV{HOME}/.local/state/herdr-edited") . '/pulls.json';
my $VERSION  = 1;
my $AT_ONCE  = 6;
my $MAX_ROWS = 8000;
my %FRESH    = (open => 120, draft => 120, closed => 3600, unknown => 600);    # seconds

sub api {
    my ($url, @args) = @_;
    my ($repo, $number) = $url =~ m{\Ahttps://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)\z} or return;
    my $pid = open(my $out, '-|') // die "fork: $!\n";
    return $out if $pid;
    open STDERR, '>', '/dev/null';
    exec 'gh', 'api', "repos/$repo/pulls/$number", @args or exit 127;
}

sub details {
    my (@urls) = @_;
    my $state = load_state($FILE, $VERSION);
    my $known = $state->{pulls} //= {};
    my @asked = grep {
        my $pull = $known->{$_};
        !$pull || $pull->{state} ne 'merged' && time - $pull->{checked} >= $FRESH{ $pull->{state} };
    } @urls;
    my @left = @asked;
    while (my @now = splice @left, 0, $AT_ONCE) {
        my %out = map { $_ => api($_) } @now;
        for my $url (@now) {
            my $out  = $out{$url};
            my $said = $out ? do { local $/; <$out> } : undef;
            my $pull = eval { $json->decode($said) };
            # Without an answer, what was known stays.
            if (ref $pull ne 'HASH' || !defined $pull->{title}) {
                $known->{$url} = { state => 'unknown', %{ $known->{$url} // {} }, checked => time };
                next;
            }
            $known->{$url} = {
                title   => $pull->{title},
                state   => $pull->{merged} ? 'merged' : $pull->{state} eq 'closed' ? 'closed' : $pull->{draft} ? 'draft' : 'open',
                branch  => $pull->{head}{ref},
                added   => $pull->{additions},
                removed => $pull->{deletions},
                from    => $pull->{base}{sha},
                to      => $pull->{head}{sha},
                checked => time,
            };
        }
    }
    save_state($FILE, $state) if @asked;
    return { map { $_ => $known->{$_} } @urls };
}

sub total { my ($diff, $what) = @_; my $n = 0; $n += $_->{$what} for @{ $diff->{files} }; return $n }

sub changes {
    my ($url, @checkouts) = @_;
    my $pull = details($url)->{$url};
    for my $root (defined $pull->{to} ? @checkouts : ()) {
        next unless -d $root;
        my $from = git_line($root, 'merge-base', $pull->{from}, $pull->{to}) // next;
        my (undef, $text) = git($root, @DIFF, '--find-renames', $from, $pull->{to});
        my $diff = parse_diff($text, $MAX_ROWS);
        # Else it is not what the pull request shows, as after another base was merged.
        next if total($diff, 'added') != $pull->{added} || total($diff, 'removed') != $pull->{removed};
        return { %$pull, %$diff, root => $root, from => $from };
    }
    my $out  = api($url, '-H', 'Accept: application/vnd.github.diff') // die "not a pull request: $url\n";
    my $text = do { local $/; <$out> };
    close $out or die "GitHub did not give the changes\n";
    return { %$pull, %{ parse_diff($text, $MAX_ROWS) } };
}

my ($what, @args) = @ARGV;
if    (($what // '') eq 'list')          { print $json->encode(details(@args)), "\n" }
elsif (($what // '') eq 'diff' && @args) { print $json->encode(changes(@args)), "\n" }
else                                     { die "usage: pulls.pl list <url>... | diff <url> [checkout]...\n" }
