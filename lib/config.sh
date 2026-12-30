# Sourced by claude-sbx and init.sh. Sets HOST_CFG, SHARED and STATE from $WB.
#
# Host config (the native .claude dir), first match wins:
#   $SBX_HOST_CONFIG, HOST_CONFIG in config.sh, $CLAUDE_CONFIG_DIR,
#   ~/.claude-pixelventures, ~/.claude
# Sandbox config: $SBX_CONFIG_DIR, SBX_CONFIG in config.sh, <repo>/claude-sbx
# config.sh sits at the repo root, is per machine and ignored by git.

HOST_CONFIG=
SBX_CONFIG=
[[ -f $WB/config.sh ]] && source "$WB/config.sh"

default_host_config() {
  if [[ -d $HOME/.claude-pixelventures ]]; then echo "$HOME/.claude-pixelventures"
  else echo "$HOME/.claude"; fi
}

HOST_CFG=${SBX_HOST_CONFIG:-${HOST_CONFIG:-${CLAUDE_CONFIG_DIR:-$(default_host_config)}}}
SHARED=${SBX_CONFIG_DIR:-${SBX_CONFIG:-$WB/claude-sbx}}
HOST_CFG=${HOST_CFG/#\~/$HOME}
SHARED=${SHARED/#\~/$HOME}

# Resolve both, and refuse layouts that would let a sandbox write host files.
resolve_config() {
  local parent
  [[ -d $HOST_CFG ]] || { echo "sbx: host config dir not found: $HOST_CFG" >&2; return 1; }
  HOST_CFG=$(cd "$HOST_CFG" && pwd -P)
  [[ ! -L $SHARED ]] || { echo "sbx: sandbox config dir is a symlink: $SHARED" >&2; return 1; }
  parent=$(cd "$(dirname "$SHARED")" 2>/dev/null && pwd -P) ||
    { echo "sbx: parent folder of $SHARED doesn't exist" >&2; return 1; }
  SHARED=$parent/$(basename "$SHARED")
  case "$SHARED/" in "$HOST_CFG"/*) echo "sbx: sandbox config can't be inside the host config" >&2; return 1 ;; esac
  case "$HOST_CFG/" in "$SHARED"/*) echo "sbx: sandbox config can't contain the host config" >&2; return 1 ;; esac
  case "$WB/" in "$SHARED"/*) echo "sbx: sandbox config can't contain this repo" >&2; return 1 ;; esac
  case "$SHARED/" in
    "$WB"/claude-sbx*|"$WB"/opencode-sbx*) ;; # ignored by git
    "$WB"/*) echo "sbx: inside this repo, the sandbox config must be named claude-sbx* or opencode-sbx*" >&2; return 1 ;;
  esac
}

# Sync history belongs to one pair of folders; a new pair gets its own.
resolve_state() {
  local pair="$HOST_CFG|$SHARED"
  STATE=$WB/.state
  if [[ -f $STATE/pair && $(<"$STATE/pair") != "$pair" ]]; then
    STATE=$STATE/$(printf '%s' "$pair" | cksum | cut -d' ' -f1)
  fi
  mkdir -p "$STATE"
  printf '%s' "$pair" > "$STATE/pair"
}
