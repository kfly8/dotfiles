#!/usr/bin/env perl
# List the artifacts published by Claude Code on this machine, as JSON, with the
# threads (sessions) which published them and the Herdr terminals running them.
#
# The source is the transcripts under ~/.claude/projects. They are read
# incrementally: the offset of every transcript is kept in the state file, which
# also keeps the artifacts after their transcripts have been cleaned up.
#
# The things an artifact asks the reader to confirm are, in this order:
#   1. <meta name="confirm" content="..."> and, once answered,
#      <meta name="confirmed" content="..."> (if either is present, nothing else is
#      looked at; an empty content means "nothing to confirm")
#   2. headings which ask for a decision
#   3. a title which asks for a decision
#
# What a thread is up to is not summarized here, which would cost tokens: Claude
# Code writes a recap ("away_summary") into the transcript by itself. It is
# listed with what was said after it.
#
# The pages are copied next to the state file, so that they can still be
# previewed after the files they were published from are gone.
use strict;
use warnings;
use utf8;

use Encode qw(decode encode);
use File::Basename qw(basename dirname);
use File::Find qw(find);
use File::Path qw(make_path remove_tree);
use JSON::PP ();

my $PROJECTS = $ENV{HERDR_ARTIFACTS_PROJECTS} // "$ENV{HOME}/.claude/projects";
my $STATE    = $ENV{HERDR_ARTIFACTS_STATE}
    // "$ENV{HOME}/.local/state/herdr-artifacts/state.json";
my $PAGES    = dirname($STATE) . '/pages';
my $SESSIONS = $ENV{HERDR_ARTIFACTS_SESSIONS} // "$ENV{HOME}/.claude/sessions";
# Raise this to read every transcript again after what is read from them changed.
my $VERSION  = 8;
my $MAX_ASSET = 4 * 1024 * 1024;

my $PUBLISH = qr/publish_files|publish_version|edit_version|create_from_type|delete_artifact/;
my $CALL    = qr/"name":"(?:mcp__[^"]*?[Aa]rtifacts?__(?:$PUBLISH)|Artifact)"/;

my $ASK = qr/
      決めていただ | 決めてほし | 決めてくださ | 選んでくださ | 伺うこと | 伺いたい
    | 確かめてほし | 確認してほし | 確認してくださ | 教えてくださ | お願いしたい | ご判断
    | (?i:open\s+questions|decisions?\s+needed|please\s+(?:confirm|choose|decide))
/x;
my $ASK_TITLE   = qr/\A相談\s*[:：] | 決めて | 判断 | 確認のお願い | $ASK/x;
my $SETTLED     = qr/決まりました/;
my $NUMBERED    = qr/\A[0-9０-９]+\s*[.．)）、]/;
my $QUESTION    = qr/(?:ですか|ますか|でしょうか)\s*[?？]?\z/;

# JSON::XS is much faster on large transcripts, but is not a core module.
my $JSON = eval { require JSON::XS; 'JSON::XS' } // 'JSON::PP';
my $json = $JSON->new->utf8;

sub load_state {
    open my $fh, '<:raw', $STATE or return {};
    local $/;
    return eval { $json->decode(<$fh>) } // {};
}

sub save_state {
    my ($state) = @_;
    make_path(dirname($STATE));
    my $tmp = "$STATE.$$";
    open my $fh, '>:raw', $tmp or die "$tmp: $!\n";
    print {$fh} $json->encode($state);
    close $fh or die "$tmp: $!\n";
    rename $tmp, $STATE or die "$STATE: $!\n";
}

sub plain_text {
    my ($html) = @_;
    $html =~ s/<[^>]+>//g;
    $html =~ s/&lt;/</g;
    $html =~ s/&gt;/>/g;
    $html =~ s/&quot;/"/g;
    $html =~ s/&#39;/'/g;
    $html =~ s/&nbsp;/ /g;
    $html =~ s/&amp;/&/g;
    $html =~ s/\s+/ /g;
    $html =~ s/\A | \z//g;
    return $html;
}

# The contents of every <meta name="$name">, or undef if there is none.
sub metas {
    my ($html, $name) = @_;
    my ($found, @contents);
    while ($html =~ /<meta\b([^>]*)>/gi) {
        my $attrs = $1;
        next unless $attrs =~ /\bname\s*=\s*["']\Q$name\E["']/i;
        $found = 1;
        next unless $attrs =~ /\bcontent\s*=\s*(["'])(.*?)\1/is;
        my $text = plain_text($2);
        push @contents, $text if length $text;
    }
    return $found ? \@contents : undef;
}

# Returns ({ items => [...], confirmed => [...], explicit => bool, settled => bool })
sub inspect_page {
    my ($html) = @_;
    $html =~ s/<!--.*?-->//gs;
    $html =~ s/<(script|style)\b.*?<\/\1>//gsi;

    my $confirm   = metas($html, 'confirm');
    my $confirmed = metas($html, 'confirmed');
    return { items => $confirm // [], confirmed => $confirmed // [], explicit => 1, settled => 0 }
        if $confirm || $confirmed;

    my @headings;
    while ($html =~ /<h([1-4])\b[^>]*>(.*?)<\/h\1>/gsi) {
        my ($level, $inner) = ($1, $2);
        my $text = plain_text($inner);
        push @headings, [$level, $text] if length $text;
    }

    my (@items, %seen, $settled);
    my $add = sub { push @items, $_[0] unless $seen{ $_[0] }++ };
    for my $i (0 .. $#headings) {
        my ($level, $text) = @{ $headings[$i] };
        $settled = 1 if $text =~ $SETTLED;
        if ($text =~ $ASK) {
            my @below;
            for my $j ($i + 1 .. $#headings) {
                last if $headings[$j][0] <= $level;
                push @below, $headings[$j][1];
            }
            my @numbered = grep { /$NUMBERED/ } @below;
            # Below a page title, only numbered headings are the questions.
            @below = @numbered if @numbered || $level == 1;
            $add->($_) for @below ? @below : ($text);
        }
        elsif ($text =~ $NUMBERED && $text =~ $QUESTION) {
            $add->($text);
        }
    }
    return { items => \@items, confirmed => [], explicit => 0, settled => $settled ? 1 : 0 };
}

sub read_page {
    my ($input) = @_;
    return $input->{content} if defined $input->{content};
    my $path = $input->{file_path};
    # The MCP tools give a list of files; the built-in tool a hash, and file_path.
    my $files = ref $input->{files} eq 'ARRAY' ? $input->{files} : [];
    for my $file (@$files) {
        $path = $file->{path} if ref $file eq 'HASH' && ($file->{as} // '') eq 'index.html';
    }
    return undef unless defined $path && $path =~ /\.html?\z/i && -f $path;
    open my $fh, '<:raw', $path or return undef;
    local $/;
    return decode('UTF-8', scalar <$fh>);
}

sub page_dir {
    my ($url) = @_;
    my ($key) = $url =~ m{/([A-Za-z0-9_-]+)/?\z};
    return defined $key ? "$PAGES/$key" : undef;
}

sub write_file {
    my ($file, $bytes) = @_;
    make_path(dirname($file));
    open my $fh, '>:raw', $file or return;
    print {$fh} $bytes;
    close $fh;
}

sub read_text {
    my ($file) = @_;
    open my $fh, '<:raw', $file or return undef;
    local $/;
    return decode('UTF-8', scalar <$fh>);
}

# Keep a copy of the page and of the files published along with it.
sub save_page {
    my ($dir, $html, $input) = @_;
    write_file("$dir/index.html", encode('UTF-8', $html));
    my $files = ref $input->{files} eq 'ARRAY' ? $input->{files} : [];
    for my $file (@$files) {
        next unless ref $file eq 'HASH';
        my ($as, $path) = @$file{qw(as path)};
        next unless defined $as && defined $path && $as ne 'index.html';
        # The name comes from a transcript: it must not leave the directory.
        next if $as =~ m{\A/} || grep { $_ eq '..' } split m{/}, $as;
        next unless -f $path && -s $path <= $MAX_ASSET;
        open my $fh, '<:raw', $path or next;
        local $/;
        write_file("$dir/" . encode('UTF-8', $as), scalar <$fh>);
    }
}

# The page after edit_version, or undef if the edits do not fit our copy.
sub edited_page {
    my ($dir, $input) = @_;
    return undef if ($input->{path} // 'index.html') ne 'index.html';
    my $html = read_text("$dir/index.html") // return undef;
    for my $edit (@{ ref $input->{edits} eq 'ARRAY' ? $input->{edits} : [] }) {
        my ($old, $new) = @$edit{qw(old_text new_text)};
        return undef unless defined $old && length $old && defined $new;
        my $at = index $html, $old;
        return undef if $at < 0;
        substr($html, $at, length $old) = $new;
    }
    return $html;
}

# The JSON a publish answered with, whichever tool it was.
sub answer_of {
    my ($entry, $block) = @_;
    my $result = $entry->{toolUseResult};
    return $result if ref $result eq 'HASH';

    my $content = $block->{content};
    my @texts = ref $content eq 'ARRAY'
        ? map { ref $_ eq 'HASH' ? $_->{text} // () : () } @$content
        : ($content // ());
    for my $text (@texts) {
        next unless $text =~ /\A\s*\{/;
        my $answer = eval { $JSON->new->decode($text) };
        return $answer if ref $answer eq 'HASH';
    }
    return undef;
}

sub apply {
    my ($state, $call, $entry, $block) = @_;
    return if $block->{is_error};
    my $items = $state->{items} //= {};

    if ($call->{tool} eq 'delete_artifact') {
        my $slug = $call->{input}{slug} // return;
        for my $url (keys %$items) {
            next unless ($items->{$url}{slug} // '') eq $slug || $url eq $slug;
            my $dir = page_dir($url);
            remove_tree($dir) if defined $dir && -d $dir;
            delete $items->{$url};
        }
        return;
    }

    # The built-in tool also lists and reads artifacts, which publishes nothing.
    my $action = $call->{input}{action} // 'publish';
    return unless $action eq 'publish';

    my $answer = answer_of($entry, $block) // return;
    return if $answer->{file_read} || $answer->{quickstart};
    my $url = $answer->{url} // return;
    return unless $url =~ m{\Ahttps://claude\.ai/};

    my $at   = $entry->{timestamp} // '';
    my $item = $items->{$url} //= { url => $url, updated => '', page_at => '', confirm => [] };

    my $session = $entry->{sessionId};
    if (defined $session && $at ge ($item->{sessions}{$session} // '')) {
        $item->{sessions}{$session} = $at;
    }

    if ($at ge $item->{updated}) {
        $item->{updated} = $at;
        $item->{title}   = $answer->{title} // $call->{input}{title} // $item->{title};
        $item->{slug}    = $answer->{slug} // $item->{slug};
        $item->{repo}    = basename($entry->{cwd}) if $entry->{cwd};
    }

    return if $at lt $item->{page_at};
    my $dir  = page_dir($url) // return;
    my $edit = $call->{tool} eq 'edit_version';
    my $html = $edit ? edited_page($dir, $call->{input}) : read_page($call->{input});
    return unless defined $html;

    save_page($dir, $html, $edit ? {} : $call->{input});
    my $page = inspect_page($html);
    $item->{page_at}   = $at;
    $item->{confirm}   = $page->{items};
    $item->{confirmed} = $page->{confirmed};
    $item->{explicit}  = $page->{explicit};
    $item->{settled}   = $page->{settled};
}

# The title of a thread: the one the person gave it, else the generated one.
sub scan_title {
    my ($state, $line) = @_;
    return unless $line =~ /"type":"(?:ai|custom)-title"/;
    my $entry = eval { $json->decode($line) } // return;
    my $session = $entry->{sessionId} // return;
    my $kind  = $entry->{type} eq 'custom-title' ? 'custom' : 'ai';
    my $title = $entry->{customTitle} // $entry->{aiTitle} // return;
    $state->{threads}{$session}{$kind} = $title;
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
sub scan_goal {
    my ($thread, $status, $at) = @_;
    my $condition = excerpt($status->{condition} // return);
    if ($status->{met} && $status->{sentinel}) {
        delete $thread->{goal};
        return;
    }
    my $old  = $thread->{goal};
    my $goal = $old && $old->{condition} eq $condition ? $old : { condition => $condition };
    $goal->{state}  = $status->{met} ? 'met' : 'active';
    $goal->{at}     = $at;
    $goal->{reason} = excerpt($status->{reason}) if defined $status->{reason};
    $thread->{goal} = $goal;
}

# The recap of a thread, the instruction given after it, and its goal.
sub scan_status {
    my ($state, $line) = @_;
    my $recap = index($line, '"subtype":"away_summary"') >= 0;
    return
        unless $recap
        || index($line, '"type":"last-prompt"') >= 0
        || index($line, '"type":"goal_status"') >= 0
        || index($line, 'Goal paused') >= 0;
    my $entry = eval { $json->decode($line) } // return;
    my $session = $entry->{sessionId} // return;
    my $thread  = $state->{threads}{$session} //= {};
    if ($recap && ($entry->{subtype} // '') eq 'away_summary') {
        (my $text = $entry->{content} // '') =~ s/\s*\(turn off recaps in \/config\)\s*\z//;
        $thread->{recap}    = $text;
        $thread->{recap_at} = $entry->{timestamp};
        delete $thread->{prompted};
    }
    elsif (($entry->{type} // '') eq 'attachment' && ($entry->{attachment}{type} // '') eq 'goal_status') {
        scan_goal($thread, $entry->{attachment}, $entry->{timestamp}) unless $entry->{isSidechain};
    }
    elsif (($entry->{subtype} // '') eq 'informational' && ($entry->{content} // '') =~ /\AGoal paused/) {
        $thread->{goal}{state} = 'paused' if $thread->{goal};
    }
    elsif (($entry->{type} // '') eq 'last-prompt') {
        my $prompt = excerpt($entry->{lastPrompt} // return);
        # The same prompt is written again and again.
        return if $prompt eq ($thread->{prompt} // '');
        $thread->{prompt}   = $prompt;
        $thread->{prompted} = 1;
        # A message makes a paused goal go on.
        my $goal = $thread->{goal};
        $goal->{state} = 'active' if $goal && $goal->{state} eq 'paused';
    }
}

# The last thing said to the person, decoded once per scan of a transcript.
sub scan_reply {
    my ($state, $line) = @_;
    my $entry = eval { $json->decode($line) } // return;
    return if ($entry->{type} // '') ne 'assistant' || $entry->{isSidechain};
    my $content = $entry->{message}{content};
    return unless ref $content eq 'ARRAY';
    my ($text) = map { $_->{text} } grep { ref $_ eq 'HASH' && ($_->{type} // '') eq 'text' } @$content;
    return unless defined $text;
    my $thread = $state->{threads}{ $entry->{sessionId} // return } //= {};
    $thread->{reply}    = excerpt($text);
    $thread->{reply_at} = $entry->{timestamp};
}

sub scan_line {
    my ($state, $events, $calls, $line) = @_;
    scan_status($state, $line);
    scan_title($state, $line) if index($line, '-title"') >= 0;

    # Transcripts are large. index() rules out most lines before any regex runs.
    my $is_call = index($line, '"tool_use"') >= 0 && index($line, 'rtifact') >= 0 && $line =~ $CALL;
    return unless $is_call || grep { index($line, $_) >= 0 } keys %$calls;

    my $entry = eval { $json->decode($line) } // return;
    my $content = ref $entry->{message} eq 'HASH' ? $entry->{message}{content} : undef;
    return unless ref $content eq 'ARRAY';

    for my $block (@$content) {
        next unless ref $block eq 'HASH';
        my $type = $block->{type} // '';
        if ($type eq 'tool_use') {
            my $name = $block->{name} // '';
            next unless qq("name":"$name") =~ $CALL;
            my $tool = (split /__/, $name)[-1];
            $calls->{ $block->{id} } = { tool => $tool, input => $block->{input} // {} };
        }
        elsif ($type eq 'tool_result') {
            my $call = delete $calls->{ $block->{tool_use_id} // '' } // next;
            push @$events, [ $entry->{timestamp} // '', $call, $entry, $block ];
        }
    }
}

sub scan_file {
    my ($state, $events, $path) = @_;
    my $size = -s $path // return;
    my $offset = $state->{offsets}{$path} // 0;
    $offset = 0 if $size < $offset;
    return if $size == $offset;

    open my $fh, '<:raw', $path or return;
    seek $fh, $offset, 0;
    # Calls which have not been answered yet, of this transcript only.
    my $calls = $state->{pending}{$path} // {};
    my $reply;
    while (my $line = <$fh>) {
        # A line still being written is read again next time.
        last unless $line =~ /\n\z/;
        $offset += length $line;
        scan_line($state, $events, $calls, $line);
        $reply = $line
            if index($line, '"type":"assistant"') >= 0 && index($line, '"type":"text"') >= 0
            && index($line, '"isSidechain":true') < 0;
    }
    scan_reply($state, $reply) if defined $reply;
    $state->{offsets}{$path} = $offset;
    if (%$calls) { $state->{pending}{$path} = $calls }
    else         { delete $state->{pending}{$path} }
}

# The running sessions, by the Herdr terminal each of them runs in.
sub live_sessions {
    my %session_of;
    for my $file (glob "$SESSIONS/*.json") {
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

sub listing {
    my ($state, $live) = @_;
    my %name = map { ($_->{id} // '') => $_->{title} } values %$live;
    my $title_of = sub {
        my ($id) = @_;
        my $thread = $state->{threads}{$id} // {};
        return $name{$id} // $thread->{custom} // $thread->{ai} // '';
    };
    my @items;
    for my $item (values %{ $state->{items} // {} }) {
        my $title = $item->{title} // '(no title)';
        my @confirm = @{ $item->{confirm} // [] };
        if (!@confirm && !$item->{explicit} && !$item->{settled} && $title =~ $ASK_TITLE) {
            @confirm = ($title);
        }
        my $dir  = page_dir($item->{url});
        my $page = defined $dir && -f "$dir/index.html" ? "$dir/index.html" : undef;
        my $sessions = $item->{sessions} // {};
        my @threads = map { { id => $_, title => $title_of->($_) } }
            sort { $sessions->{$b} cmp $sessions->{$a} } keys %$sessions;
        push @items, {
            url       => $item->{url},
            threads   => \@threads,
            confirmed => $item->{confirmed} // [],
            page      => $page,
            title     => $title,
            repo      => $item->{repo} // '',
            updated   => $item->{updated},
            confirm   => \@confirm,
        };
    }
    return [ sort { $b->{updated} cmp $a->{updated} } @items ];
}

sub main {
    my $state = load_state();
    if (($state->{version} // 0) != $VERSION) {
        delete @$state{qw(offsets pending)};
        $_->{page_at} = '' for values %{ $state->{items} // {} };
        # Read again from the start, so that nothing stale is kept.
        delete $_->{goal} for values %{ $state->{threads} // {} };
        $state->{version} = $VERSION;
    }
    my @files;
    find({ no_chdir => 1, wanted => sub { push @files, $_ if /\.jsonl\z/ && -f } }, $PROJECTS)
        if -d $PROJECTS;
    my @events;
    scan_file($state, \@events, $_) for sort @files;
    apply($state, @$_[1 .. 3]) for sort { $a->[0] cmp $b->[0] } @events;

    my %exists = map { $_ => 1 } @files;
    for my $key (qw(offsets pending)) {
        delete @{ $state->{$key} }{ grep { !$exists{$_} } keys %{ $state->{$key} // {} } };
    }

    save_state($state);
    my $live = live_sessions();
    for my $session (values %$live) {
        my $thread = $state->{threads}{ $session->{id} // '' } // {};
        $session->{title} //= $thread->{custom} // $thread->{ai};
        $session->{recap}    = $thread->{recap};
        $session->{recap_at} = $thread->{recap_at};
        $session->{goal}     = $thread->{goal};
        # Only what the recap does not know yet.
        $session->{prompt} = $thread->{prompted} ? $thread->{prompt} : undef;
        my $newer = ($thread->{reply_at} // '') gt ($thread->{recap_at} // '');
        $session->{reply}    = $newer ? $thread->{reply}    : undef;
        $session->{reply_at} = $newer ? $thread->{reply_at} : undef;
    }
    print $json->encode({ items => listing($state, $live), live => $live }), "\n";
}

main();
