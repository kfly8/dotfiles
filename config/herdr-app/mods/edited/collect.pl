#!/usr/bin/env perl
# Usage: collect.pl files|pulls [terminal]
#
# Print the files the Claude Code thread in a Herdr terminal has edited, or its pull
# requests, as JSON:
#
#   groups: [{ kind: repo | scratch | tmp | other, name, root, more, moreIgnored,
#              files: [{ path, name, at, state: created | edited | deleted | ignored }] }]
#   or
#   pulls: [{ url, repo, number, at }], the newest first
#   checkouts: every checkout the thread edited something in, also in its scratchpad
#   and
#   watch, whole, files: what to follow, see follow.js
#
# "state" is what is not committed yet, or that Git ignores the file, so most files have
# none. "more" and "moreIgnored" are how many files are left out.
#
# The transcript of the thread, and those of its subagents, tell the files edited
# with a tool. Some sessions also note what a shell command changed in a
# repository. For the others, and outside of repositories, a file counts as edited
# if a command names it and it was modified while that command ran. Everything in
# the scratchpad folder of the thread, where plans and notes go, is listed as well.
#
# Claude Code itself notes the pull requests which belong to a session.
use strict;
use warnings;
use utf8;

use Encode qw(decode encode);
use Fcntl qw(LOCK_EX);
use File::Basename qw(basename dirname);
use File::Find qw(find);
use File::Path qw(make_path);
use FindBin;
use POSIX qw(strftime);
use Time::Local qw(timegm);
# The mod folder is a symlink into the repository, where lib/ is.
use lib "$FindBin::RealBin/../../lib";
use ClaudeSessions qw($json sessions_dir live_sessions transcript_of read_added load_state save_state);
use GitDiff qw(git);

my $STATES = $ENV{HERDR_EDITED_STATE} // "$ENV{HOME}/.local/state/herdr-edited";
# Raise this to read the transcripts again after what is read from them changed.
my $VERSION = 5;

my $PER_GROUP = 300;
my $MAX_NAMES = 300;       # looked at per command
# A scratchpad can hold whole build trees. These bound what is looked at.
my $MAX_ENTRIES = 6000;
my $MAX_FOLDER  = 200;     # entries of a subfolder: more is not written by hand
my $PER_KIND    = 100;     # documents, images and others are kept apart

my @MARKS = (
    '"structuredPatch"', '"bashEditDiff"', '"notebook_path"', '"scratchpadDirectory"', '"name":"Bash"', '"pr-link"',
);

sub record {
    my ($state, $path, $at) = @_;
    return unless defined $path && $path =~ m{\A/};
    $path =~ s{\A/tmp/}{/private/tmp/};
    # The output of background commands, which Claude Code itself writes.
    return if $path =~ m{\A/private/tmp/claude-\d+/.*/tasks/[^/]+\.output\z};
    $state->{edited}{$path} = $at if $at gt ($state->{edited}{$path} // '');
}

sub iso { strftime('%Y-%m-%dT%H:%M:%SZ', gmtime $_[0]) }

sub epoch {
    my ($iso) = @_;
    my ($y, $mo, $d, $h, $mi, $s) = ($iso // '') =~ /\A(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)/ or return;
    return timegm($s, $mi, $h, $d, $mo - 1, $y);
}

# An absolute path without "." and "..".
sub absolute {
    my ($path, $base) = @_;
    $path =~ s{\A~(?=/|\z)}{$ENV{HOME}};
    $path = "$base/$path" unless $path =~ m{\A/};
    my @parts;
    for my $part (split m{/+}, $path) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @parts }
        else               { push @parts, $part }
    }
    return '/' . join '/', @parts;
}

# The paths a shell command may mean: every word which looks like a file, from
# every folder the command was in. Most do not exist, which is checked later.
sub named_paths {
    my ($command, $cwd) = @_;
    my %value;
    $value{$1} //= $2 while $command =~ m{(?:\A|[\s;&(])(\w+)=["']?([~/][^\s"';&|)]*)}g;
    $command =~ s/\$(?:\{(\w+)\}|(\w+))/$value{ $1 \/\/ $2 } \/\/ $&/ge;

    my @bases = ($cwd);
    while (@bases < 6 && $command =~ m{(?:\A|[\s;&(])cd\s+["']?([^\s"';&|)]+)}g) {
        push @bases, absolute($1, $bases[-1]);
    }
    my (%word, %path);
    while ($command =~ m{([\w.~/+\@%-]+)}g) {
        (my $word = $1) =~ s/[.:]+\z//;
        next unless $word =~ m{[^/.~]} && ($word =~ m{/} || $word =~ /\w\.\w{1,8}\z/);
        next if $word =~ m{\A//} || $word{$word}++;
        last if keys %word > $MAX_NAMES;
        $path{ absolute($word, $_) } = 1 for $word =~ m{\A[/~]} ? $cwd : @bases;
    }
    return [ keys %path ];
}

# When a file was modified, or undef. The commands of a thread name the same files
# over and over, so this is remembered for the run.
{
    my (%mtime, %folder);
    sub modified {
        my ($path) = @_;
        return $mtime{$path} if exists $mtime{$path};
        my $folder = dirname($path);
        $folder{$folder} //= -d encode('UTF-8', $folder) ? 1 : 0;
        my @stat = $folder{$folder} ? stat encode('UTF-8', $path) : ();
        return $mtime{$path} = @stat && -f _ ? $stat[9] : undef;
    }
}

sub read_command {
    my ($state, $entry) = @_;
    my $content = ref $entry->{message} eq 'HASH' ? $entry->{message}{content} : undef;
    return unless ref $content eq 'ARRAY';
    for my $block (grep { ref $_ eq 'HASH' } @$content) {
        next unless ($block->{type} // '') eq 'tool_use' && ($block->{name} // '') eq 'Bash';
        my $command = $block->{input}{command} // next;
        $state->{running}{ $block->{id} } =
            { at => $entry->{timestamp}, paths => named_paths($command, $entry->{cwd} // '/') };
    }
}

# The result of a command: which of the files it named did it modify? The line is
# not decoded, as the output of a command can be large.
sub read_result {
    my ($state, $line) = @_;
    return unless $line =~ /"tool_use_id":"([^"]+)"/;
    my $call = delete $state->{running}{$1} // return;
    my $at = rindex $line, '"timestamp":"';
    return if $at < 0;
    my ($from, $to) = (epoch($call->{at}), epoch(substr $line, $at + 13, 24));
    return unless defined $from && defined $to;
    for my $path (@{ $call->{paths} }) {
        my $mtime = modified($path) // next;
        record($state, $path, iso($mtime)) if $mtime >= $from && $mtime <= $to + 1;
    }
}

sub read_line {
    my ($state, $line) = @_;
    read_result($state, $line) if %{ $state->{running} // {} } && index($line, '"tool_use_id"') >= 0;
    return unless grep { index($line, $_) >= 0 } @MARKS;
    my $entry = eval { $json->decode($line) } // return;
    read_command($state, $entry);

    if (ref $entry->{attachment} eq 'HASH' && ref $entry->{attachment}{snapshot} eq 'HASH') {
        my $folder = $entry->{attachment}{snapshot}{scratchpadDirectory};
        $state->{scratch}{$folder} = 1 if defined $folder && $folder =~ m{\A/.*/scratchpad\z};
    }
    if (($entry->{type} // '') eq 'pr-link' && ($entry->{prUrl} // '') =~ m{\Ahttps://github\.com/}) {
        $state->{pulls}{ $entry->{prUrl} } //=
            { repo => $entry->{prRepository}, number => $entry->{prNumber}, at => $entry->{timestamp} };
    }
    my $result = $entry->{toolUseResult};
    return unless ref $result eq 'HASH';
    my $at = $entry->{timestamp} // '';
    if (exists $result->{structuredPatch}) {
        record($state, $result->{filePath}, $at);
    }
    elsif (defined $result->{notebook_path}) {
        record($state, $result->{notebook_path}, $at);
    }
    elsif (ref $result->{bashEditDiff} eq 'HASH') {
        my $diff = $result->{bashEditDiff};
        record($state, $_, $at) for map { @{ $diff->{$_} // [] } } qw(changedFiles createdFiles deletedFiles);
    }
}

# The transcripts of a session: its own, and those of its subagents.
sub transcripts {
    my ($main) = @_;
    (my $folder = $main) =~ s/\.jsonl\z//;
    my @found = ($main);
    find({ no_chdir => 1, wanted => sub { push @found, $_ if /\.jsonl\z/ && -f } }, "$folder/subagents")
        if -d "$folder/subagents";
    return @found;
}

sub kind_of {
    my ($path) = @_;
    return $path =~ /\.(?:md|markdown)\z/i ? 'doc'
        : $path =~ /\.(?:png|jpe?g|gif|webp|svg|bmp|tiff?|heic)\z/i ? 'image'
        :                                                              'other';
}

# The newest files of a scratchpad: { path => mtime }, and how many are left out.
sub scratch_files {
    my ($root) = @_;
    my (@queue, %mtime) = ($root);
    my $seen = 0;
    while (defined(my $folder = shift @queue)) {
        opendir my $dh, $folder or next;
        my @names = grep { !/\A\.\.?\z/ } readdir $dh;
        closedir $dh;
        # Checkouts, dependencies and generated trees are not what was written.
        next if $folder ne $root && (@names > $MAX_FOLDER || grep { $_ eq '.git' } @names);
        for my $name (@names) {
            next if $name =~ /\A(?:node_modules|\.git|\.DS_Store|__pycache__|blib|local)\z/;
            last if ++$seen > $MAX_ENTRIES;
            my $path = "$folder/$name";
            my @stat = lstat $path or next;
            if    (-d _) { push @queue, $path }
            elsif (-f _) { $mtime{$path} = $stat[9] }
        }
    }
    my (%count, @kept);
    for my $path (sort { $mtime{$b} <=> $mtime{$a} || $a cmp $b } keys %mtime) {
        push @kept, $path if ++$count{ kind_of($path) } <= $PER_KIND;
    }
    return ({ map { $_ => $mtime{$_} } @kept }, keys(%mtime) - @kept);
}

# The checkout a file belongs to, if any.
{
    my %root_of;
    sub repo_of {
        my ($folder) = @_;
        return $root_of{$folder} if exists $root_of{$folder};
        return $root_of{$folder} = $folder if -e encode('UTF-8', "$folder/.git");
        my $parent = dirname($folder);
        return $root_of{$folder} = $parent eq $folder ? undef : repo_of($parent);
    }
}

# { path => state } of the files of a checkout which are not committed as they are. Git
# does not ignore what is committed, even if a pattern matches it.
sub uncommitted {
    my ($root, @paths) = @_;
    my ($code, $text) = git(encode('UTF-8', $root), 'status', '--porcelain=v1', '-z', '--no-renames', '--untracked-files=all',
        '--ignored', '--', map { encode('UTF-8', $_) } @paths);
    my %state;
    for my $entry (split /\0/, decode('UTF-8', $text)) {
        my ($index, $tree, $name) = $entry =~ /\A(.)(.) (.+)\z/s or next;
        next if "$index$tree" eq 'AD';
        $state{"$root/$name"} = $index eq '!' ? 'ignored' : $index eq '?' || $index eq 'A' ? 'created' : "$index$tree" =~ /D/ ? 'deleted' : 'edited';
    }
    return \%state;
}

sub groups {
    my ($state) = @_;
    my %group;
    my $add = sub {
        my ($kind, $name, $root, $file) = @_;
        my $group = $group{$root} //= { kind => $kind, name => $name, root => $root, more => 0, files => [] };
        push @{ $group->{files} }, $file;
        return $group;
    };
    my @scratch = sort keys %{ $state->{scratch} // {} };

    my %paths_of;
    for my $path (keys %{ $state->{edited} // {} }) {
        next if grep { index($path, "$_/") == 0 && -e encode('UTF-8', $path) } @scratch;    # listed below
        my $repo = repo_of(dirname($path));
        if (defined $repo) {
            push @{ $paths_of{$repo} }, $path;
            next;
        }
        next unless -e encode('UTF-8', $path);
        my $file = { path => $path, at => $state->{edited}{$path} };
        if (index($path, "$ENV{HOME}/") == 0)                     { $add->('other', '~', $ENV{HOME}, $file) }
        elsif ($path =~ m{\A(/private/tmp|/private/var/folders|/var/folders)/}) { $add->('tmp', 'tmp', $1, $file) }
        else                                                         { $add->('other', '/', '', $file) }
    }
    for my $repo (keys %paths_of) {
        my $states = uncommitted($repo, @{ $paths_of{$repo} });
        for my $path (@{ $paths_of{$repo} }) {
            my $file = { path => $path, at => $state->{edited}{$path} };
            $file->{state} = $states->{$path} if $states->{$path};
            # What is gone is only of interest until that is committed.
            next if !-e encode('UTF-8', $path) && ($file->{state} // '') ne 'deleted';
            $add->('repo', basename($repo), $repo, $file);
        }
    }
    for my $root (@scratch) {
        my ($files, $more) = scratch_files($root);
        for my $path (keys %$files) {
            my $name = eval { decode('UTF-8', $path, Encode::FB_CROAK | Encode::LEAVE_SRC) } // next;
            $add->('scratch', 'scratchpad', $root, { path => $name, at => iso($files->{$path}) })->{more} = $more;
        }
    }

    my @groups;
    for my $group (values %group) {
        my @files = sort { $b->{at} cmp $a->{at} || $a->{path} cmp $b->{path} } @{ $group->{files} };
        if ($group->{kind} ne 'scratch') {
            # Counted apart, as the ignored ones may be hidden.
            my %count = (more => 0, moreIgnored => 0);
            @files = grep { ++$count{ ($_->{state} // '') eq 'ignored' ? 'moreIgnored' : 'more' } <= $PER_GROUP } @files;
            $group->{$_} = $count{$_} > $PER_GROUP ? $count{$_} - $PER_GROUP : 0 for keys %count;
        }
        $_->{name} = substr $_->{path}, length($group->{root}) + 1 for @files;
        $group->{files} = \@files;
        push @groups, $group;
    }
    my %rank = (repo => 0, scratch => 1, tmp => 2, other => 3);
    return [ sort { $rank{ $a->{kind} } <=> $rank{ $b->{kind} } || $b->{files}[0]{at} cmp $a->{files}[0]{at} } @groups ];
}

sub main {
    my ($part, $terminal) = @_;
    die "usage: collect.pl files|pulls [terminal]\n" unless ($part // '') =~ /\A(?:files|pulls)\z/;
    my $session = defined $terminal ? live_sessions()->{$terminal} : undef;
    my %out = (watch => [ sessions_dir() ], whole => [ sessions_dir() ], files => []);
    my $main = $session ? transcript_of($session->{id}) : undef;
    if (defined $main) {
        my $file    = "$STATES/$session->{id}.json";
        # Both panels ask at the same time: the second one uses what the first has read.
        make_path($STATES);
        open my $lock, '>', "$STATES/lock" or die "$STATES/lock: $!\n";
        flock $lock, LOCK_EX;
        my $state   = load_state($file, $VERSION);
        my $changed = 0;
        for my $path (transcripts($main)) {
            my $name   = basename($path);
            my $before = $state->{offsets}{$name} // 0;
            $before = 0 if (-s $path // 0) < $before;    # written anew
            my $after = read_added($path, $before, sub { read_line($state, $_[0]) });
            next if $after == ($state->{offsets}{$name} // 0);
            $state->{offsets}{$name} = $after;
            $changed = 1;
        }
        save_state($file, $state) if $changed;
        close $lock;
        push @{ $out{watch} }, dirname($main);
        $out{files} = [ sort keys %{ $state->{offsets} } ];
        if ($part eq 'files') {
            $out{groups} = groups($state);
            my @scratch = grep { -d } sort keys %{ $state->{scratch} // {} };
            push @{ $out{$_} }, @scratch for qw(watch whole);
        }
        else {
            my $pulls = $state->{pulls} // {};
            $out{pulls} = [ map { { url => $_, %{ $pulls->{$_} } } } sort { $pulls->{$b}{at} cmp $pulls->{$a}{at} } keys %$pulls ];
            my %checkout = map { $_ => 1 } grep { defined } map { repo_of(dirname($_)) } keys %{ $state->{edited} // {} };
            $out{checkouts} = [ sort keys %checkout ];
        }
    }
    print $json->encode({ session => $session, %out }), "\n";
}

main(@ARGV);
