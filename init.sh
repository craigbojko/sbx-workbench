#!/usr/bin/env bash
# Set up this repo on a new machine. Dry run by default: it only reports.
#
#   ./init.sh                  show what would happen, change nothing
#   ./init.sh --apply          PATH and the Docker MCP gateway
#   ./init.sh --apply --k8s    also the read-only Kubernetes MCP (current kubectl context)
#   ./init.sh --apply --memory also claude-mem access (adds a token, restarts the worker)
#   ./init.sh --apply --inference  also store the local model API key, for opencode-sbx
#   ./init.sh --apply --all    everything
#
# Folders (saved to config.sh, this machine only):
#   --config DIR           your native .claude dir
#   --sandbox-config DIR   the sandboxes' .claude dir (default: ./claude-sbx)
#
# Without --apply, add --k8s, --memory, --inference or --all to preview those choices.
set -euo pipefail

WB=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
K8S= MEMORY= INFERENCE= APPLY= NEW_HOST= NEW_SBX=
abs() { case $1 in /*) echo "$1" ;; "~"*) echo "$HOME${1#\~}" ;; *) echo "$PWD/$1" ;; esac; }
while [[ $# -gt 0 ]]; do
  a=$1; shift
  case $a in
    --config|--sandbox-config)
      [[ $# -gt 0 ]] || { echo "$a needs a folder" >&2; exit 1; }
      if [[ $a == --config ]]; then NEW_HOST=$(abs "$1"); else NEW_SBX=$(abs "$1"); fi
      shift ;;
    --apply) APPLY=1 ;;
    --k8s) K8S=1 ;;
    --memory) MEMORY=1 ;;
    --inference) INFERENCE=1 ;;
    --all) K8S=1 MEMORY=1 INFERENCE=1 ;;
    -h|--help) sed -n '2,/^set -/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "unknown option $a (see --help)" >&2; exit 1 ;;
  esac
done

ok()   { echo "  ok    $*"; }
done_() { echo "  done  $*"; }
die()  { echo "  FAIL  $*" >&2; exit 1; }
todo() { echo "  would $*"; }
why()  { echo "        $*"; }
# A dry run reports every problem; --apply stops at the first.
MISSING=
need() {
  command -v "$1" >/dev/null && return 0
  [[ -n $APPLY ]] && die "$1 not found: $2"
  echo "  MISS  $1 not found: $2"; MISSING=1
}
registered() { sbx mcp ls 2>/dev/null | awk '{print $1}' | grep -qxF "$1"; }

if [[ -z $APPLY ]]; then
  echo "DRY RUN: nothing will be changed. Add --apply to do it."
else
  echo "APPLYING changes."
fi
echo
echo "Requirements"
need sbx "install Docker Sandboxes"
need docker "install Docker Desktop"
need python3 "install Python 3"
if ! docker mcp version >/dev/null 2>&1; then
  [[ -n $APPLY ]] && die "Docker MCP Toolkit not available"
  echo "  MISS  Docker MCP Toolkit"; MISSING=1
fi
[[ -n $MISSING ]] || ok "sbx, docker mcp, python3"
sbx secret ls 2>/dev/null | grep -q anthropic ||
  echo "  note  no Claude login in sbx yet: run 'sbx run claude' once and sign in"

echo "Config folders"
source "$WB/lib/config.sh"
HOST_CFG=${NEW_HOST:-$HOST_CFG}
SHARED=${NEW_SBX:-$SHARED}
echo "  host     $HOST_CFG"
echo "  sandbox  $SHARED"
if ! resolve_config; then
  [[ -n $APPLY ]] && exit 1
  MISSING=1
fi
if [[ -n $NEW_HOST$NEW_SBX ]]; then
  if [[ -z $APPLY ]]; then
    todo "save these to $WB/config.sh"
  else
    keep_host=${NEW_HOST:-$HOST_CONFIG} keep_sbx=${NEW_SBX:-$SBX_CONFIG}
    {
      echo "# Written by init.sh. Per machine; ignored by git."
      [[ -z $keep_host ]] || printf 'HOST_CONFIG=%q\n' "$keep_host"
      [[ -z $keep_sbx ]] || printf 'SBX_CONFIG=%q\n' "$keep_sbx"
    } > "$WB/config.sh"
    done_ "saved config.sh"
  fi
fi

echo "PATH"
[[ -z $APPLY ]] || chmod +x "$WB/bin/claude-sbx" "$WB/bin/opencode-sbx"
case ${SHELL:-} in */bash) rc=$HOME/.bashrc ;; *) rc=$HOME/.zshrc ;; esac
if grep -qF "${WB#"$HOME"/}/bin" "$rc" 2>/dev/null; then
  ok "already in $rc"
elif [[ -z $APPLY ]]; then
  todo "append $WB/bin to PATH in $rc"
  why "so you can run claude-sbx from any folder"
else
  printf '\n# Claude Code in Docker Sandboxes\nexport PATH="%s/bin:$PATH"\n' "$WB" >> "$rc"
  done_ "added to $rc (open a new terminal)"
fi

echo "Docker MCP gateway"
if registered MCP_DOCKER; then
  ok "MCP_DOCKER registered"
elif [[ -z $APPLY ]]; then
  todo "register MCP_DOCKER with sbx (docker mcp gateway run)"
  why "sandboxes can then use your Docker MCP servers; they run on this machine, outside the sandbox"
else
  sbx mcp add MCP_DOCKER --command "$(command -v docker)" --args mcp,gateway,run >/dev/null
  done_ "registered MCP_DOCKER"
fi

echo "Kubernetes (read-only)"
if [[ -z $K8S ]]; then
  echo "  skip  not selected (--k8s): gives sandboxes read-only access to a cluster"
elif [[ -z $APPLY ]]; then
  need kubectl "install kubectl"
  need npx "install Node"
  f=$HOME/.kube/sbx-readonly.yaml
  if [[ -f $f ]]; then
    ok "$f exists"
  else
    ctx=$(kubectl config current-context 2>/dev/null || echo "none set")
    todo "apply lib/k8s-readonly.yaml to cluster '$ctx' (asks first)"
    why "creates service account sbx-readonly with view + node/storage read; no Secrets, no writes"
    todo "write its kubeconfig to $f"
  fi
  if command -v sbx >/dev/null && registered kubernetes-ro; then
    ok "kubernetes-ro registered"
  else
    todo "register kubernetes-ro with sbx (mcp-server-kubernetes, read-only tools)"
  fi
else
  need kubectl "install kubectl"
  need npx "install Node"
  f=$HOME/.kube/sbx-readonly.yaml
  if [[ -f $f ]]; then
    ok "$f exists"
  else
    echo "  Cluster: $(kubectl config current-context)"
    read -r -p "  Create the read-only account there? [y/N] " yn
    [[ $yn == [yY] ]] || die "skipped"
    kubectl apply -f "$WB/lib/k8s-readonly.yaml"
    server=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
    token=
    for _ in 1 2 3 4 5; do
      token=$(kubectl -n default get secret sbx-readonly-token -o jsonpath='{.data.token}' | base64 -d)
      [[ -n $token ]] && break
      sleep 2
    done
    [[ -n $token ]] || die "no token issued for sbx-readonly"
    (
      umask 077
      mkdir -p "$HOME/.kube"
      ca=$(mktemp)
      trap 'rm -f "$ca"' EXIT
      kubectl config view --minify --raw --flatten \
        -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d > "$ca"
      k=(kubectl --kubeconfig "$f" config)
      "${k[@]}" set-cluster homelab --server="$server" --certificate-authority="$ca" --embed-certs >/dev/null
      "${k[@]}" set-credentials sbx-readonly --token="$token" >/dev/null
      "${k[@]}" set-context sbx-readonly --cluster=homelab --user=sbx-readonly >/dev/null
      "${k[@]}" use-context sbx-readonly >/dev/null
    )
    done_ "wrote $f"
  fi
  if registered kubernetes-ro; then
    ok "kubernetes-ro registered"
  else
    path="$(dirname "$(command -v npx)"):$(dirname "$(command -v kubectl)"):/usr/bin:/bin"
    sbx mcp add kubernetes-ro --command /usr/bin/env --args \
      "KUBECONFIG=$f,PATH=$path,ALLOW_ONLY_READONLY_TOOLS=true,npx,-y,mcp-server-kubernetes" >/dev/null
    done_ "registered kubernetes-ro"
  fi
fi

echo "claude-mem"
if [[ -z $MEMORY ]]; then
  echo "  skip  not selected (--memory): lets sandboxes share this machine's memory"
elif [[ -z $APPLY ]]; then
  m=$HOME/.claude-mem/settings.json
  if [[ ! -f $m ]]; then
    echo "  MISS  claude-mem isn't set up on this machine"; MISSING=1
  elif grep -qE '"CLAUDE_MEM_WORKER_INGEST_TOKEN": *"[^"]+"' "$m"; then
    ok "ingest token present"
  else
    todo "add a random ingest token to $m and restart the claude-mem worker"
    why "sandboxes can then read memory from all projects and add to it"
  fi
else
  [[ -f $HOME/.claude-mem/settings.json ]] || die "claude-mem isn't set up on this machine"
  result=$(python3 -I - <<'PY'
import json, os, secrets, shutil
p = os.path.expanduser("~/.claude-mem/settings.json")
d = json.load(open(p))
if d.get("CLAUDE_MEM_WORKER_INGEST_TOKEN"):
    print("present")
else:
    d["CLAUDE_MEM_WORKER_INGEST_TOKEN"] = secrets.token_hex(32)
    tmp = p + ".tmp"
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(d, f, indent=2)
    shutil.copymode(p, tmp)
    os.replace(tmp, p)
    print("added")
PY
)
  if [[ $result == present ]]; then
    ok "ingest token present"
  else
    need npx "install Node"
    npx claude-mem restart
    done_ "added ingest token and restarted the worker"
  fi
fi

echo "Local inference (opencode-sbx)"
source "$WB/lib/inference.sh"
if [[ -z $INFERENCE ]]; then
  echo "  skip  not selected (--inference): stores the model API key in sbx's secret store"
elif llm_secret_stored; then
  ok "API key stored for $LLM_HOST"
elif [[ -z $APPLY ]]; then
  todo "read the API key from the model host over SSH and store it in sbx for $LLM_HOST"
  why "sbx's proxy adds it to requests to that host only; sandboxes never see it"
else
  key=$(eval "$LLM_KEY_CMD") && [[ -n $key ]] || die "couldn't read the key (set SBX_LLM_KEY_CMD)"
  printf '%s' "$key" | sbx secret set-custom --host "$LLM_HOST" --env LOCAL_LLM_API_KEY \
    --header Authorization --placeholder "$LLM_PLACEHOLDER" --value-stdin >/dev/null
  unset key
  done_ "stored the API key for $LLM_HOST (restart running sandboxes to pick it up)"
fi

echo
if [[ -n $APPLY ]]; then
  echo "Ready. Next: claude-sbx <folder> -n <name>"
else
  [[ -z $MISSING ]] || echo "Fix the MISS lines first."
  opts=
  [[ -z $NEW_HOST ]] || opts+=" --config $(printf %q "$NEW_HOST")"
  [[ -z $NEW_SBX ]] || opts+=" --sandbox-config $(printf %q "$NEW_SBX")"
  [[ -z $K8S ]] || opts+=" --k8s"
  [[ -z $MEMORY ]] || opts+=" --memory"
  [[ -z $INFERENCE ]] || opts+=" --inference"
  echo "Nothing changed. To apply: ./init.sh --apply$opts"
fi
