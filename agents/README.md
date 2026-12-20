# agents

Shared instructions (`AGENTS.md`), skills and tools for Claude Code and Codex. `~/.agents` links here.

## Tools (`bin/`)

`agent-tools` lists them; `<tool> --help` shows how to use one. The Perl tools need Perl 5.44. The modules in `cpanfile` (versions pinned in `cpanfile.snapshot`) are managed with [Carmel](https://metacpan.org/pod/Carmel), which keeps builds per Perl version. Install them, and again after upgrading Perl:

```sh
cpanm Carmel
cd agents && carmel install
```

Shared helpers are in `lib/AgentTools.pm`. After changing a tool or the helpers, run the tests:

```sh
prove agents/t
```
