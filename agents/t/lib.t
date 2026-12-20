use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::RealBin/../lib";
BEGIN { $ENV{PERL_CARMEL_PATH} = "$FindBin::RealBin/.." }    # agents/, where carmel install ran
use Carmel::Setup;
use Test2::V0;
use AgentTools qw(run run_status json decode_json encode_json);

subtest 'run returns stdout as text' => sub {
  is run($^X, '-CO', '-e', 'print "\x{3053}\x{3093}\x{306b}\x{3061}\x{306f}\n"'), "こんにちは\n", 'UTF-8 output is decoded';
  is run($^X, '-e', 'print STDERR "noise"; print "out"'), 'out', 'stderr is dropped';
  is run($^X, '-e', 'print "partial"; exit 3'), 'partial', 'a failing command still gives what it printed';
  is run('agent-tools-no-such-program'), '', 'a missing program gives nothing';
  is run($^X, '-e', 'print $ARGV[0]', 'a b; rm -rf /'), 'a b; rm -rf /', 'arguments pass through without a shell';
};

subtest 'run_status reports the exit code and stderr' => sub {
  is [run_status($^X, '-CE', '-e', 'print "o"; print STDERR "\x{30a8}\x{30e9}\x{30fc}"; exit 2')], [2, 'o', 'エラー'];
  is [run_status($^X, '-e', '1')], [0, '', ''], 'success';
  is +(run_status('agent-tools-no-such-program'))[0], 127, 'a missing program is 127';
};

subtest 'json parses stdout' => sub {
  is json($^X, '-e', 'print q({"a":[1,"é"]})'), { a => [1, 'é'] }, 'object with non-ASCII text';
  is json($^X, '-e', 'print ""'), undef, 'no output';
  is json($^X, '-e', 'print "not json"'), undef, 'not JSON';
};

subtest 'decode_json and encode_json work on characters' => sub {
  my $v = decode_json('{"title":"縦読み","n":2}');
  is $v, { title => '縦読み', n => 2 };
  is encode_json($v), '{"n":2,"title":"縦読み"}', 'keys are sorted';
};

done_testing;
