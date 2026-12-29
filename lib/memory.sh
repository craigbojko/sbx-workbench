# Sourced by claude-sbx. Lets one sandbox reach the host claude-mem worker on
# listed method+path pairs only (sbx enforces this; request bodies are not checked).
MEM_GET="/api/health /api/readiness /api/ready /api/version /api/context/inject
  /api/context/recent /api/search /api/search/** /api/timeline /api/timeline/**
  /api/observations /api/observations/by-file /api/observation/* /api/session/*
  /api/summaries /api/prompts /api/work-state /api/top-of-mind"
MEM_POST="/api/spool/ingest /api/spool/nudge /api/sessions/init /api/context/semantic
  /api/memory/save /api/observations/batch /api/tool-uses/batch /api/work-state/entries
  /api/top-of-mind/ask /api/dumb-search"
MEM_HOST_SETTINGS=$HOME/.claude-mem/settings.json

mem_setting() {
  python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],sys.argv[3]))' \
    "$MEM_HOST_SETTINGS" "$1" "$2"
}

mem_enabled() {
  [[ ${SBX_MEM:-1} != 0 && -f $MEM_HOST_SETTINGS && -n $(mem_setting CLAUDE_MEM_WORKER_INGEST_TOKEN "") ]]
}

mem_allow() { # sandbox-name
  local port path
  port=$(mem_setting CLAUDE_MEM_WORKER_PORT 37701)
  set -f # keep * and ** literal
  for path in $MEM_GET; do
    sbx policy allow network --sandbox "$1" "localhost:$port" --method GET --path "$path" >/dev/null
  done
  for path in $MEM_POST; do
    sbx policy allow network --sandbox "$1" "localhost:$port" --method POST --path "$path" >/dev/null
  done
  set +f
}

mem_configure() { # sandbox-name; token goes over stdin, not argv
  python3 -I - "$MEM_HOST_SETTINGS" <<'PY' | sbx exec -i "$1" -- bash -c 'umask 077; mkdir -p ~/.claude-mem; cat > ~/.claude-mem/settings.json'
import json, sys
host = json.load(open(sys.argv[1]))
box = {"CLAUDE_MEM_WORKER_HOST": "host.docker.internal",
       "CLAUDE_MEM_WORKER_PORT": str(host.get("CLAUDE_MEM_WORKER_PORT", 37701)),
       "CLAUDE_MEM_WORKER_AUTOSTART": "false",
       "CLAUDE_MEM_WORKER_INGEST_TOKEN": host["CLAUDE_MEM_WORKER_INGEST_TOKEN"]}
for key in ("CLAUDE_MEM_MODE", "CLAUDE_MEM_CONTEXT_OBSERVATIONS"):
    if key in host:
        box[key] = host[key]
print(json.dumps(box, indent=2))
PY
}
