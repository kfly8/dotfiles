package LocalServers;
# The pages of servers on this machine a text names, and who runs these servers. Core
# modules only: the mods run it with /usr/bin/perl.
use strict;
use warnings;
use utf8;

use Exporter qw(import);

our @EXPORT_OK = qw(local_pages port_of servers);

my $LSOF = '/usr/sbin/lsof';
my $MAX_PARENTS = 6;

# In ASCII only, as Japanese text can follow without a space.
my $HOST = qr/(?:(?:[a-z0-9-]+\.)*localhost|[a-z0-9-]+\.local|127\.0\.0\.1|0\.0\.0\.0|\[::1?\]|10(?:\.\d{1,3}){3}|192\.168(?:\.\d{1,3}){2})/;
my $PAGE = qr%https?://$HOST(?::\d+)?(?![:.-]*[A-Za-z0-9\$<{])(?:[/?#](?:(?!["'<>`|()\[\]{}])[!-~])*)?%;

# What a line says without its marks.
sub plain {
    my ($line) = @_;
    $line =~ s/\A\s*(?:[-*+>]\s+|\d+[.)]\s+|#+\s+)+//;
    $line =~ s/\*\*|`//g;
    $line =~ s/\s*\|\s*/ /g;
    $line =~ s/\s+/ /g;
    $line =~ s/\A[ :：]+|[ :：]+\z//g;
    return $line;
}

# The sentence of a text which matches, else its last one with what it needs to make
# sense: "Try it here." does not say much.
sub sentence {
    my ($text, $match) = @_;
    my @sentences = $text =~ /.+?(?:。|[.!?](?=\s)|\z)/gs;
    if ($match) {
        my ($found) = grep { /$match/ } @sentences;
        return $found if defined $found;
    }
    my $said = pop @sentences // '';
    $said = pop(@sentences) . $said while @sentences && length $said < 20;
    $said =~ s/\A\s+//;
    return $said;
}

# [{ url, text }] of the pages a Markdown text names, where text is what it says about
# them: in the same line or row of a table, else in the line before.
sub local_pages {
    my ($markdown) = @_;
    my (@pages, $before, $code);
    for my $line (split /\n/, $markdown) {
        if ($line =~ /\A\s*(?:```|~~~)/) { $code = !$code; next }
        my @urls = $line =~ /($PAGE)/g;
        # Commands in a block of code name what they ask, not what to look at.
        next if $code && !(@urls && $line =~ /\A\s*$PAGE\s*\z/);
        for my $url (@urls) {
            my $row  = $line =~ /\A\s*\|/;
            my $text = $line;
            # A sentence about several pages names them in short.
            $text =~ s{($PAGE)}{$1 eq $url ? "\0" . path($1) : path($1)}ge if @urls > 1 && !$row;
            $text =~ s/\[([^\]]*)\]\(\Q$url\E\)/$1\0/;
            $text =~ s/\s*[(（]?\s*[`*<]*\Q$url\E[`*>]*\s*[)）]?/\0/;
            $text =~ s/$PAGE//g;
            $text = sentence($text, qr/\0/) unless $row;
            $text =~ tr/\0//d;
            $text = plain($text);
            $text = $before // '' if $text !~ /\w\w/;
            (my $address = $url) =~ s/[*.,:;!?]+\z//;
            push @pages, { url => $address, text => $text };
        }
        my $said = @urls ? '' : plain($line);
        $before = sentence($said) if $said =~ /\w\w/;
    }
    return @pages;
}

sub path {
    my ($url) = @_;
    return $url =~ m{\Ahttps?://([^/]+)(/.+)?} ? $2 // $1 : $url;
}

sub port_of {
    my ($url) = @_;
    return $1 if $url =~ m{\Ahttps?://(?:\[[^\]]*\]|[^/:?#]+):(\d+)};
    return $url =~ /\Ahttps/ ? 443 : 80;
}

# { port => the session of Claude Code which started the server, or '' } of those of
# the ports somebody listens on.
sub servers {
    my (@ports) = @_;
    return {} unless @ports;
    my (%pid_of, $pid);
    open my $lsof, '-|', $LSOF, '-nP', '-iTCP:' . join(',', @ports), '-sTCP:LISTEN', '-Fpn' or return {};
    while (<$lsof>) {
        if    (/\Ap(\d+)/)    { $pid = $1 }
        elsif (/\An.*:(\d+)/) { $pid_of{$1} //= $pid }
    }
    close $lsof;
    return {} unless %pid_of;

    # A server can hide its environment behind a title of its own, like Next.js does.
    # Then the process which started it tells.
    my %parent_of = map { /(\d+)\s+(\d+)/ ? ($1 => $2) : () } `ps -axo pid=,ppid=`;
    my (%line_of, %asked);
    for my $server (values %pid_of) {
        my @line = ($server);
        while (@line < $MAX_PARENTS && ($parent_of{ $line[-1] } // 0) > 1) { push @line, $parent_of{ $line[-1] } }
        $line_of{$server} = \@line;
        $asked{$_} = 1 for @line;
    }
    my %session_of;
    open my $ps, '-|', 'ps', 'eww', '-o', 'pid=,command=', '-p', join(',', sort keys %asked) or return {};
    while (<$ps>) {
        $session_of{$1} = $2 if /\A\s*(\d+)\s.*\sCLAUDE_CODE_SESSION_ID=([\w-]+)/;
    }
    close $ps;
    return {
        map {
            my ($session) = grep { defined } map { $session_of{$_} } @{ $line_of{ $pid_of{$_} } };
            $_ => $session // '';
        } keys %pid_of
    };
}

1;
