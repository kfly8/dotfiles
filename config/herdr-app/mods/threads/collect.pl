#!/usr/bin/env perl
# Print what each running Claude Code thread is up to, as JSON:
#
#   live:  terminal => { id, title, goal, recap, recap_at, prompt, reply, reply_at,
#                        pages: [{ url, text, at }] }
#          or with the argument "said":
#          { id, title, said: [{ text, short, at }] }
#   watch: the folders to watch for a change of it
#   files, whole: what matters in those folders, see follow.js
#
# Nothing is summarized here, which would cost tokens: Claude Code writes a recap
# ("away_summary") into the transcript by itself. The instruction and the reply
# are listed only if they are newer than the recap.
#
# "pages" are those on servers of this machine which the replies of the thread name,
# the last ones first: what it wants to be looked at. They are listed as long as the
# server runs, and if it is not one of another running thread, on the same port.
#
# "said" is what the person has said, the last message first. What is pasted into a
# message is only hinted at.
#
# Only the transcripts of the running threads are read, and only what was added
# since the last time: the state file keeps how far each one was read.
use strict;
use warnings;
use utf8;

use File::Basename qw(basename dirname);
use FindBin;
# The mod folder is a symlink into the repository, where lib/ is.
use lib "$FindBin::RealBin/../../lib";
use ClaudeSessions qw($json sessions_dir live_sessions transcript_of read_added load_state save_state);
use LocalServers qw(local_pages port_of servers);

my $STATE   = $ENV{HERDR_THREADS_STATE} // "$ENV{HOME}/.local/state/herdr-threads/state.json";
# Raise this to read the transcripts again after what is read from them changed.
my $VERSION = 3;
# Remembered per thread.
my $MAX_PAGES = 30;
my $MAX_SAID  = 200;
my $MAX_TEXT  = 2000;    # characters of a message

# Transcripts are large. Only a line holding one of these is decoded.
my @MARKS = (
    '"subtype":"away_summary"', '"type":"last-prompt"', '"type":"goal_status"',
    'Goal paused', '"type":"ai-title"', '"type":"custom-title"',
);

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

# What the person said in this entry, or undef. A message can also be that of a program
# or of another agent. One sent while the agent works becomes an attachment.
sub said_in {
    my ($entry) = @_;
    return if $entry->{isSidechain} || $entry->{isMeta};
    my $type = $entry->{type} // '';
    my ($from, $content) =
          $type eq 'user' ? ($entry->{origin}, $entry->{message}{content})
        : $type eq 'attachment' && ($entry->{attachment}{type} // '') eq 'queued_command'
        ? ($entry->{attachment}{origin}, $entry->{attachment}{prompt})
        :   return;
    $content = join "\n", map { $_->{text} // '' } grep { ref $_ eq 'HASH' && ($_->{type} // '') eq 'text' } @$content
        if ref $content eq 'ARRAY';
    return unless defined $content && !ref $content;
    my $human = ref $from eq 'HASH' && ($from->{kind} // '') eq 'human';

    if ($content =~ /\A\s*<command-(?:name|message)>/) {
        my ($name) = $content =~ m{<command-name>\s*(.*?)\s*</command-name>}s or return;
        my ($args) = $content =~ m{<command-args>\s*(.*?)\s*</command-args>}s;
        # The commands of Claude Code itself are not marked as said by the person.
        # Most of them, like /model, only set something.
        return unless $human || $name eq '/goal' && length($args // '');
        return join ' ', $name, grep { length } $args // '';
    }
    return $human ? $content : undef;
}

sub read_said {
    my ($thread, $line) = @_;
    my $entry = eval { $json->decode($line) } // return;
    my $text  = said_in($entry) // return;
    $text =~ s{<pasted_content\b[^>]*>\s*(.*?)\s*</pasted_content\b[^>]*>}{
        my ($first, @more) = split /\n/, $1;
        '[貼り付け ' . (1 + @more) . ' 行: ' . substr($first // '', 0, 60) . ']';
    }gse;
    $text =~ s/\A\s+|\s+\z//g;
    return if $text eq '';
    $text = substr($text, 0, $MAX_TEXT) . '…' if length $text > $MAX_TEXT;
    push @{ $thread->{said} }, { text => $text, at => $entry->{timestamp} };
    shift @{ $thread->{said} } if @{ $thread->{said} } > $MAX_SAID;
}

# The pages the last message of a turn names. What is said in between is not a report.
sub read_pages {
    my ($thread, $line) = @_;
    my $entry = eval { $json->decode($line) } // return;
    return if ($entry->{type} // '') ne 'assistant' || $entry->{isSidechain};
    return if ($entry->{message}{stop_reason} // '') ne 'end_turn' || ref $entry->{message}{content} ne 'ARRAY';
    my %seen;
    my @new = grep { !$seen{ $_->{url} }++ }
        map { local_pages($_->{text} // '') } grep { ref $_ eq 'HASH' && ($_->{type} // '') eq 'text' } @{ $entry->{message}{content} };
    return unless @new;
    my %old = map { $_->{url} => $_ } @{ $thread->{pages} // [] };
    for my $page (@new) {
        $page->{at}   = $entry->{timestamp};
        $page->{text} = excerpt($page->{text});
        $page->{text} = $old{ $page->{url} }{text} if $page->{text} eq '' && $old{ $page->{url} };
    }
    my @pages = (@new, grep { !$seen{ $_->{url} } } @{ $thread->{pages} // [] });
    $#pages = $MAX_PAGES - 1 if @pages > $MAX_PAGES;
    $thread->{pages} = \@pages;
}

# Leaves the pages of each session which can be opened now.
sub keep_running {
    my (@sessions) = @_;
    my %port = map { port_of($_->{url}) => 1 } map { @{ $_->{pages} } } @sessions;
    my $servers = servers(sort { $a <=> $b } keys %port);
    my %live = map { $_->{id} => 1 } @sessions;
    for my $session (@sessions) {
        $session->{pages} = [ grep {
            my $owner = $servers->{ port_of($_->{url}) };
            defined $owner && ($owner eq $session->{id} || !$live{$owner});
        } @{ $session->{pages} } ];
    }
}

# Reads what was added to a transcript. Returns whether there was anything.
sub read_transcript {
    my ($thread, $path) = @_;
    my $size = -s $path // return;
    %$thread = () if $size < ($thread->{offset} // 0);    # written anew
    my $offset = $thread->{offset} //= 0;
    my @replies;
    $offset = read_added($path, $offset, sub {
        my ($line) = @_;
        for my $mark (@MARKS) {
            next if index($line, $mark) < 0;
            read_line($thread, $line);
            last;
        }
        read_said($thread, $line)
            if $line =~ /"type":"(?:user|queued_command)"/ && $line =~ /"kind":"human"|<command-name>/;
        if (index($line, '"type":"assistant"') >= 0 && index($line, '"type":"text"') >= 0) {
            push @replies, $line;
            shift @replies if @replies > 5;
            read_pages($thread, $line) if $line =~ m{https?://[^/"]*(?:local|127\.|0\.0\.|::1|10\.|192\.168)};
        }
    });
    for my $line (reverse @replies) { last if read_reply($thread, $line) }
    return if $offset == $thread->{offset};
    $thread->{offset} = $offset;
    return 1;
}

sub main {
    my ($part)  = @_;
    my $said    = ($part // '') eq 'said';
    my $state   = load_state($STATE, $VERSION);
    my $live    = live_sessions();
    my %watch   = (sessions_dir() => 1);
    my $changed = 0;
    my @files;
    for my $session (values %$live) {
        my $id = $session->{id} // next;
        my $path = transcript_of($id) // next;
        $watch{ dirname($path) } = 1;
        push @files, basename($path);

        my $thread = $state->{threads}{$id} //= {};
        $changed = 1 if read_transcript($thread, $path);
        $session->{title} //= $thread->{custom} // $thread->{ai};
        if ($said) {
            $session->{said} = [ map { { %$_, short => excerpt($_->{text}) } } reverse @{ $thread->{said} // [] } ];
            next;
        }
        $session->{$_} = $thread->{$_} for qw(goal recap recap_at);
        $session->{pages} = $thread->{pages} // [];
        $session->{prompt} = $thread->{prompt} if $thread->{prompted};
        if (($thread->{reply_at} // '') gt ($thread->{recap_at} // '')) {
            $session->{$_} = $thread->{$_} for qw(reply reply_at);
        }
    }
    save_state($STATE, $state) if $changed;
    keep_running(grep { $_->{pages} } values %$live);
    print $json->encode({ live => $live, watch => [ sort keys %watch ], whole => [ sessions_dir() ], files => \@files }), "\n";
}

main(@ARGV);
