use FindBin;
use lib "$FindBin::RealBin/../lib";
use agents qw(run_status encode_json);
use Test2::V0;
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/pr-wait")->realpath;

# A gh that answers from files. `pr checks` moves to the next file at each call and
# stays on the last: checks.1.json, checks.2.json... `event listen` does what
# FAKE_LISTEN says: event, quiet (ends at its timeout), or broken (an error).
my $dir = path(tempdir(CLEANUP => 1))->realpath;
my $gh = $dir->child('bin/gh');
$gh->touchpath->spew_utf8(<<~'SH');
  #!/bin/sh
  cd "$FAKE_GH" || exit 1
  case "$1 $2" in
    "pr view") echo '{"number":7,"title":"t","state":"OPEN","isDraft":false,"headRefOid":"aaaaaaaaaaaa","headRefName":"b","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN"}' ;;
    "pr checks")
      n=$(( $(cat calls 2>/dev/null || echo 0) + 1 )); echo $n > calls
      while [ ! -e "checks.$n.json" ] && [ $n -gt 1 ]; do n=$((n - 1)); done
      cat "checks.$n.json" ;;
    "event listen")
      echo listen >> listens
      case "$FAKE_LISTEN" in
        broken) echo "error: not enabled for event subscriptions" >&2; exit 1 ;;
        quiet) echo "Listening for events." >&2; sleep 1; echo "Timed out waiting for events." >&2; exit 8 ;;
        *) echo "Listening for events." >&2; echo com.github.pull_request.check_suite.status.changed.v1 ;;
      esac ;;
    "api repos/o/r/pulls/7/reviews"*|"api --paginate") echo '[]' ;;
    *) echo '[]' ;;
  esac
  SH
$gh->chmod(0755);

sub ci_check ($bucket) { { name => 'test', bucket => $bucket } }

# Each list is what `gh pr checks` answers to one more read.
sub pr_wait ($listen, $reads, @args) {
  my $home = path(tempdir(CLEANUP => 1));
  while (my ($i, $checks) = each @$reads) {
    $home->child('checks.' . ($i + 1) . '.json')->spew_utf8(encode_json($checks));
  }
  local $ENV{PATH} = $gh->parent . ":$ENV{PATH}";
  local $ENV{FAKE_GH} = "$home";
  local $ENV{FAKE_LISTEN} = $listen;
  my ($code, $out, $err) = run_status($^X, $tool, '7', '-R', 'o/r', '--interval', 0, @args);
  my $listens = $home->child('listens');
  my @listens = $listens->exists ? $listens->lines : ();
  return ($code, $out, $err, scalar @listens);
}

subtest 'reads the PR again after each event, until the checks are done' => sub {
  my ($code, $out, $err, $listens) = pr_wait('event',
    [[], [ci_check('pending')], [ci_check('pass')]], '--heartbeat', 5);
  is $code, 0;
  like $out, qr/^  CI: pass=1$/m;
  is $listens, 3, 'listened until the first read that finds the checks done';
  unlike $err, qr/not available/;
};

subtest 'wakes up at the heartbeat without an event' => sub {
  my ($code, undef, undef, $listens) = pr_wait('quiet',
    [[ci_check('pending')], [ci_check('fail')]], '--heartbeat', 1);
  is $code, 0, 'a failed check is also done';
  is $listens, 2;
};

subtest 'polls when events are not available' => sub {
  my ($code, $out, $err, $listens) = pr_wait('broken',
    [[ci_check('pending')], [ci_check('pass')]]);
  is $code, 0;
  like $out, qr/^  CI: pass=1$/m;
  like $err, qr/gh event listen is not available \(error: not enabled/;
  is $listens, 1, 'it did not try again';
};

subtest '--no-events never listens' => sub {
  my ($code, undef, undef, $listens) = pr_wait('event', [[ci_check('pending')], [ci_check('pass')]], '--no-events');
  is $code, 0;
  is $listens, 0;
};

subtest 'gives up' => sub {
  my ($code, $out) = pr_wait('event', [[ci_check('pending')]], '--timeout', -1);
  is $code, 1;
  like $out, qr/^pr-wait: timed out after -1 min$/m;
  ($code, $out) = pr_wait('broken', [[ci_check('pending')]], '--timeout', -1);
  is $code, 1, 'also without events';
};

done_testing;
