package AgentTools::Local;
# Puts the CPAN modules of agents/cpanfile on @INC, installing them first when
# they are missing. XS modules only load in the perl they were built for, so
# each perl version gets its own folder: agents/local/<version>-<archname>.
# The first run after a Perl upgrade installs them (with cpm, or cpanm).
use v5.44;
use Config;
use Fcntl qw(:flock);
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use lib ();

my $root = dirname(dirname(dirname(abs_path(__FILE__))));    # agents/
our $DIR = "$root/local/$Config{version}-$Config{archname}";

sub modules () {
  open my $fh, '<', "$root/cpanfile" or die "$root/cpanfile: $!";
  return map { /^\s*requires\s+['"]([\w:]+)['"]/ ? $1 : () } <$fh>;
}

sub loaded () {
  for my $module (modules()) { eval "require $module; 1" or return 0 }
  return 1;
}

sub install () {
  my $bin = dirname($^X);
  my @cmd = -x "$bin/cpm"   ? ("$bin/cpm", 'install', '--show-build-log-on-failure', '-L', $DIR, '--cpanfile', "$root/cpanfile")
          : -x "$bin/cpanm" ? ("$bin/cpanm", '-q', '-n', '-L', $DIR, '--installdeps', $root)
          : die "agents: neither cpm nor cpanm next to $^X; install one, then rerun\n";
  make_path(dirname($DIR));
  # Two tools started at once must not install into the same folder together.
  open my $lock, '>', "$DIR.lock" or die "$DIR.lock: $!";
  flock $lock, LOCK_EX;
  return if loaded();    # the other one finished meanwhile
  warn "agents: installing CPAN modules for perl $Config{version} into $DIR\n";
  open my $saved, '>&', \*STDOUT;
  open STDOUT, '>&', \*STDERR;    # keep the tool's own stdout clean
  my $status = system @cmd;
  open STDOUT, '>&', $saved;
  die "agents: '@cmd[0, 1]' failed; see the output above\n" if $status;
}

sub import {
  lib->import("$DIR/lib/perl5");
  return if loaded();
  install();
  lib->import("$DIR/lib/perl5");    # lib adds the arch folder only once it exists
  loaded() or die "agents: the modules in $root/cpanfile still do not load after installing\n";
}

1;
