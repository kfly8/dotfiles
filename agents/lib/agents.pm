package agents;
# The common header of the tools in bin/ and the tests in t/, as one line:
#
#   use FindBin;
#   use lib "$FindBin::RealBin/../lib";
#   use agents qw(run help_and_exit);   # names are passed on to AgentTools
#
# It turns on what `use v5.44` turns on (strict, warnings, the 5.44 feature
# and builtin bundles), plus `use utf8` and UTF-8 on STDIN/STDOUT/STDERR and
# new file handles. It also points Carmel at agents/ and loads the CPAN
# modules `carmel install` put there, so a missing install stops the tool here.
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

  $ENV{PERL_CARMEL_PATH} = $root;     # agents/, where carmel install ran
  require Carmel::Setup;
  Carmel::Setup->import;

  return unless @names;
  require AgentTools;
  Exporter::export("AgentTools", scalar caller, @names);
}

1;
