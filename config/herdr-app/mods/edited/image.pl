#!/usr/bin/env perl
# Usage: image.pl <image> <folder>
#
# Put an image where the Herdr app can show it (it only shows images in its own
# folder), scaled down if it is huge. Prints { file, width, height } as JSON.
use strict;
use warnings;
use utf8;

use Digest::MD5 qw(md5_hex);
use File::Copy qw(copy);
use File::Path qw(make_path);
use JSON::PP ();

my $MAX  = 2400;    # px of the longer side
my $KEEP = 40;      # images

my ($path, $folder) = @ARGV;
die "usage: image.pl <image> <folder>\n" unless defined $folder;
my @stat = stat $path or die "$path: $!\n";
my ($ext) = lc($path) =~ /\.(\w+)\z/ or die "$path: not an image\n";

my ($width, $height);
if ($ext eq 'svg') {
    open my $fh, '<:raw', $path or die "$path: $!\n";
    local $/;
    my ($tag) = <$fh> =~ /(<svg\b[^>]*>)/s or die "$path: no <svg>\n";
    ($width)  = $tag =~ /\swidth\s*=\s*["']([\d.]+)(?:px)?["']/;
    ($height) = $tag =~ /\sheight\s*=\s*["']([\d.]+)(?:px)?["']/;
    ($width, $height) = $tag =~ /\sviewBox\s*=\s*["']\s*\S+[\s,]+\S+[\s,]+([\d.]+)[\s,]+([\d.]+)/
        unless $width && $height;
    ($width, $height) = (800, 600) unless $width && $height;
}
else {
    open my $sips, '-|', 'sips', '-g', 'pixelWidth', '-g', 'pixelHeight', $path or die "sips: $!\n";
    while (<$sips>) {
        $width  = $1 if /pixelWidth: (\d+)/;
        $height = $1 if /pixelHeight: (\d+)/;
    }
    close $sips;
    die "$path: not an image\n" unless $width && $height;
}

my $longer = $width > $height ? $width : $height;
my $shrink = $ext ne 'svg' && $longer > $MAX;
my $as_is  = $ext =~ /\A(?:svg|png|jpe?g|gif|webp)\z/ && !$shrink;
my $name   = md5_hex("$path $stat[9] $stat[7]") . '.' . ($as_is ? $ext : 'png');
if (!-e "$folder/$name") {
    make_path($folder);
    my $tmp = "$folder/.$$-$name";
    if ($as_is) {
        copy($path, $tmp) or die "$tmp: $!\n";
    }
    else {
        my @scale = $shrink ? ('-Z', $MAX) : ();
        open my $null, '>', '/dev/null' or die $!;
        open my $out, '>&', \*STDOUT or die $!;
        open STDOUT, '>&', $null or die $!;
        my $failed = system 'sips', '-s', 'format', 'png', @scale, $path, '--out', $tmp;
        open STDOUT, '>&', $out or die $!;
        die "$path: sips failed\n" if $failed;
    }
    rename $tmp, "$folder/$name" or die "$folder/$name: $!\n";
}

my %age = map { $_ => -M $_ } glob "$folder/*.*";
my @old = sort { $age{$a} <=> $age{$b} } grep { defined $age{$_} } keys %age;
unlink @old[ $KEEP .. $#old ] if @old > $KEEP;

print JSON::PP->new->encode({ file => $name, width => $width + 0, height => $height + 0 }), "\n";
