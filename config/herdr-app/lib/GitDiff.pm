package GitDiff;
# Running git, and reading its diffs into rows to draw. Core modules only: the mods
# run it with /usr/bin/perl.
use strict;
use warnings;
use utf8;

use Encode qw(decode);
use Exporter qw(import);
use JSON::PP ();

our @EXPORT_OK = qw(git git_line parse_diff @DIFF);

our @DIFF = ('diff', '--no-ext-diff', '--no-textconv', '--no-color', '--src-prefix=a/', '--dst-prefix=b/');

my $MAX_TEXT = 2000;

# (exit code, output) of git in a folder. It writes nothing, not even its index.
sub git {
    my ($folder, @args) = @_;
    my $pid = open(my $out, '-|') // die "fork: $!\n";
    if (!$pid) {
        open STDERR, '>', '/dev/null';
        exec 'git', '--no-optional-locks', '-C', $folder, '-c', 'core.fsmonitor=false', '-c', 'core.quotepath=off', @args
            or exit 127;
    }
    local $/;
    my $text = <$out> // '';
    close $out;
    return ($? >> 8, $text);
}

# What git says in one line, or undef if it fails or says nothing.
sub git_line {
    my ($code, $text) = git(@_);
    chomp $text;
    return $code == 0 && length $text ? $text : undef;
}

# { files: [{ name, old, status, binary, added, removed, rows }], more }
#
# status is changed, created, deleted or renamed (old is the former name then), and
# rows are { kind: "@" | " " | "+" | "-", old, new, text } with the line numbers. Of
# all files together there are not more than $max rows; more is what is left out.
sub parse_diff {
    my ($diff, $max) = @_;
    my (@files, $rows);
    my $more = 0;
    for my $part (split /^(?=diff --git )/m, decode('UTF-8', $diff)) {
        my ($head, $body) = split /^(?=\@\@ )/m, $part, 2;
        my ($name) = $head =~ m{^diff --git .* "?b/(.*?)"?$}m or next;
        my %file = (name => $name, status => 'changed', added => 0, removed => 0, rows => []);
        if ($head =~ m{^\+\+\+ "?b/(.*?)"?\t?$}m)  { $file{name} = $1 }
        elsif ($head =~ m{^--- "?a/(.*?)"?\t?$}m)  { $file{name} = $1 }
        if    ($head =~ /^new file mode/m)         { $file{status} = 'created' }
        elsif ($head =~ /^deleted file mode/m)     { $file{status} = 'deleted' }
        elsif ($head =~ /^rename from "?(.*?)"?$/m) { @file{qw(status old)} = ('renamed', $1) }
        $file{binary} = JSON::PP::true() if $head =~ /^(?:Binary files|GIT binary patch)/m;

        my ($old, $new);
        for my $line (split /\n/, $body // '') {
            my ($kind, $text) = (substr($line, 0, 1), substr($line, 1));
            my %row = (kind => $kind);
            if ($line =~ /\A\@\@ -(\d+)(?:,\d+)? \+(\d+)/) { ($old, $new) = ($1, $2); $text = $line }
            elsif ($kind eq '+') { $row{new} = $new++; $file{added}++ }
            elsif ($kind eq '-') { $row{old} = $old++; $file{removed}++ }
            elsif ($kind eq ' ') { $row{old} = $old++; $row{new} = $new++ }
            else                 { next }    # "\ No newline at end of file"
            if (++$rows > $max) { $more++; next }
            $text =~ s/\r\z//;
            $text =~ s/\t/    /g;
            $text = substr($text, 0, $MAX_TEXT) . '…' if length $text > $MAX_TEXT;
            $row{text} = $text;
            push @{ $file{rows} }, \%row;
        }
        push @files, \%file;
    }
    return { files => \@files, more => $more };
}

1;
