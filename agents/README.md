# agents

Shared instructions (`AGENTS.md`), skills and tools for Claude Code and Codex. `~/.agents` links here.

## Tools (`bin/`)

`agent-tools` lists them; `<tool> --help` shows how to use one. The Perl tools need Perl 5.44 and the modules in `cpanfile`:

```sh
cpm install -L agents/local --cpanfile agents/cpanfile
```

Shared helpers are in `lib/AgentTools.pm`. After changing a tool or the helpers, run the tests:

```sh
prove agents/t
```
