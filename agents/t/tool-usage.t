use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::RealBin/../lib";
BEGIN { $ENV{PERL_CARMEL_PATH} = "$FindBin::RealBin/.." }    # agents/, where carmel install ran
use Carmel::Setup;
use Test2::V0;
use AgentTools qw(run_status encode_json);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/tool-usage")->realpath;

# A throwaway home with one Claude session of a throwaway working directory.
my $home = path(tempdir(CLEANUP => 1))->realpath;
my $dir  = path(tempdir(CLEANUP => 1))->realpath;
(my $key = "$dir") =~ s{[/.]}{-}g;
my @lines;
my $id = 0;
sub record ($name, $input, $output) {
  my $use = 'u' . ++$id;
  push @lines,
    encode_json({ message => { content => [{ type => 'tool_use', id => $use, name => $name, input => $input }] } }),
    encode_json({ message => { content => [{ type => 'tool_result', tool_use_id => $use, content => $output }] } });
}
record('Read', { file_path => "$dir/docs/big.md" }, 'x' x 5000);
record('Bash', { command => 'cat docs/big.md' }, 'x' x 3000);
record('Bash', { command => "sed -n '1,40p' src/a.ts | head -5" }, 'x' x 400);
record('Bash', { command => 'cat src/a.ts > /dev/null' }, 'x' x 100);
record('Bash', { command => 'rg -n foo src' }, 'x' x 900);
record('Bash', { command => "cd $dir && head -20 docs/big.md" }, 'x' x 200);
$home->child(".claude/projects/$key/session.jsonl")->touchpath->spew_utf8(join("\n", @lines) . "\n");

sub usage (@args) {
  local $ENV{HOME} = "$home";
  chdir $dir or die $!;
  return run_status($^X, $tool, @args);
}

subtest '--files ranks the files read whole, not searches' => sub {
  my ($code, $out) = usage('--files');
  is $code, 0;
  like $out, qr/^== claude: 1 sessions, 0\.01M chars of tool output, 0\.01M \(91%\) from files read whole/m;
  like $out, qr{^\s+8k\s+\d+\.\d%\s+3 calls  docs/big\.md$}m, 'Read, cat and head of one file count together, under a path relative to the directory';
  like $out, qr{^\s+0k\s+\d+\.\d%\s+2 calls  src/a\.ts$}m, 'sed and cat of another file; a redirect is not a file';
  unlike $out, qr{/dev/null}, 'a redirect is not a file';
  unlike $out, qr/foo/, 'rg is a search, not a read';
};

subtest 'without --files the ranking is by tool' => sub {
  my ($code, $out) = usage();
  like $out, qr/^\s+\S+M\s+\S+%\s+\d+ calls\s+avg\s+\d+\s+Read$/m;
};

done_testing;
