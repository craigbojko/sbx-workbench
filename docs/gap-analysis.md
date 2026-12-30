# Gap analysis: `claude-sbx` and `opencode-sbx`

As of 30 December 2026. See the [architecture](architecture.md) for how each works.

## Features

| Area | `claude-sbx` | `opencode-sbx` | Gap |
|---|---|---|---|
| Instructions (`CLAUDE.md`) | Synced | Synced | None |
| Skills | Synced | Synced | None |
| Commands | Synced | Synced | Untested: none exist to try |
| Agents | Synced | Not synced | **Formats differ** |
| Hooks | Synced; host settings hooks not copied | None | OpenCode needs its own plugins |
| Plugins | Installed from marketplaces | Skills and output styles copied | **No hooks, agents or MCP from plugins** |
| Settings | Allow-listed keys synced | Own file, not synced | By design |
| Project memory and transcripts | Synced per workspace | Not synced | No equivalent |
| Shared memory (`claude-mem`) | Yes | No | **Needs a solution** |
| Status line | Your script | None | No setting found in OpenCode's docs |
| LSP | `gopls` plugin | `gopls` installed | OpenCode's use of it untested |
| Tools | Node 24, bun, Go, `gopls` | Same, plus Python | None |
| Permissions | Bypassed | All allowed | None |
| MCP gateway | Yes | Yes | None |
| Model | Anthropic | Qwen4, 128k context | See below |
| Sign-in | Sandbox's own Claude login | API key placeholder | None |
| Works offsite | Yes | Home network or VPN only | VPN untested |

## Model

| | Claude | Qwen4 on Strata |
|---|---|---|
| Context | Up to 1M | 128k |
| Cost | Paid | Own hardware |
| Code leaves your network | Yes | Model requests don't |
| Availability | Hosted | One GPU, shared with Hermes and Multica |
| Coding quality | Strong | Only small tasks tried |

## Security

| Item | Applies to | Risk |
|---|---|---|
| Sandboxes share one config folder | Both | One agent can change what another loads |
| Sandboxes can read each other's sessions | Both | Sensitive text crosses projects |
| `opencode.json` and `plugins/` persist across sandboxes | OpenCode | A planted setting or plugin runs in every later sandbox |
| Default network allow list comes from the `sbx` kit | Both | OpenCode's kit allows 29 entries, including other providers |
| MCP tools run on the host | Both | Outside the sandbox's network rules |
| `claude-mem` routes reach all projects' memory | Claude | Contents aren't limited |

OpenCode is configured to offer only the local model, but an agent can edit that
setting, and the network rules don't enforce it.

## Suggested next steps

| Priority | Work | Why |
|---|---|---|
| 1 | Rebuild `opencode.json` from a known base at each run | Closes the planted-setting risk for settings |
| 2 | Deny the other providers' hosts per OpenCode sandbox | Enforces local-only |
| 3 | Test a real repository task | Quality on real code is unknown |
| 4 | Choose a memory solution for both | Largest day-to-day gap |
| 5 | Test sessions after removing a sandbox, and the VPN | Claimed, not proven |
| 6 | Convert agents, if you start writing them | None exist today |
