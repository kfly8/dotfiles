use FindBin;
use lib "$FindBin::RealBin/../lib";
use agents qw(run_status encode_json);
use Test2::V0;
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/ci-wait")->realpath;
my $sha = 'a' x 40;

# A gh that answers from files. The list of runs moves to the next one at each
# call, and stays on the last: runs.1.json, runs.2.json...
my $dir = path(tempdir(CLEANUP => 1))->realpath;
my $gh = $dir->child('bin/gh');
$gh->touchpath->spew_utf8(<<~'SH');
  #!/bin/sh
  cd "$FAKE_GH" || exit 1
  case "$2" in
    */commits/main) echo "{\"sha\":\"$FAKE_SHA\"}" ;;
    */actions/runs\?*)
      n=$(( $(cat calls 2>/dev/null || echo 0) + 1 )); echo $n > calls
      while [ ! -e "runs.$n.json" ] && [ $n -gt 1 ]; do n=$((n - 1)); done
      cat "runs.$n.json" ;;
    */jobs\?*) id=${2%/jobs*}; cat "jobs.${id##*/}.json" ;;
    *) exit 1 ;;
  esac
  SH
$gh->chmod(0755);

sub workflow ($id, $name, $status, $conclusion = undef) {
  return { id => $id, name => $name, event => 'push', status => $status, conclusion => $conclusion };
}

# Each list is what GitHub answers to one more poll.
sub ci_wait ($polls, $jobs, @args) {
  my $home = path(tempdir(CLEANUP => 1));
  while (my ($i, $runs) = each @$polls) {
    $home->child('runs.' . ($i + 1) . '.json')->spew_utf8(encode_json({ workflow_runs => $runs }));
  }
  for my $id (keys %$jobs) {
    my @jobs = map { { name => $_, status => 'completed', conclusion => $jobs->{$id}{$_} } } keys $jobs->{$id}->%*;
    $home->child("jobs.$id.json")->spew_utf8(encode_json({ jobs => \@jobs }));
  }
  local $ENV{PATH} = $gh->parent . ":$ENV{PATH}";
  local $ENV{FAKE_GH} = "$home";
  local $ENV{FAKE_SHA} = $sha;
  return run_status($^X, $tool, 'main', '-R', 'o/r', '--interval', 0, @args);
}

subtest 'waits for the runs to exist, then to finish' => sub {
  my ($code, $out) = ci_wait(
    [[], [workflow(1, 'test', 'queued')], [workflow(1, 'test', 'in_progress'), workflow(2, 'site', 'completed', 'success')],
      [workflow(1, 'test', 'completed', 'success'), workflow(2, 'site', 'completed', 'success')]],
    { 1 => { 'Perl 5.44' => 'success', 'Perl 5.36' => 'success' }, 2 => { build => 'success', deploy => 'skipped' } },
  );
  is $code, 0;
  is $out, <<~'OUT';
    success  site (push)  success: build; skipped: deploy
    success  test (push)  success: Perl 5.36, Perl 5.44
    o/r@aaaaaaa: all 2 runs passed
    OUT
};

subtest 'a failure lists the failed jobs first, and how to read them' => sub {
  my ($code, $out) = ci_wait(
    [[workflow(7, 'test', 'completed', 'failure')]],
    { 7 => { lint => 'success', unit => 'failure' } },
  );
  is $code, 1;
  is $out, <<~'OUT';
    failure  test (push)  failure: unit; success: lint
      ci-failures --run 7 -R o/r
    o/r@aaaaaaa: 1 of 1 runs failed
    OUT
};

subtest 'gives up' => sub {
  my ($code, $out) = ci_wait([[]], {}, '--appear', -1);
  is $code, 2, 'no run';
  like $out, qr/^o\/r\@aaaaaaa: no run/;
  ($code, $out) = ci_wait([[workflow(1, 'test', 'in_progress')]], { 1 => {} }, '--timeout', -1);
  is $code, 2, 'a run that does not finish';
  like $out, qr/^in_progress  test \(push\)/m;
  like $out, qr/timed out after -1 min, nothing failed so far$/m;
};

done_testing;
