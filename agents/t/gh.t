use FindBin;
use lib "$FindBin::RealBin/../lib";
use agents qw(run_status);
use Test2::V0;
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/gh")->realpath;

# The real gh: echoes its arguments and stdin, writes to stderr what $FAKE_STDERR holds.
my $dir = path(tempdir(CLEANUP => 1))->realpath;
my $gh = $dir->child('gh');
$gh->spew_utf8(<<~'SH');
  #!/bin/sh
  printf '[%s]' "$@"
  echo
  cat
  printf '%s' "$FAKE_STDERR" >&2
  [ "$FAKE_STATUS" = term ] && kill -TERM $$
  exit "$FAKE_STATUS"
  SH
$gh->chmod(0755);

# The tool is first in PATH, as for the user.
sub gh ($stderr, $status, @args) {
  local $ENV{PATH} = $tool->parent . ":$dir:$ENV{PATH}";
  local $ENV{FAKE_STDERR} = $stderr;
  local $ENV{FAKE_STATUS} = $status;
  return run_status($tool, @args);
}

my $hint = <<~'HINT';
  hint: if you need to wait for this pull request to be reviewed, merged, or closed before continuing, use this instead of polling:
      gh event listen --resource https://github.com/o/r/pull/1 --event com.github.pull_request.state.changed.v1
    - It prints the first event as a JSON line on stdout and exits; run it again to wait for the next one.
    - See `gh event listen --help` for other event types.
  HINT

subtest 'removes the hint, and nothing else' => sub {
  my ($code, $out, $err) = gh("before\n${hint}after\n    indented\n  - listed\n", 0, 'pr', 'view', 'two words');
  is $code, 0;
  is $out, "[pr][view][two words]\n";
  is $err, "before\nafter\n    indented\n  - listed\n";
};

subtest 'keeps the exit status and the errors' => sub {
  my ($code, undef, $err) = gh("no pull requests found\n", 8, 'pr', 'view');
  is $code, 8;
  is $err, "no pull requests found\n";

  ($code) = gh('', 'term', 'run', 'watch');
  is $code, 143, 'gh stopped by a signal';
};

done_testing;
