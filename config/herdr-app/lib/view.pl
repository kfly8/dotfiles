#!/usr/bin/env perl
# Show a page in a window of its own, for the mods, which cannot show HTML. It is an
# artifact, copied by the collect.pl of that mod, or one on a server of this machine.
#
#   view.pl build         build the viewer, unless that is done
#   view.pl open REQUEST  and open a page: the JSON viewer.swift takes
#
# Fails without the developer tools of Apple, which build it.
use strict;
use warnings;

use Digest::SHA qw(sha1_hex);
use Fcntl qw(LOCK_EX);
use File::Basename qw(dirname);
use File::Path qw(make_path remove_tree);
use FindBin;
use JSON::PP ();
use POSIX ();

my $SOURCE = "$FindBin::RealBin/viewer.swift";
my $STATE  = $ENV{HERDR_ARTIFACTS_STATE} // "$ENV{HOME}/.local/state/herdr-artifacts";

my $json = JSON::PP->new->utf8;

sub slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "$file: $!\n";
    local $/;
    return scalar <$fh>;
}

# The path of the viewer built from the source as it is now. Its own name stays the
# same, as macOS keeps the cookies of what it shows under that.
sub build {
    my $folder = "$STATE/viewer-" . substr sha1_hex(slurp($SOURCE)), 0, 12;
    my $viewer = "$folder/herdr-viewer";
    return $viewer if -x $viewer;
    make_path($STATE);
    # A click can come while it is being built.
    open my $lock, '>', "$STATE/viewer.lock" or die "$STATE/viewer.lock: $!\n";
    flock $lock, LOCK_EX;
    return $viewer if -x $viewer;
    # Without the tools swiftc would ask the person to install them.
    system('/usr/bin/xcode-select -p >/dev/null 2>&1') == 0 or die "no developer tools\n";
    remove_tree(glob "$STATE/viewer-*");
    make_path($folder);
    my $output = `/usr/bin/swiftc -O -o '$viewer.new' '$SOURCE' 2>&1`;
    die "swiftc: $output\n" if $?;
    rename "$viewer.new", $viewer or die "$viewer: $!\n";
    return $viewer;
}

# The pages are published without a doctype or a charset: claude.ai adds them.
sub complete {
    my ($page) = @_;
    my $copy = dirname($page) . '/_view.html';
    my $html = slurp($page);
    open my $fh, '>:raw', "$copy.$$" or die "$copy: $!\n";
    print {$fh} '<!DOCTYPE html><meta charset="utf-8"><meta name="viewport" content="width=device-width">', $html;
    close $fh or die "$copy: $!\n";
    rename "$copy.$$", $copy or die "$copy: $!\n";
    return $copy;
}

sub main {
    my ($what, $request) = @_;
    die "usage: view.pl build | view.pl open REQUEST\n"
        unless ($what // '') eq 'build' || ($what // '') eq 'open' && defined $request;
    my $viewer = build();
    return if $what eq 'build';

    $request = $json->decode($request);
    $request->{page} = complete($request->{page}) if defined $request->{page};
    my $pid = fork // die "fork: $!\n";
    return if $pid;
    # On its own, as the app waits for the output of what it runs.
    POSIX::setsid();
    open STDIN,  '<', '/dev/null';
    open STDOUT, '>', '/dev/null';
    open STDERR, '>', '/dev/null';
    exec $viewer, $json->encode($request) or POSIX::_exit(127);
}

main(@ARGV);
