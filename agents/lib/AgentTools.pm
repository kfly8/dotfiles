package AgentTools;
# Helpers shared by the tools in bin/: run a command without a shell, read its
# output as text or JSON, and print a tool's help from its header comments.
use v5.44;
use utf8;
use Encode qw(decode);
use Exporter qw(import);
use IPC::Run3 qw(run3);
use Cpanel::JSON::XS ();

our @EXPORT_OK = qw(run run_status json decode_json encode_json help_and_exit);

my $JSON = Cpanel::JSON::XS->new->utf8->canonical;

# Runs @cmd (no shell) and returns [exit code, stdout bytes, stderr bytes].
# A missing program counts as exit code 127, like a shell would report it.
sub _capture (@cmd) {
  my ($out, $err) = ('', '');
  my $ok = eval { run3 \@cmd, \undef, \$out, \$err, { return_if_system_error => 1 }; 1 };
  return [127, '', $@ // ''] unless $ok;
  return [$? == -1 ? 127 : $? >> 8, $out, $err];
}

# Stdout of @cmd as text. Stderr is dropped and a failure gives what was printed,
# so a caller that only needs "something or nothing" can ignore errors.
sub run (@cmd) { decode('UTF-8', _capture(@cmd)->[1]) }

# (exit code, stdout text, stderr text) of @cmd, for callers that check failure.
sub run_status (@cmd) {
  my ($code, $out, $err) = _capture(@cmd)->@*;
  return ($code, decode('UTF-8', $out), decode('UTF-8', $err));
}

# Stdout of @cmd parsed as JSON; undef when it printed nothing or not JSON.
sub json (@cmd) {
  my $out = _capture(@cmd)->[1];
  return undef unless $out =~ /\S/;
  return eval { $JSON->decode($out) };
}

# JSON text (characters, not bytes) to a Perl value, and back.
sub decode_json ($text) { $JSON->decode(Encode::encode('UTF-8', $text)) }
sub encode_json ($value) { decode('UTF-8', $JSON->encode($value)) }

# Prints the leading comment block of the running tool (without the shebang)
# and exits. Every tool documents its usage there.
sub help_and_exit ($path = $0) {
  open my $self, '<:encoding(UTF-8)', $path or die "$path: $!";
  while (<$self>) { last unless /^#/; next if /^#!/; s/^# ?//; print }
  exit 0;
}

1;
