package agents;
# The common header of the tools in bin/ and the tests in t/, as one line:
#
#   use FindBin;
#   use lib "$FindBin::RealBin/../lib";
#   use agents qw(run help_and_exit);   # names are passed on to AgentTools
#
# It turns on what `use v5.44` turns on (strict, warnings, the 5.44 feature
# and builtin bundles), plus `use utf8` and UTF-8 on STDIN/STDOUT/STDERR and
# new file handles. It also adds local/, where Caravan has installed the CPAN
# modules, and stops the tool here when that is missing.
#
# A directory can select an older perl (mise.toml). The tool then starts again
# with the 5.44 that mise has, so it works wherever it is called from.
BEGIN {
  if ($] < 5.044 && $0 ne '-e' && !$ENV{AGENTS_PERL_RESTARTED}) {
    chomp(my $dir = `mise where perl\@5.44 2>/dev/null` // '');
    my ($perl) = grep { -x } glob "$dir/bin/perl $dir/*/bin/perl";
    if ($dir && $perl) {
      local $ENV{AGENTS_PERL_RESTARTED} = 1;
      exec { $perl } $perl, $0, @ARGV;
    }
  }
  delete $ENV{AGENTS_PERL_RESTARTED};
}
use v5.44;
use File::Basename ();
use File::Spec ();

my $root = File::Spec->rel2abs(File::Basename::dirname(__FILE__) . '/..');

sub import ($class, @names) {
  # These pragmas act on the scope being compiled, which is the caller's.
  require strict; require warnings; require feature; require builtin; require utf8;
  strict->import;
  warnings->import;
  feature->unimport(':all');
  feature->import(':5.44');
  builtin->import(':5.44');
  utf8->import;
  require "open.pm";
  "open"->import(qw(:std :encoding(UTF-8)));

  -d "$root/local/lib/perl5" or die "The CPAN modules of the agent tools are missing, see $root/README.md\n";
  require lib;
  lib->import("$root/local/lib/perl5");

  return unless @names;
  require AgentTools;
  Exporter::export("AgentTools", scalar caller, @names);
}

1;
