use FindBin;
use lib "$FindBin::RealBin/../lib";
use agents qw(run_status);
use Test2::V0;
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/ci-failures")->realpath;

# A stand-in for gh that prints a prepared job log.
my $dir = path(tempdir(CLEANUP => 1))->realpath;
$dir->child('gh')->spew_utf8(qq{#!/bin/sh\ncat "$dir/log"\n});
$dir->child('gh')->chmod(0755);

sub failures (@log) {
  $dir->child('log')->spew_utf8(join '', map { "2026-12-28T10:00:00.0000000Z $_\n" } @log);
  local $ENV{PATH} = "$dir:$ENV{PATH}";
  my ($code, $out) = run_status($^X, $tool, 'https://github.com/o/r/actions/runs/1/job/2');
  is $code, 0;
  return $out;
}

subtest 'a step that only exits with 1 shows its own output' => sub {
  my $out = failures(
    '##[group]Run npm run build', '##[endgroup]', 'built',
    '##[group]Run npm run format:check', 'shell: bash', '##[endgroup]',
    'Checking formatting...', 'scripts/a.mjs (0ms)', '##[error]Process completed with exit code 1.', 'Post job cleanup.',
  );
  like $out, qr{^scripts/a\.mjs}m, 'the reason is there';
  unlike $out, qr/^built$|shell: bash|cleanup/m, 'other steps and the header of the step are not';
};

subtest 'an annotated error is enough' => sub {
  my $out = failures('##[group]Run tsc', '##[endgroup]', 'noise', '##[error]a.ts(1,1): error TS1: no', '##[error]Process completed with exit code 2.');
  like $out, qr/error TS1/;
  unlike $out, qr/^noise$/m;
};

done_testing;
