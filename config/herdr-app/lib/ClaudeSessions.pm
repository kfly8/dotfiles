package ClaudeSessions;
# The Claude Code sessions which run in a Herdr terminal. Shared by the
# collectors of the mods. Core modules only: they run with /usr/bin/perl.
use strict;
use warnings;
use utf8;

use Exporter qw(import);
use JSON::PP ();

our @EXPORT_OK = qw($json sessions_dir live_sessions);

# JSON::XS is much faster on large transcripts, but is not a core module.
our $json = (eval { require JSON::XS; 'JSON::XS' } // 'JSON::PP')->new->utf8;

sub sessions_dir { $ENV{HERDR_ARTIFACTS_SESSIONS} // "$ENV{HOME}/.claude/sessions" }

# Returns { terminal => { id => session id, title => name } }
sub live_sessions {
    my %session_of;
    for my $file (glob sessions_dir() . '/*.json') {
        open my $fh, '<:raw', $file or next;
        local $/;
        my $session = eval { $json->decode(<$fh>) } // next;
        $session_of{ $session->{pid} } = $session if ($session->{pid} // '') =~ /\A[0-9]+\z/;
    }
    return {} unless %session_of;

    # "eww" adds the environment, where herdr-core puts the terminal of a process.
    open my $ps, '-|', 'ps', 'eww', '-o', 'pid=,command=', '-p', join(',', keys %session_of)
        or return {};
    my %live;
    while (my $line = <$ps>) {
        my ($pid) = $line =~ /\A\s*([0-9]+)\s/ or next;
        my ($terminal) = $line =~ /\sHC_TERMINAL_ID=(\S+)/ or next;
        my $session = $session_of{$pid} // next;
        $live{$terminal} = {
            id    => $session->{sessionId},
            title => $session->{name},
        };
    }
    close $ps;
    return \%live;
}

1;
