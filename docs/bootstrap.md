# Bootstrap sequences

What happens when you set up a sandbox. See also the [architecture](architecture.md).

## Once per machine: `init.sh`

```mermaid
sequenceDiagram
  actor You
  participant Init as init.sh
  participant Sbx as sbx
  participant LXC as legion-ai-205
  You->>Init: ./init.sh --apply --all
  Init->>Init: check sbx, docker mcp, python3
  Init->>Init: add bin/ to PATH
  Init->>Sbx: register the MCP servers
  Init->>Init: claude-mem token (--memory)
  opt --inference, and no key stored
    Init->>LXC: read Strata's API key over SSH
    Init->>Sbx: store it for inference.lab.daemon.systems
  end
```

Without `--apply` it only reports.

## `claude-sbx`

```mermaid
sequenceDiagram
  actor You
  participant L as claude-sbx
  participant Host as Host Claude config
  participant Shared as claude-sbx/
  participant Sbx as sbx
  participant VM as Sandbox
  You->>L: claude-sbx ~/code/project
  L->>L: refuse unsafe workspaces
  L->>Shared: sync.py --pull (host changes only)
  Host-->>Shared: CLAUDE.md, skills, agents, settings, memory
  L->>Shared: copy the status line script
  opt sandbox doesn't exist
    L->>Sbx: create claude (workspace, claude-sbx/)
  end
  opt claude-mem set up
    L->>Sbx: allow listed worker routes
    L->>VM: write claude-mem settings
  end
  L->>VM: provision.sh
  VM->>VM: install Node, Go, gopls, bun
  VM->>Shared: link ~/.claude
  VM->>Shared: merge kit hooks, bypass permissions
  VM->>VM: install enabled plugins from marketplaces
  alt -a or claude arguments
    L->>Sbx: run (attach)
  else
    L-->>You: ready
  end
```

## `opencode-sbx`

```mermaid
sequenceDiagram
  actor You
  participant L as opencode-sbx
  participant Host as Host Claude config
  participant Shared as opencode-sbx/
  participant Sbx as sbx
  participant VM as Sandbox
  participant LLM as inference.lab
  You->>L: opencode-sbx ~/code/project
  L->>Sbx: is an API key stored?
  L->>L: refuse unsafe workspaces
  L->>Shared: sync.py --pull
  Host-->>Shared: CLAUDE.md, skills, commands
  opt sandbox doesn't exist
    L->>Sbx: create opencode (workspace, opencode-sbx/)
  end
  L->>Sbx: allow inference.lab.daemon.systems:443
  L->>VM: provision-opencode.sh
  VM->>VM: install Node 24, bun, Go, gopls, Python
  VM->>Shared: link settings, skills, commands, agents, plugins
  VM->>Shared: move sessions to data/name
  L->>Host: plugin-bundle.py reads enabled plugins
  L->>VM: tar of plugin skills and output styles
  VM->>Shared: replace plugin-skills/
  L->>VM: read shared and kit opencode.json
  L->>L: opencode-config.py merges them
  L->>VM: write opencode.json
  L->>VM: stop the OpenCode service
  VM->>LLM: GET /v1/models with the placeholder
  alt not 200
    L-->>You: stop, with the likely cause
  else
    L-->>You: ready, or attach with -a
  end
```

## Every model request (OpenCode)

```mermaid
sequenceDiagram
  participant OC as OpenCode
  participant P as sbx proxy
  participant C as Labs Caddy
  participant S as Strata
  OC->>P: HTTPS, Bearer placeholder
  P->>C: HTTPS, Bearer real key
  alt source not on the allow list
    C-->>OC: 403
  else
    C->>S: HTTP
    opt model unloaded after 15 idle minutes
      S->>S: load the model, about 20 s
    end
    S-->>OC: streamed reply
  end
```

## Syncing config back

```mermaid
sequenceDiagram
  actor You
  participant S as sync.py
  participant Shared as Sandbox folder
  participant Host as Host config
  You->>S: claude-sbx sync --apply (or opencode-sbx)
  S->>Shared: read, never following symlinks
  S->>Host: read
  S->>S: compare both with the last sync
  S->>You: each change or conflict, with a diff on request
  You->>S: yes, no, or which side wins
  S->>Host: back up, then write approved items
```

## Opening without the launcher

`sbx run --name <sandbox>` and the `sbx` TUI attach without setup. Run the launcher
again after changing plugins, settings or these scripts.
