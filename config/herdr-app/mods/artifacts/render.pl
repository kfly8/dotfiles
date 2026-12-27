#!/usr/bin/env perl
# Draw a page copied by collect.pl as a PNG, with a headless Chrome.
# A Herdr mod cannot show HTML, so this picture is the preview.
#
#   render.pl PAGE OUTPUT_DIR (light|dark)
#
# Prints {"file": name in OUTPUT_DIR, "width": px, "height": px}.
use strict;
use warnings;

use File::Basename qw(basename dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON::PP ();
use MIME::Base64 qw(decode_base64);
use POSIX ();

my $CHROME = $ENV{HERDR_ARTIFACTS_CHROME}
    // '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
my $WIDTH      = 900;
my $SCALE      = 1.5;
my $MAX_HEIGHT = 6000;    # a taller page is cut: the picture must stay a texture
# Kept between renders, or web fonts are downloaded again for every picture.
my $CACHE = $ENV{HERDR_ARTIFACTS_CHROME_CACHE}
    // "$ENV{HOME}/.local/state/herdr-artifacts/chrome-cache";

my $json = JSON::PP->new->utf8;

sub png_size {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "$file: $!\n";
    read($fh, my $head, 24) == 24 or die "$file: too short\n";
    return unpack 'x16 N N', $head;
}

# The DevTools protocol over fd 3 and 4: JSON messages, each ended by NUL.
sub start_chrome {
    my ($profile) = @_;
    pipe(my $chrome_in,  my $to_chrome)   or die "pipe: $!\n";
    pipe(my $from_chrome, my $chrome_out) or die "pipe: $!\n";
    my $pid = fork // die "fork: $!\n";
    if (!$pid) {
        # Move both out of the way first, so that neither dup2 overwrites the other.
        POSIX::dup2(fileno($chrome_in),  20);
        POSIX::dup2(fileno($chrome_out), 21);
        POSIX::dup2(20, 3);
        POSIX::dup2(21, 4);
        POSIX::close($_) for 20, 21;
        open STDOUT, '>', '/dev/null';
        open STDERR, '>', '/dev/null';
        exec $CHROME, '--headless=new', '--remote-debugging-pipe', "--user-data-dir=$profile",
            "--disk-cache-dir=$CACHE",
            '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', '--mute-audio';
        POSIX::_exit(127);
    }
    close $chrome_in;
    close $chrome_out;
    return { pid => $pid, in => $to_chrome, out => $from_chrome, buffer => '', events => [], id => 0 };
}

sub receive {
    my ($chrome) = @_;
    while (index($chrome->{buffer}, "\0") < 0) {
        sysread($chrome->{out}, $chrome->{buffer}, 65536, length $chrome->{buffer})
            or die "Chrome closed the connection ($CHROME)\n";
    }
    my $at      = index $chrome->{buffer}, "\0";
    my $message = substr $chrome->{buffer}, 0, $at;
    substr($chrome->{buffer}, 0, $at + 1) = '';
    return $json->decode($message);
}

sub command {
    my ($chrome, $method, $params, $session) = @_;
    my $id = ++$chrome->{id};
    my $request = $json->encode({
        id => $id, method => $method, params => $params // {},
        $session ? (sessionId => $session) : (),
    }) . "\0";
    syswrite($chrome->{in}, $request) == length $request or die "write to Chrome: $!\n";
    while (1) {
        my $message = receive($chrome);
        if (($message->{id} // 0) == $id) {
            die "$method: $message->{error}{message}\n" if $message->{error};
            return $message->{result};
        }
        push @{ $chrome->{events} }, $message->{method} if $message->{method};
    }
}

sub wait_for {
    my ($chrome, $event) = @_;
    return if grep { $_ eq $event } @{ $chrome->{events} };
    while (1) {
        return if (receive($chrome)->{method} // '') eq $event;
    }
}

sub capture {
    my ($url, $scheme) = @_;
    my $chrome = start_chrome(tempdir(CLEANUP => 1));
    local $SIG{ALRM} = sub { kill 'KILL', $chrome->{pid}; die "Chrome took too long\n" };
    alarm 60;

    my $target  = command($chrome, 'Target.createTarget', { url => 'about:blank' });
    my $session = command($chrome, 'Target.attachToTarget',
        { targetId => $target->{targetId}, flatten => JSON::PP::true })->{sessionId};
    my $viewport = sub {
        command($chrome, 'Emulation.setDeviceMetricsOverride',
            { width => $WIDTH, height => $_[0], deviceScaleFactor => $SCALE, mobile => JSON::PP::false },
            $session);
    };
    $viewport->(700);
    command($chrome, 'Emulation.setEmulatedMedia',
        { features => [ { name => 'prefers-color-scheme', value => $scheme } ] }, $session);
    command($chrome, 'Page.enable', {}, $session);
    command($chrome, 'Page.navigate', { url => $url }, $session);
    wait_for($chrome, 'Page.loadEventFired');
    # Web fonts first, then a moment for entrance animations.
    command($chrome, 'Runtime.evaluate', {
        expression   => 'document.fonts.ready.then(() => new Promise((done) => setTimeout(done, 150)))',
        awaitPromise => JSON::PP::true,
    }, $session);

    my $metrics = command($chrome, 'Page.getLayoutMetrics', {}, $session);
    my $height  = POSIX::ceil($metrics->{cssContentSize}{height} || 700);
    $height = $MAX_HEIGHT if $height > $MAX_HEIGHT;
    my $shot = command($chrome, 'Page.captureScreenshot', {
        format                => 'png',
        captureBeyondViewport => JSON::PP::true,
        optimizeForSpeed      => JSON::PP::true,
        clip                  => { x => 0, y => 0, width => $WIDTH, height => $height, scale => 1 },
    }, $session);

    eval { command($chrome, 'Browser.close') };
    close $chrome->{in};
    waitpid $chrome->{pid}, 0;
    alarm 0;
    return decode_base64($shot->{data});
}

sub main {
    my ($page, $out, $scheme) = @_;
    die "usage: render.pl PAGE OUTPUT_DIR (light|dark)\n" unless defined $scheme;
    die "$page: no such page\n" unless -f $page;

    my $key  = basename(dirname($page));
    my $name = join('-', $key, (stat $page)[9], -s $page, $scheme) . '.png';
    make_path($out);
    if (!-s "$out/$name") {
        # The pages are published without a doctype or a charset: claude.ai adds them.
        my $copy = dirname($page) . "/_preview-$$.html";
        open my $in, '<:raw', $page or die "$page: $!\n";
        open my $fh, '>:raw', $copy or die "$copy: $!\n";
        local $/;
        print {$fh} '<!DOCTYPE html><meta charset="utf-8">',
            '<meta name="viewport" content="width=device-width">', scalar <$in>;
        close $fh or die "$copy: $!\n";

        (my $path = $copy) =~ s{([^A-Za-z0-9_.~/-])}{sprintf '%%%02X', ord $1}ge;
        my $png = capture("file://$path", $scheme);
        unlink $copy;

        unlink glob "$out/\Q$key\E-*-$scheme.png";
        # Renamed into place: the same page may be drawn twice at once.
        open my $image, '>:raw', "$out/$name.$$" or die "$out/$name: $!\n";
        print {$image} $png;
        close $image or die "$out/$name: $!\n";
        rename "$out/$name.$$", "$out/$name" or die "$out/$name: $!\n";
    }
    my ($width, $height) = png_size("$out/$name");
    print $json->encode({ file => $name, width => $width + 0, height => $height + 0 }), "\n";
}

main(@ARGV);
