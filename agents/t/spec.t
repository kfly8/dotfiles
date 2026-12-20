use v5.44;
use utf8;
use FindBin;
use lib "$FindBin::RealBin/../lib";
BEGIN { $ENV{PERL_CARMEL_PATH} = "$FindBin::RealBin/.." }    # agents/, where carmel install ran
use Carmel::Setup;
use Test2::V0;
use AgentTools qw(run_status);
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

my $tool = path("$FindBin::RealBin/../bin/spec")->realpath;

# A throwaway repository: two features, a retired criterion, a criterion that
# continues on a second line, an open question that names a criterion, tests
# that name criteria, and a test that names one no spec defines.
my $repo = path(tempdir(CLEANUP => 1))->realpath;
sub put ($file, $text) { $repo->child($file)->touchpath->spew_utf8($text) }

put('docs/features/f01-alpha.md', <<~'MD');
  # F01 アルファを使う

  ## 利用場面

  読者が、アルファを使う。

  ## 受け入れ条件

  - **F01-AC1** 読者は、アルファを開ける。
  - **F01-AC2** 削除。(理由)
  - **F01-AC3** 読者は、アルファを閉じられる。
    閉じたあとも、履歴が残る。
  - **F01-AC4** 読者は、アルファを消せる。

  ## 未決事項

  - 消した履歴をいつ捨てるか(F01-AC4)。
  MD
put('docs/features/f02-beta.md', "# F02 ベータ\n\n## 受け入れ条件\n\n- **F02-AC1** ベータが動く。\n");
put('docs/dev/f01-notes.md', "F01-AC3 は設計の節で扱う。\n");
put('src/a.test.ts', "test('F01-AC1: Given a reader, When opening, Then it opens', () => {})\ntest('F01-AC3: Given a reader, When closing, Then history stays', () => {})\n");
put('src/b.test.ts', "// F01-AC3 and F99-AC1\n");

sub spec (@args) {
  chdir $repo or die $!;
  return run_status($^X, $tool, @args);
}

subtest 'without arguments it lists the features with their coverage' => sub {
  my ($code, $out) = spec();
  is $code, 0;
  like $out, qr/^F01\s+アルファを使う\s+3 criteria,\s+2 with a test, 1 retired, 1 open questions$/m;
  like $out, qr/^F02\s+ベータ\s+1 criteria,\s+0 with a test$/m;
  like $out, qr/^2 features, 4 criteria, 2 with a test\./m;
};

subtest 'a feature shows its sections and criteria, not its prose' => sub {
  my ($code, $out) = spec('F01');
  is $code, 0;
  like $out, qr/^\s+3-6\s+利用場面$/m, 'sections with their lines';
  like $out, qr/^\s+F01-AC1\s+読者は、アルファを開ける。\s+\[1 test file\]$/m;
  like $out, qr/^\s+F01-AC3\s+読者は、アルファを閉じられる。 閉じたあとも、履歴が残る。\s+\[2 test files\]$/m, 'a criterion that continues on the next line is one';
  like $out, qr/^\s+F01-AC4\s+.*\[no test\]$/m;
  unlike $out, qr/F01-AC2\s/, 'a retired criterion is not listed';
  like $out, qr/\(2 with a test, 1 retired not listed\)/;
  like $out, qr/^  - 消した履歴をいつ捨てるか/m, 'open questions';
  unlike $out, qr/読者が、アルファを使う/, 'the prose is not printed';
};

subtest 'a criterion shows its text, tests, open question and other docs' => sub {
  my ($code, $out) = spec('F01-AC4');
  like $out, qr/Open question names it/;
  my (undef, $three) = spec('f01-ac3');
  like $three, qr{^F01-AC3  \(docs/features/f01-alpha\.md:11\)$}m, 'file and line';
  like $three, qr{^  src/a\.test\.ts:2  'F01-AC3: Given a reader}m, 'a test with its title';
  like $three, qr{^  src/b\.test\.ts:1  }m, 'a test that names it in a comment';
  like $three, qr{^  docs/dev/f01-notes\.md:1:}m, 'another doc that names it';
};

subtest '--section prints one section; --gaps lists what has no test' => sub {
  my ($code, $out) = spec('F01', '--section', '未決事項');
  is $code, 0;
  like $out, qr/^\d+\t## 未決事項$/m;
  like $out, qr/消した履歴/;
  unlike $out, qr/アルファを開ける/, 'only that section';
  my (undef, $gaps) = spec('--gaps');
  like $gaps, qr/^F01: 1 without a test: AC4$/m;
  like $gaps, qr/^F02: 1 without a test: AC1$/m;
  like $gaps, qr/In tests but defined in no spec: F99-AC1/;
  my (undef, $one) = spec('--gaps', 'F02');
  unlike $one, qr/^F01:/m, 'a feature can be named';
};

subtest '--criteria filters; an unknown feature fails' => sub {
  my ($code, $out) = spec('F01', '--criteria', '閉じ');
  like $out, qr/F01-AC3/;
  unlike $out, qr/F01-AC1\s/, 'only criteria that contain the word';
  my ($bad) = spec('F77');
  isnt $bad, 0;
};

done_testing;
