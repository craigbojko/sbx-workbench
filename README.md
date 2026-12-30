# sbx-workbench

Run Claude Code in [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) (`sbx`)
with your own plugins, skills, settings, memory and MCP servers.

Docs: [architecture](docs/architecture.md) · [bootstrap sequences](docs/bootstrap.md) · [gap analysis](docs/gap-analysis.md)

- [Quick start](#quick-start)
- [Commands](#commands)
- [OpenCode on the local model](#opencode-on-the-local-model)
- [What a sandbox gets](#what-a-sandbox-gets)
- [Config sync](#config-sync)
- [MCP servers](#mcp-servers)
- [claude-mem](#claude-mem)
- [Config folders](#config-folders)
- [Security](#security)
- [Troubleshooting](#troubleshooting)

## Quick start

Needs `sbx` (signed in, with Claude authenticated) and Docker's MCP Toolkit.
`kubectl`, Node and `claude-mem` are only needed for the optional parts.

```bash
./init.sh --all              # dry run: explains each step, changes nothing
./init.sh --apply --all      # set up this machine
```

Open a new terminal, then:

```bash
claude-sbx ~/code/my-project -n my-project   # create and set up
sbx run --name my-project                    # open it (or use the sbx TUI)
```

### init.sh options

| Option | Sets up |
|---|---|
| `--apply` | `PATH` and the Docker MCP gateway |
| `--apply --k8s` | Also read-only Kubernetes (asks before changing the cluster) |
| `--apply --memory` | Also `claude-mem` (adds a token, restarts the worker) |
| `--apply --inference` | Also the local model API key, for `opencode-sbx` |
| `--apply --all` | Everything |

Without `--apply` nothing changes. It's safe to re-run. Secrets aren't copied
between machines: Docker MCP tokens, the kubeconfig and the `claude-mem` token are
set up on each one.

## Commands

```bash
claude-sbx <folder> -n <name>    # create and set up, then exit
claude-sbx -n <name>             # set up an existing sandbox again
claude-sbx -n <name> -a          # set up and open
claude-sbx <folder> -- -c        # open, passing options to claude
claude-sbx sync                  # what differs from the host (dry run)
claude-sbx sync --apply          # approve changes one by one
claude-sbx -h
```

| Option or variable | Effect |
|---|---|
| `-n`, `--name` | Sandbox name (default `cc-<folder>`) |
| `-a`, `--attach` | Open Claude after setup |
| `SBX_MCP=a,b` | MCP servers for a new sandbox |
| `SBX_MEM=0` | Don't connect this run to `claude-mem` |
| `SBX_HOST_CONFIG`, `SBX_CONFIG_DIR` | [Config folders](#config-folders) |

- **Opening through `sbx` or the TUI skips setup.** Run `claude-sbx -n <name>`
  after changing plugins, settings, your status line or these scripts.
- Wait for setup to finish before opening a sandbox.
- A sandbox's folders and MCP list are fixed when it's created. `sbx rm <name>`
  to change them.
- A workspace can't contain this repo or your host config, or sit inside this repo.

## OpenCode on the local model

`opencode-sbx` runs OpenCode in a sandbox against the homelab's model API,
`https://inference.lab.daemon.systems` (Qwen4 on Strata).

```bash
./init.sh --apply --inference        # once: store the API key in sbx
opencode-sbx ~/code/my-project -a    # create, set up and open
```

```bash
opencode-sbx -n <name>              # set up an existing sandbox again
opencode-sbx <folder> -- <args>     # open, passing options to opencode
opencode-sbx sync [--apply]         # reconcile config with the host
```

| Thing | Same as `claude-sbx`? |
|---|---|
| `CLAUDE.md`, skills, commands | Yes, synced from your Claude config, with approval to copy back |
| Plugin skills and output styles | Copied in at each run; other plugin parts (hooks, agents, MCP) aren't |
| Tools | Node 24, bun, Go, `gopls`, Python |
| Permissions, MCP gateway | Yes |
| Sessions | Kept in `opencode-sbx/data/<sandbox name>` |
| Model | The local one only; the key is a placeholder that `sbx`'s proxy swaps |
| Agents, status line, project memory, `claude-mem` | No |

OpenCode sandboxes have their own config folder, `opencode-sbx/`
(`SBX_OC_CONFIG_DIR`), apart from the Claude sandboxes'. It's agent-written, so
treat it as untrusted.

| In `opencode-sbx/` | What |
|---|---|
| `opencode.json`, `cli.json` | Settings; your edits are kept, except the model and permissions |
| `skills/`, `commands/`, `CLAUDE.md` | Synced with your Claude config |
| `agents/`, `plugins/` | OpenCode's own; never copied to the host |
| `plugin-skills/`, `plugin-styles.md` | Rebuilt from your Claude plugins at each run |
| `data/<sandbox name>/` | Sessions |

- You need the home network or VPN.
- The first reply after 15 idle minutes takes about 20 s while the model loads.
- `SBX_LLM_HOST`, `SBX_LLM_MODEL` and `SBX_LLM_CONTEXT` point it elsewhere.

## What a sandbox gets

| Thing | How |
|---|---|
| `~/.claude` | The shared sandbox config folder, read and write |
| Login | The sandbox's own; no real token enters it |
| Plugins | Linux builds, installed from your marketplaces |
| Status line | Copy of your script, if `statusLine` is `<shell> <script>` |
| Tools | Node 24, bun, Go, `gopls` |
| Permissions | Bypassed; the sandbox is the safety layer |

`voicemode` is turned off, as there's no audio device. Host hooks aren't copied.

## Config sync

Sandboxes share one config folder, separate from your own. The first run seeds it.

| Direction | Behaviour |
|---|---|
| Host to sandbox | Applied at each `claude-sbx` run |
| Sandbox to host | Waits for `claude-sbx sync --apply` |
| Both changed | A conflict; you pick a side |

**Synced:** `CLAUDE.md`, `skills/`, `agents/`, `commands/`, `hooks/`, project
memory and transcripts for folders used in a sandbox, and these settings: model,
effort, theme, `env`, enabled plugins, marketplaces and permission rules.

**Never copied back:** `settings.json` hooks, permission mode, status line.
Symlinks are never followed. Overwritten host files are backed up in `.state/`.

After approving a new plugin, run `claude plugin install <name>` on the host.

## MCP servers

`init.sh` registers them with `sbx mcp add`; list them with `sbx mcp ls`.
In the sandbox they all sit behind **one** entry, `mcp-gateway`, so tool names are
`mcp__mcp-gateway__*`.

| Server | What it is |
|---|---|
| `MCP_DOCKER` | `docker mcp gateway run` on the host |
| `kubernetes-ro` | `mcp-server-kubernetes`, read-only tools and account |

The Kubernetes account can't read Secrets, create, change, delete or exec.
Remove it with `kubectl delete -f lib/k8s-readonly.yaml`.

Add another with `sbx mcp add <name> --command <program> --args <a,b>`, then
create a sandbox with `SBX_MCP=MCP_DOCKER,<name>`.

### Google Workspace (Gmail, Drive, Docs, Sheets)

Google's own remote servers, added to `sbx` once per machine. Both launchers can use them.

**In one Google Cloud project:**

1. Enable each API **and** its MCP API: `gmail`, `drive`, `docs`, `sheets`, plus
   `gmailmcp`, `drivemcp`, `docsmcp`, `sheetsmcp` (all `.googleapis.com`).
2. Set up the consent screen with the scopes below. If it's "External", add yourself
   as a test user.
3. Create an OAuth client of type **Desktop app**, with "AI-powered agent" ticked.

**On the Mac**, one secret and one registration per server:

```bash
CLIENT_ID=<client-id>.apps.googleusercontent.com
G=https://www.googleapis.com/auth

add() {  # name, google host, scope
  sbx secret set "mcp:$1:client_secret"     # prompts; do this before `mcp add`
  sbx mcp add "$1" --url "https://$2.googleapis.com/mcp/v1self" \
    --client-id "$CLIENT_ID" \
    --oauth-authorization-server https://accounts.google.com/.well-known/openid-configuration \
    --scope "$G/$3"
}
add gmail   gmailmcp  gmail.readonly
add gdrive  drivemcp  drive.file
add gdocs   docsmcp   drive.file
add gsheets sheetsmcp drive.file
```

- **`--oauth-authorization-server` is needed.** Google answers the first request
  without a sign-in challenge, so `sbx` otherwise reports that no OAuth is required.
- **Warnings** about `resource` and unadvertised scopes are expected.
- **`client_secret is missing`:** check `sbx secret ls | grep mcp:` lists that server.
- **`v1self`** leaves out Gmail's send tools and Drive's sharing tool.
- **`drive.file`** limits the agent to files it created. Editing through Docs and
  Sheets under this scope is untested; reading other files needs `drive.readonly`.

**Attach** them to a sandbox. They aren't on by default:

```bash
SBX_MCP=gmail,gdrive opencode-sbx <folder> -n <name>   # a new sandbox
sbx mcp load gdocs --sandbox <name>                    # an existing one
sbx mcp unload MCP_DOCKER --sandbox <name>
sbx inspect <name> | grep "MCP servers"
```

**Risk:** the gateway makes these calls from the Mac, so sandbox network rules don't
limit them. Email is text written by strangers: don't combine Gmail with sensitive
files and tools that can send data out, such as `MCP_DOCKER`.

## claude-mem

Sandboxes use the host's worker, so there's one memory database. This needs an
ingest token on the host (`./init.sh --apply --memory`).

Each sandbox gets network rules for capture, search, context, save and work-state
routes only (`lib/memory.sh`). Memory is filed by folder name, so start a sandbox
in the project folder to get its history.

## Config folders

| Folder | Default | Override |
|---|---|---|
| Host (your native `.claude`) | `$CLAUDE_CONFIG_DIR`, else `~/.claude-pixelventures`, else `~/.claude` | `SBX_HOST_CONFIG` |
| Sandboxes | `claude-sbx/` in this repo | `SBX_CONFIG_DIR` |

To save a choice for this machine, in `config.sh` (ignored by git):

```bash
./init.sh --apply --config ~/.claude-work --sandbox-config claude-sbx-work
```

Each pair of folders keeps its own sync history.

## Security

The sandbox protects the host's files. These reach beyond it:

- **MCP tools run on the host**, outside sandbox network rules. Docker's
  `mcp-add` tool, if enabled, lets an agent start more servers.
- **`claude-mem` rules limit routes, not contents.** Sandboxes can read memory
  from all projects, and what they record reaches your host sessions.
- **Never approve a `localhost:37701` prompt** in `sbx` without knowing the route.
- **Scripts the host runs from inside a workspace** (a status line, say) can be
  edited by a sandbox on that workspace.
- **The sandbox config folder is untrusted.** Don't point host Claude at it.
- Sandboxes share that folder, so one can affect another.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `command not found: claude-sbx` | Old shell. Open a new terminal |
| `was stopped` after running with `!` | Claude needs a real terminal |
| Duplicate or missing setup in a sandbox | Opened before setup finished. Exit Claude and reopen |
| Memories look old | Nothing newer is stored under that folder name |
| `sandbox exists with other mounts` | Use another `-n`, or `sbx rm <name>` |
| GitHub tools return 401 | Refresh the token: `docker mcp secret set github.personal_access_token` |

## Layout

| Path | Purpose |
|---|---|
| `init.sh` | Machine setup |
| `bin/claude-sbx` | Claude Code launcher |
| `bin/opencode-sbx` | OpenCode launcher |
| `lib/inference.sh` | The local model API's address and key handling |
| `lib/opencode-config.py` | Builds OpenCode's config for the sandbox |
| `lib/provision-opencode.sh` | Setup that runs inside an OpenCode sandbox |
| `lib/plugin-bundle.py` | Plugin skills and output styles for OpenCode |
| `lib/provision.sh` | Setup that runs inside the sandbox |
| `lib/config.sh` | Where the config folders are |
| `lib/sync.py` | Three-way config sync |
| `lib/memory.sh` | `claude-mem` network rules |
| `lib/k8s-readonly.yaml` | Read-only Kubernetes account |
| `claude-sbx*/`, `opencode-sbx*/`, `.state/`, `config.sh` | Local only, ignored by git |

If this folder is file-synced between machines, use git on one at a time or
exclude `.git` from the sync.
