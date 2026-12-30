#!/usr/bin/env bash
# Runs inside the sandbox (piped by opencode-sbx). Idempotent.
# Points ~/.claude at the shared sandbox config, keeps sessions there, and installs tools.
set -euo pipefail

say() { echo "opencode-sbx: $*" >&2; }

if ! command -v node >/dev/null || ! command -v npm >/dev/null || ! command -v gopls >/dev/null ||
   ! command -v python3 >/dev/null; then
  say "installing node, go, gopls and python (first launch, takes a while)"
  # First boot runs its own apt-get; wait for it to release the lock.
  for i in $(seq 1 30); do
    sudo apt-get update -qq 2>/dev/null && break
    sleep 5
  done
  sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 \
    install -y -qq nodejs npm golang-go gopls python3 >/dev/null
fi
command -v bun >/dev/null || sudo npm install -g --prefix /usr/local --silent --allow-scripts=bun bun >/dev/null
if [[ $(node -p 'process.versions.node.split(".")[0]') -lt 24 ]]; then
  say "installing node 24"
  sudo npm install -g --prefix /usr/local --silent --allow-scripts=node node@24 >/dev/null
  hash -r
fi

# The sandboxes' config folder ($SHARED) holds OpenCode's settings, skills, commands, agents
# and plugins. Linked item by item: the rest of ~/.config/opencode (the service's own file)
# stays per sandbox.
config=$HOME/.config/opencode
mkdir -p "$HOME/.sbx" "$config" "$SHARED"/{skills,commands,agents,plugins}
# A fixed path to the shared folder, for opencode.json
[[ -L $HOME/.sbx/shared ]] || { mkdir -p "$HOME/.sbx"; ln -s "$SHARED" "$HOME/.sbx/shared"; }
# The kit's own guidance is loaded through `instructions`, not as the global AGENTS.md
[[ ! -f $config/AGENTS.md || -L $config/AGENTS.md ]] || mv "$config/AGENTS.md" "$HOME/.sbx/kit-guidance.md"
for item in skills commands agents plugins; do
  [[ -L $config/$item ]] && continue
  [[ ! -d $config/$item ]] || { cp -rn "$config/$item/." "$SHARED/$item/"; rm -rf "${config:?}/$item"; }
  ln -s "$SHARED/$item" "$config/$item"
done
for item in opencode.json cli.json; do
  [[ -L $config/$item ]] && continue
  # A new sandbox's opencode.json names its MCP gateway: keep it for the merge that follows
  [[ ! -f $config/$item ]] || mv "$config/$item" "$HOME/.sbx/kit-$item"
  ln -s "$SHARED/$item" "$config/$item"
done

# Sessions outlive the sandbox: one folder per sandbox name in the shared config.
data=$HOME/.local/share/opencode
keep=$SHARED/data/$NAME
if [[ ! -L $data ]]; then
  opencode service stop >/dev/null 2>&1 || true
  mkdir -p "$keep"
  if [[ -d $data ]]; then
    # The kit's sign-in placeholders are this sandbox's own, so they replace any kept copy.
    [[ ! -f $data/auth.json ]] || cp "$data/auth.json" "$keep/auth.json"
    cp -rn "$data/." "$keep/" 2>/dev/null || true
    mv "$data" "$data.orig"
  fi
  ln -s "$keep" "$data"
fi

say "setup complete"
