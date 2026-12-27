use FindBin;
use lib "$FindBin::RealBin/../lib";
use agents qw(run_status);
use Test2::V0;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/herdr-mod")->realpath;
my $tmp  = path(abs_path(tempdir(CLEANUP => 1)));
my $home = $tmp->child('home');
$home->child('mods')->mkpath;

# A herdr-app which fails the check of a folder holding "broken", and reports
# the errors written to the errors file.
my $fake = $tmp->child('bin/herdr-app');
$fake->parent->mkpath;
$fake->spew_utf8(<<~'SH');
  #!/bin/sh
  case "$1" in
    check) test ! -e "$2/broken" || { echo "bad syntax"; exit 1; } ;;
    status) printf '{"errors":[%s]}' "$(cat "$FAKE_ERRORS" 2>/dev/null)" ;;
    shot) : > "$2" ;;
  esac
  SH
$fake->chmod(0755);
local $ENV{PATH}           = "${\ $fake->parent}:$ENV{PATH}";
local $ENV{HERDR_APP_HOME} = "$home";
local $ENV{FAKE_ERRORS}    = $tmp->child('errors') . '';

sub mod ($dir) {
  $dir->mkpath;
  $dir->child('mod.json')->spew_utf8('{}');
  return $dir;
}

sub herdr_mod (@args) { run_status($^X, "$tool", '--wait', 0, @args) }

my $mod   = mod($tmp->child('repo/one'));
my $entry = $home->child('mods/one');

subtest 'a new folder is linked and shot' => sub {
  my $shot = $tmp->child('a.png');
  my ($code, $out) = herdr_mod("$mod", '--shot', "$shot");
  is $code, 0;
  is readlink("$entry"), "$mod", 'linked';
  like $out, qr/^errors: none$/m;
  ok $shot->exists, 'the window is saved';
};

subtest 'a linked mod is found by its name' => sub {
  my ($code, $out) = herdr_mod('one', '--no-shot');
  is $code, 0;
  like $out, qr/^linked: one$/m, 'the link is made again';
  is readlink("$entry"), "$mod";
  unlike $out, qr/^shot:/m;
};

subtest 'a mod in the app home is only checked' => sub {
  mod($home->child('mods/own'));
  my ($code, $out) = herdr_mod('own', '--no-shot');
  is $code, 0;
  unlike $out, qr/linked/;
};

subtest 'a link to another folder is left alone' => sub {
  my $other = mod($tmp->child('elsewhere/one'));
  my ($code, undef, $err) = herdr_mod("$other", '--no-shot');
  isnt $code, 0;
  like $err, qr/points to/;
  is readlink("$entry"), "$mod";
};

subtest 'a failed check changes no link' => sub {
  my $good = mod($tmp->child('repo/two'));
  my $bad  = mod($tmp->child('repo/three'));
  $bad->child('broken')->touch;
  my ($code, undef, $err) = herdr_mod("$good", "$bad", '--no-shot');
  isnt $code, 0;
  like $err, qr/check failed: three\nbad syntax/;
  ok !-e $home->child('mods/two'), 'the mod before it is not linked';
};

subtest 'the errors of the app fail the run' => sub {
  $tmp->child('errors')->spew_utf8('"one: boom"');
  my ($code, $out) = herdr_mod('one', '--no-shot');
  is $code, 1;
  like $out, qr/^  one: boom$/m;
};

done_testing;
