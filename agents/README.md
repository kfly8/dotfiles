# agents

Shared instructions (`AGENTS.md`), skills and tools for Claude Code and Codex. `~/.agents` links here.

## Tools (`bin/`)

`agent-tools` lists them; `<tool> --help` shows how to use one. The Perl tools need Perl 5.44; where `mise.toml` selects an older one, they start again with the 5.44 of mise. The modules in `cpanfile` (versions pinned in `cpanfile.snapshot`) are installed into `local/` with [Caravan](https://github.com/miyagawa/caravan). Run this once, and again after changing `cpanfile.snapshot` or upgrading Perl:

```sh
cd agents && mise exec perl@5.44 -- caravan install --frozen --local
```

After upgrading Perl, run `caravan test-deps -j 1` the same way. It runs the tests of these modules.

To change the modules, edit `cpanfile` and run it without `--frozen`. `caravan update` takes newer versions, at least three days old. Commit `cpanfile.snapshot` and `cpanfile.snapshot.sha256`.

A tool starts with `use FindBin; use lib "$FindBin::RealBin/../lib"; use agents qw(run help_and_exit);`. `lib/agents.pm` turns on the `use v5.44` pragmas, `utf8` and UTF-8 I/O, finds the modules in `local/`, and passes the names on to the shared helpers in `lib/AgentTools.pm`. After changing a tool or the helpers, run the tests:

```sh
prove agents/t
```
