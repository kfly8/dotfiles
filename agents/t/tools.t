use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::RealBin/../lib";
BEGIN { $ENV{PERL_CARMEL_PATH} = "$FindBin::RealBin/.." }    # agents/, where carmel install ran
use Carmel::Setup;
use Test2::V0;
use AgentTools qw(run run_status);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $bin = path("$FindBin::RealBin/../bin")->realpath;
my @perl_tools = grep { (path("$bin/$_")->lines({ count => 1 }))[0] =~ /perl/ }
  map { $_->basename } grep { -x $_ && -f $_ } $bin->children;

# Runs a tool with the perl that runs the tests, not the one first on PATH.
sub tool ($name, @args) { run_status($^X, "$bin/$name", @args) }

subtest '--help prints the usage of every Perl tool' => sub {
  for my $name (@perl_tools) {
    my ($code, $out) = tool($name, '--help');
    is $code, 0, "$name exits 0";
    like $out, qr/^summary: \S/m, "$name prints its summary";
    unlike $out, qr/^#/m, "$name strips the comment marks";
  }
};

subtest 'agent-tools lists every tool with its summary' => sub {
  my ($code, $out) = tool('agent-tools');
  is $code, 0;
  for my $name (map { $_->basename } grep { -x $_ && -f $_ } $bin->children) {
    like $out, qr/^\Q$name\E\s+(?!\(no summary line\))\S/m, "$name is listed with a summary";
  }
};

# A throwaway repository with one commit on top of a base commit.
my $repo = tempdir(CLEANUP => 1);
sub git (@args) {
  my ($code, undef, $err) = run_status('git', '-C', $repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', @args);
  die "git @args: $err" if $code;
}
git('init', '-q', '-b', 'main');
path("$repo/notes.txt")->spew_utf8("一行目\n");
path("$repo/old.txt")->spew_utf8("old\n");
git('add', '.');
git('commit', '-q', '-m', 'base');
path("$repo/notes.txt")->append_utf8("二行目\n");
git('rm', '-q', 'old.txt');
path("$repo/new.txt")->spew_utf8("new\n");
git('add', '.');
git('commit', '-q', '-m', 'change');

subtest 'diff-brief summarizes a diff per file' => sub {
  chdir $repo or die $!;
  my ($code, $out) = tool('diff-brief', 'HEAD~1..HEAD');
  is $code, 0;
  like $out, qr/^M notes\.txt \(\+1 -0\)$/m, 'modified file with its line counts';
  like $out, qr/^A new\.txt \(\+1 -0\)$/m, 'added file';
  like $out, qr/^D old\.txt \(\+0 -1\)$/m, 'deleted file';
  unlike $out, qr/二行目/, 'hunk bodies are not printed';
  my ($bad) = tool('diff-brief', 'no-such-ref..HEAD');
  isnt $bad, 0, 'a bad range fails';
};

subtest 'change-impact says when no JS/TS symbol is touched' => sub {
  chdir $repo or die $!;
  my ($code, $out) = tool('change-impact', 'HEAD~1', 'HEAD');
  is $code, 0;
  like $out, qr/^# Change impact \(\w{8}\.\.\w{8}\)$/m, 'header names the range';
  like $out, qr/no top-level JS\/TS symbol touched/, 'text files only';
};

subtest 'rg-brief counts matches per file and keeps a few lines' => sub {
  my $dir = tempdir(CLEANUP => 1);
  path("$dir/a.txt")->spew_utf8(join '', map { "match $_\n" } 1 .. 5);
  path("$dir/b.txt")->spew_utf8("nothing\n");
  my ($code, $out) = tool('rg-brief', 'match', $dir);
  is $code, 0;
  like $out, qr/a\.txt.*5/, 'the file and its count';
  is scalar(() = $out =~ /match \d/g), 3, 'three lines by default';
  unlike $out, qr/b\.txt/, 'files without matches are left out';
};

done_testing;
