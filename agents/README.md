# agents

Shared instructions (`AGENTS.md`), skills and tools for Claude Code and Codex. `~/.agents` links here.

## Tools (`bin/`)

`agent-tools` lists them; `<tool> --help` shows how to use one. The Perl tools need Perl 5.44; where `mise.toml` selects an older one, they start again with the 5.44 of mise. The modules in `cpanfile` (versions pinned in `cpanfile.snapshot`) are managed with [Carmel](https://metacpan.org/pod/Carmel), which keeps builds per Perl version. Install them, and again after upgrading Perl:

```sh
cpanm Carmel
cd agents && carmel install
```

A tool starts with `use FindBin; use lib "$FindBin::RealBin/../lib"; use agents qw(run help_and_exit);`. `lib/agents.pm` turns on the `use v5.44` pragmas, `utf8` and UTF-8 I/O, loads the Carmel-installed modules, and passes the names on to the shared helpers in `lib/AgentTools.pm`. After changing a tool or the helpers, run the tests:

```sh
prove agents/t
```
