#!/usr/bin/env perl
# Print what each running Claude Code thread is up to, as JSON:
#
#   live:  terminal => { id, title, goal, recap, recap_at, prompt, reply, reply_at }
#   watch: the folders to watch for a change of it
#   files: the names of the transcripts in those folders which matter
#
# Nothing is summarized here, which would cost tokens: Claude Code writes a recap
# ("away_summary") into the transcript by itself. The instruction and the reply
# are listed only if they are newer than the recap.
#
# Only the transcripts of the running threads are read, and only what was added
# since the last time: the state file keeps how far each one was read.
use strict;
use warnings;
use utf8;

use File::Basename qw(basename dirname);
use File::Path qw(make_path);
use FindBin;
# The mod folder is a symlink into the repository, where lib/ is.
use lib "$FindBin::RealBin/../../lib";
use ClaudeSessions qw($json sessions_dir live_sessions);

my $PROJECTS = $ENV{HERDR_ARTIFACTS_PROJECTS} // "$ENV{HOME}/.claude/projects";
my $STATE    = $ENV{HERDR_THREADS_STATE} // "$ENV{HOME}/.local/state/herdr-threads/state.json";
# Raise this to read the transcripts again after what is read from them changed.
my $VERSION  = 1;

# Transcripts are large. Only a line holding one of these is decoded.
my @MARKS = (
    '"subtype":"away_summary"', '"type":"last-prompt"', '"type":"goal_status"',
    'Goal paused', '"type":"ai-title"', '"type":"custom-title"',
);

sub load_state {
    my $fresh = { version => $VERSION, threads => {} };
    open my $fh, '<:raw', $STATE or return $fresh;
    local $/;
    my $state = eval { $json->decode(<$fh>) } // return $fresh;
    return ($state->{version} // 0) == $VERSION ? $state : $fresh;
}

# How far a transcript was read and what was found are replaced together, so a
# second copy of the panel can do no harm.
sub save_state {
    my ($state) = @_;
    make_path(dirname($STATE));
    my $tmp = "$STATE.$$";
    open my $fh, '>:raw', $tmp or die "$tmp: $!\n";
    print {$fh} $json->encode($state);
    close $fh or die "$tmp: $!\n";
    rename $tmp, $STATE or die "$STATE: $!\n";
}

# The start of a message as plain text, without what it quotes.
sub excerpt {
    my ($text) = @_;
    my $own = join "\n", grep { !/\A\s*>/ } split /\n/, $text;
    $text = $own if $own =~ /\S/;
    $text =~ s/^\s*#+\s+//mg;
    $text =~ s/\*\*|`//g;
    $text =~ s/\s+/ /g;
    $text =~ s/\A | \z//g;
    return length $text > 200 ? substr($text, 0, 200) . '…' : $text;
}

# The state of a /goal. Claude Code notes the goal when it is set (a "sentinel",
# repeated now and then), every time it is judged, and when it is cleared (met
# and sentinel at once).
sub read_goal {
    my ($thread, $status, $at) = @_;
    my $condition = excerpt($status->{condition} // return);
    if ($status->{met} && $status->{sentinel}) {
        delete $thread->{goal};
        return;
    }
    my $old  = $thread->{goal};
    my $same = $old && $old->{state} ne 'met' && $old->{condition} eq $condition;
    my $goal = $same ? $old : { condition => $condition };
    $goal->{state}  = $status->{met} ? 'met' : 'active';
    $goal->{at}     = $at;
    $goal->{reason} = excerpt($status->{reason}) if defined $status->{reason};
    $thread->{goal} = $goal;
}

sub read_line {
    my ($thread, $line) = @_;
    my $entry = eval { $json->decode($line) } // return;
    return if $entry->{isSidechain};
    my $type    = $entry->{type}    // '';
    my $subtype = $entry->{subtype} // '';
    my $goal    = $thread->{goal};

    if ($subtype eq 'away_summary') {
        (my $text = $entry->{content} // '') =~ s/\s*\(turn off recaps in \/config\)\s*\z//;
        $thread->{recap}    = $text;
        $thread->{recap_at} = $entry->{timestamp};
        delete $thread->{prompted};
    }
    elsif ($type eq 'last-prompt') {
        my $prompt = excerpt($entry->{lastPrompt} // return);
        # The same prompt is written again and again.
        return if $prompt eq ($thread->{prompt} // '');
        $thread->{prompt}   = $prompt;
        $thread->{prompted} = 1;
        # A message makes a paused goal go on.
        $goal->{state} = 'active' if $goal && $goal->{state} eq 'paused';
    }
    elsif ($type eq 'attachment' && ($entry->{attachment}{type} // '') eq 'goal_status') {
        read_goal($thread, $entry->{attachment}, $entry->{timestamp});
    }
    elsif ($subtype eq 'informational' && ($entry->{content} // '') =~ /\AGoal paused/) {
        $goal->{state} = 'paused' if $goal;
    }
    elsif ($type eq 'custom-title') { $thread->{custom} = $entry->{customTitle} }
    elsif ($type eq 'ai-title')     { $thread->{ai}     = $entry->{aiTitle} }
}

# The last thing said to the person. Returns false if the line says nothing.
sub read_reply {
    my ($thread, $line) = @_;
    my $entry = eval { $json->decode($line) } // return;
    return if ($entry->{type} // '') ne 'assistant' || $entry->{isSidechain};
    my $content = $entry->{message}{content};
    return unless ref $content eq 'ARRAY';
    my ($text) = map { $_->{text} } grep { ref $_ eq 'HASH' && ($_->{type} // '') eq 'text' } @$content;
    return unless defined $text && $text =~ /\S/;
    $thread->{reply}    = excerpt($text);
    $thread->{reply_at} = $entry->{timestamp};
    return 1;
}

# Reads what was added to a transcript. Returns whether there was anything.
sub read_transcript {
    my ($thread, $path) = @_;
    my $size = -s $path // return;
    %$thread = () if $size < ($thread->{offset} // 0);    # written anew
    my $offset = $thread->{offset} //= 0;
    return if $size == $offset;

    open my $fh, '<:raw', $path or return;
    seek $fh, $offset, 0;
    my @replies;
    while (my $line = <$fh>) {
        # A line still being written is read again next time.
        last unless $line =~ /\n\z/;
        $offset += length $line;
        for my $mark (@MARKS) {
            next if index($line, $mark) < 0;
            read_line($thread, $line);
            last;
        }
        if (index($line, '"type":"assistant"') >= 0 && index($line, '"type":"text"') >= 0) {
            push @replies, $line;
            shift @replies if @replies > 5;
        }
    }
    for my $line (reverse @replies) { last if read_reply($thread, $line) }
    return if $offset == $thread->{offset};
    $thread->{offset} = $offset;
    return 1;
}

sub main {
    my $state   = load_state();
    my $live    = live_sessions();
    my %watch   = (sessions_dir() => 1);
    my $changed = 0;
    my @files;
    for my $session (values %$live) {
        my $id = $session->{id} // next;
        next unless $id =~ /\A[\w-]+\z/;
        my ($path) = glob "$PROJECTS/*/$id.jsonl" or next;
        $watch{ dirname($path) } = 1;
        push @files, basename($path);

        my $thread = $state->{threads}{$id} //= {};
        $changed = 1 if read_transcript($thread, $path);
        $session->{title} //= $thread->{custom} // $thread->{ai};
        $session->{$_} = $thread->{$_} for qw(goal recap recap_at);
        $session->{prompt} = $thread->{prompt} if $thread->{prompted};
        if (($thread->{reply_at} // '') gt ($thread->{recap_at} // '')) {
            $session->{$_} = $thread->{$_} for qw(reply reply_at);
        }
    }
    save_state($state) if $changed;
    print $json->encode({ live => $live, watch => [ sort keys %watch ], files => \@files }), "\n";
}

main();
