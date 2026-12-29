#!/usr/bin/env bash
# Runs inside the sandbox (piped by claude-sbx). Idempotent.
# Points ~/.claude at the shared sandbox config and installs what it needs.
set -euo pipefail

say() { echo "claude-sbx: $*" >&2; }

if ! command -v node >/dev/null || ! command -v npm >/dev/null || ! command -v gopls >/dev/null; then
  say "installing node, go and gopls (first launch, takes a while)"
  # First boot runs its own apt-get; wait for it to release the lock.
  for i in $(seq 1 30); do
    sudo apt-get update -qq 2>/dev/null && break
    sleep 5
  done
  sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 \
    install -y -qq nodejs npm golang-go gopls >/dev/null
fi

# ~/.claude.json stays local to the sandbox (it holds the MCP gateway entry).
local_dir=$HOME/.sbx
mkdir -p "$local_dir"
if [[ ! -L $HOME/.claude ]]; then
  # Keep the kit's own files, then swap in the shared directory.
  cp "$HOME/.claude/settings.json" "$local_dir/kit-settings.json"
  cp "$HOME/.claude/CLAUDE.md" "$local_dir/kit-guidance.md" 2>/dev/null || true
  # Proxy placeholders only; the real token never enters the sandbox.
  if grep -q proxy-managed "$HOME/.claude/.credentials.json" 2>/dev/null; then
    cp "$HOME/.claude/.credentials.json" "$SHARED/.credentials.json"
  fi
  mv "$HOME/.claude" "$local_dir/claude.orig"
  ln -s "$SHARED" "$HOME/.claude"
fi

MEM=${MEM:-0} python3 - <<'PY'
import json, os

home = os.path.expanduser("~")
path = home + "/.claude/settings.json"
kit = json.load(open(home + "/.sbx/kit-settings.json"))
box = json.load(open(path)) if os.path.exists(path) else {}

hooks = box.setdefault("hooks", {})
for event, entries in kit.get("hooks", {}).items():
    have = hooks.setdefault(event, [])
    have.extend(e for e in entries if e not in have)
if os.path.exists(home + "/.claude/statusline.sh"):
    # The host's status line, still reporting to sbx through the kit's hook.
    box["statusLine"] = {"type": "command", "command":
        'input=$(cat); printf %s "$input" | /usr/local/bin/sbx-claude-hook claude-status '
        '>/dev/null 2>&1; printf %s "$input" | bash ~/.claude/statusline.sh'}
else:
    box.setdefault("statusLine", kit.get("statusLine"))
box.setdefault("permissions", {})["defaultMode"] = "bypassPermissions"
for key in ("bypassPermissionsModeAccepted", "skipDangerousModePermissionPrompt"):
    box[key] = True
plugins = box.setdefault("enabledPlugins", {})
# claude-mem only when wired to the host worker, else it starts a separate memory.
plugins["claude-mem@thedotmack"] = os.environ["MEM"] == "1"
for name in plugins:
    if name.split("@")[0] == "voicemode":  # no audio device in the sandbox
        plugins[name] = False
json.dump(box, open(path, "w"), indent=2)

md = home + "/.claude/CLAUDE.md"
line = "@" + home + "/.sbx/kit-guidance.md"
text = open(md).read() if os.path.exists(md) else ""
if line not in text and os.path.exists(home + "/.sbx/kit-guidance.md"):
    open(md, "a").write("\n" + line + "\n")
PY

# claude-mem: hooks run under bun, the MCP server under node. Node before 24
# ignores NODE_USE_ENV_PROXY, so it can't reach the host through the sbx proxy.
if [[ ${MEM:-0} == 1 ]]; then
  command -v bun >/dev/null && [[ $(node -p 'process.versions.node.split(".")[0]') -ge 24 ]] || say "installing bun and node 24"
  command -v bun >/dev/null || sudo npm install -g --silent bun >/dev/null
  if [[ $(node -p 'process.versions.node.split(".")[0]') -lt 24 ]]; then
    sudo npm install -g --prefix /usr/local/share/npm-global --allow-scripts=node node@24 >/dev/null
    hash -r
  fi
fi

# Install enabled plugins as Linux builds from their marketplaces.
python3 - <<'PY'
import json, os, subprocess

cfg = os.path.expanduser("~/.claude")
def load(p, default):
    return json.load(open(p)) if os.path.exists(p) else default

settings = load(cfg + "/settings.json", {})
wanted = [n for n, on in settings.get("enabledPlugins", {}).items() if on]
markets = {"claude-plugins-official": "anthropics/claude-plugins-official"}
markets.update(json.loads(os.environ.get("MARKETS") or "{}"))
for name, m in settings.get("extraKnownMarketplaces", {}).items():
    src = m.get("source", {})
    markets[name] = src.get("repo") or src.get("url")

def run(*args):
    r = subprocess.run(["claude", "plugin", *args], capture_output=True, text=True)
    if r.returncode:
        print("claude-sbx: plugin %s failed: %s" % (" ".join(args), (r.stderr or r.stdout).strip()[-300:]))

known = load(cfg + "/plugins/known_marketplaces.json", {})
installed = load(cfg + "/plugins/installed_plugins.json", {}).get("plugins", {})
for plugin in wanted:
    market = plugin.split("@")[-1]
    if plugin in installed:
        continue
    print("claude-sbx: installing plugin " + plugin, flush=True)
    if market not in known and markets.get(market):
        run("marketplace", "add", markets[market])
        known[market] = True
    run("install", plugin)
PY

# claude-mem's hooks call a `claude-mem` launcher that one of its own
# SessionStart hooks installs, too late for the first session. Install it now.
if [[ ${MEM:-0} == 1 ]] && [[ ! -x $HOME/.local/bin/claude-mem ]]; then
  root=$(ls -d "$HOME"/.claude/plugins/cache/thedotmack/claude-mem/*/ 2>/dev/null | sort -V | tail -1)
  if [[ -n $root ]]; then
    CLAUDE_PLUGIN_ROOT=${root%/} node "${root}scripts/ensure-launcher.cjs" </dev/null >/dev/null ||
      echo "claude-sbx: claude-mem launcher install failed" >&2
  fi
fi

say "setup complete"
