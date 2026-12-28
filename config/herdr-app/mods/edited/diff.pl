#!/usr/bin/env perl
# Usage: diff.pl <file>
#
# Print what is not committed yet of a file in a Git repository, as JSON:
#
#   { root, from, files, more }    files is empty without changes, else the one file:
#                                  see parse_diff in lib/GitDiff.pm
#
# "from" is the commit it is compared with, the latest one. A file Git does not know
# yet is new, unless it is ignored.
use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use FindBin;
use JSON::PP ();
use lib "$FindBin::RealBin/../../lib";
use GitDiff qw(git git_line parse_diff @DIFF);

my $MAX_ROWS = 5000;
my $EMPTY    = '4b825dc642cb6eb9a060e54bf8d69288fbee4904';    # the tree without files

my ($path) = @ARGV;
die "usage: diff.pl <file>\n" unless defined $path;

# The folder of a deleted file can be gone as well.
my $folder = dirname($path);
$folder = dirname($folder) until -d $folder;

my %out  = (files => [], more => 0);
my $root = git_line($folder, 'rev-parse', '--show-toplevel');
if (defined $root) {
    my $file = join '/', abs_path($folder), substr($path, length($folder) + 1);
    my $head = git_line($root, 'rev-parse', '-q', '--verify', 'HEAD');
    # Git leaves an untracked file out of this.
    my (undef, $diff) = git($root, @DIFF, '--no-renames', $head // $EMPTY, '--', $file);
    if ($diff eq '' && -f $file && !defined git_line($root, 'ls-files', '--', $file)
        && (git($root, 'check-ignore', '-q', '--', $file))[0] != 0) {
        (undef, $diff) = git($root, @DIFF, '--no-index', '--', '/dev/null', substr($file, length($root) + 1));
    }
    %out = (root => $root, from => $head, %{ parse_diff($diff, $MAX_ROWS) });
}
# In a fixed order, as the preview looks whether this changed.
print JSON::PP->new->utf8->canonical->encode(\%out), "\n";
