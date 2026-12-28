package ClaudeSessions;
# The Claude Code sessions which run in a Herdr terminal, and reading their
# transcripts. Shared by the collectors of the mods. Core modules only: they run
# with /usr/bin/perl.
use strict;
use warnings;
use utf8;

use Exporter qw(import);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use JSON::PP ();

our @EXPORT_OK = qw($json sessions_dir live_sessions transcript_of read_added load_state save_state);

# JSON::XS is much faster on large transcripts, but is not a core module.
our $json = (eval { require JSON::XS; 'JSON::XS' } // 'JSON::PP')->new->utf8;

sub projects_dir { $ENV{HERDR_ARTIFACTS_PROJECTS} // "$ENV{HOME}/.claude/projects" }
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

# The transcript of a session, or undef if nothing was said yet.
sub transcript_of {
    my ($id) = @_;
    return unless ($id // '') =~ /\A[\w-]+\z/;
    my ($path) = glob projects_dir() . "/*/$id.jsonl";
    return $path;
}

# Calls $each with every line added to a file after $offset, and returns how far
# it was read. A line still being written is left for the next time.
sub read_added {
    my ($path, $offset, $each) = @_;
    return $offset if (-s $path // 0) <= $offset;
    open my $fh, '<:raw', $path or return $offset;
    seek $fh, $offset, 0;
    while (my $line = <$fh>) {
        last unless $line =~ /\n\z/;
        $offset += length $line;
        $each->($line);
    }
    return $offset;
}

# What a collector remembers. One of another version is dropped, so that
# everything is read again.
sub load_state {
    my ($path, $version) = @_;
    my $fresh = { version => $version };
    open my $fh, '<:raw', $path or return $fresh;
    local $/;
    my $state = eval { $json->decode(<$fh>) } // return $fresh;
    return ($state->{version} // 0) == $version ? $state : $fresh;
}

# How far a transcript was read and what was found are replaced together, so a
# second copy of a panel can do no harm.
sub save_state {
    my ($path, $state) = @_;
    make_path(dirname($path));
    my $tmp = "$path.$$";
    open my $fh, '>:raw', $tmp or die "$tmp: $!\n";
    print {$fh} $json->encode($state);
    close $fh or die "$tmp: $!\n";
    rename $tmp, $path or die "$path: $!\n";
}

1;
