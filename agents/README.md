# agents

Shared instructions (`AGENTS.md`), skills and tools for Claude Code and Codex. `~/.agents` links here.

## Tools (`bin/`)

`agent-tools` lists them; `<tool> --help` shows how to use one. The Perl tools need Perl 5.44. The modules in `cpanfile` go to `local/<perl version>-<arch>`: a tool installs them (with cpm or cpanm) on its first run under a Perl that does not have them yet, so a Perl upgrade needs no manual step.

Shared helpers are in `lib/AgentTools.pm`. After changing a tool or the helpers, run the tests:

```sh
prove agents/t
```
