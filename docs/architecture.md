# Architecture

Two launchers run coding agents in [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/)
(`sbx`), each a small Linux VM:

| Launcher | Agent | Model | Config folder |
|---|---|---|---|
| `claude-sbx` | Claude Code | Anthropic | `claude-sbx/` |
| `opencode-sbx` | OpenCode | Qwen4 on the homelab | `opencode-sbx/` |

Related: [bootstrap sequences](bootstrap.md) · [gap analysis](gap-analysis.md).

## The pieces

```mermaid
flowchart TB
  subgraph mac["Mac host"]
    launch["claude-sbx and opencode-sbx"]
    hostcfg["Your Claude config"]
    shared["claude-sbx and opencode-sbx folders"]
    ws["Workspace folder"]
    mcp["MCP servers"]
    mem["claude-mem worker"]
    proxy["sbx proxy: network rules and secrets"]
  end
  subgraph vm["Sandbox VM"]
    agent["Claude Code or OpenCode"]
  end
  subgraph lab["Homelab"]
    caddy["Labs Caddy: inference.lab.daemon.systems"]
    strata["Strata and Qwen4 on legion-ai-205"]
  end
  anthropic["Anthropic API"]

  launch -->|creates and provisions| agent
  hostcfg -->|sync.py| shared
  shared -->|approved changes| hostcfg
  shared -->|mounted read-write| agent
  ws -->|mounted read-write| agent
  agent -->|MCP gateway| mcp
  agent -->|all outbound traffic| proxy
  proxy -->|Claude only| mem
  proxy --> anthropic
  proxy --> caddy
  caddy --> strata
```

## Trust boundaries

| Boundary | Rule |
|---|---|
| Sandbox to host files | Only the workspace and that launcher's config folder are mounted |
| Sandbox to network | Denied unless a `sbx` rule allows it |
| Secrets | The sandbox holds placeholders; the proxy adds real values |
| Config folder to host | Untrusted: nothing is copied back without your approval |
| MCP servers | Run **on the Mac**, outside the sandbox's network rules |

Both launchers refuse a workspace that contains this repo or your host config, or
that sits inside this repo.

## The local model path

```mermaid
flowchart TB
  oc["OpenCode holds a placeholder key"]
  proxy["sbx proxy swaps in the real key"]
  caddy["Labs Caddy checks the source address"]
  fw["nftables on LXC 205"]
  strata["Strata checks the API key"]

  oc -->|HTTPS| proxy
  proxy -->|HTTPS| caddy
  caddy -->|HTTP| fw
  fw --> strata
```

- **HTTPS is required.** In testing, the proxy didn't swap the key over plain HTTP.
- **The name** is answered by Unbound on `rpi5`, so it works on the home network and VPN.
- **The last hop is plain HTTP** inside VLAN 20.
- **The server side** is in the `homelab-one` repo: `fleet/caddy/Caddyfile.labs`,
  `ansible/roles/strata` and `ansible/inventories/host_vars/rpi5.yml`.

## Where things live

| What | Claude sandbox | OpenCode sandbox |
|---|---|---|
| Settings | `claude-sbx/settings.json` | `opencode-sbx/opencode.json`, `cli.json` |
| Instructions | `claude-sbx/CLAUDE.md` | `opencode-sbx/CLAUDE.md` |
| Skills | `claude-sbx/skills/` | `opencode-sbx/skills/` |
| Plugins | `claude-sbx/plugins/` (installed) | `opencode-sbx/plugin-skills/` (copied) and `plugins/` (OpenCode's own) |
| Sessions | `claude-sbx/projects/` | `opencode-sbx/data/<sandbox name>/` |
| Sync history | `.state/` | `.state/opencode-<id>/` |

The config folders, `.state/` and `config.sh` are ignored by git.
