"""Three-way reconcile between the native Claude config and the sandbox copy.

The shared (sandbox) side is untrusted: an agent can write anything there.
Symlinks are never followed, settings are limited to an allowlist, and nothing
reaches the host without a per-item yes.
"""
import argparse, difflib, hashlib, json, os, re, shutil, sys, time

FILES = ["CLAUDE.md"]
TREES = ["skills", "agents", "commands", "hooks"]
# Keys that may travel. Anything that relaxes prompts or runs commands
# (defaultMode, hooks, statusLine, apiKeyHelper, ...) is deliberately absent.
KEYS = ["model", "modelSettings", "effortLevel", "extraKnownMarketplaces",
        "theme", "tui", "autoCompactEnabled", "cleanupPeriodDays", "env"]
SPLIT = {"enabledPlugins": None, "permissions": ("allow", "ask", "deny")}
FORCED_OFF = ("voicemode", "claude-mem")
SKIP = {".DS_Store", "__pycache__", "node_modules", ".sync"}
PROG = os.environ.get("SBX_PROG", "claude-sbx")
# opencode-sbx: only what OpenCode can read travels, and no Claude Code settings
if PROG == "opencode-sbx":
    TREES, KEYS, SPLIT = ["skills", "commands"], [], {}


def safe(root, rel):
    """True if root/rel involves no symlink and stays inside root."""
    path = root
    for part in rel.split("/"):
        if part in ("", ".", ".."):
            return False
        path = os.path.join(path, part)
        if os.path.islink(path):
            return False
    return True


def read(root, rel):
    if not safe(root, rel):
        return None
    try:
        fd = os.open(os.path.join(root, rel), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return None
    with os.fdopen(fd, "rb") as f:
        if not os.path.isfile(os.path.join(root, rel)):
            return None
        data = f.read()
    if rel == "CLAUDE.md":  # strip sandbox-only additions
        text = data.decode("utf-8", "surrogateescape")
        text = re.sub(r"<!-- sbx:guidance start -->.*?<!-- sbx:guidance end -->\n?", "", text, flags=re.S)
        text = re.sub(r"^@\S*/\.sbx/kit-guidance\.md\n?", "", text, flags=re.M)
        data = (text.rstrip("\n") + "\n").encode("utf-8", "surrogateescape")
    return data


def walk(root, rel):
    top = os.path.join(root, rel)
    if not safe(root, rel) or not os.path.isdir(top):
        return
    for base, dirs, names in os.walk(top, followlinks=False):
        # Trash, and skills managed by claude.ai account sync, stay per-side.
        dirs[:] = [d for d in dirs if d not in SKIP and d != ".trash"
                   and os.path.relpath(os.path.join(base, d), root) != "skills/synced"]
        for n in names:
            r = os.path.relpath(os.path.join(base, n), root)
            if n not in SKIP and safe(root, r):
                yield r


def file_items(root, slugs):
    rels = set(f for f in FILES if os.path.exists(os.path.join(root, f)))
    for t in TREES:
        rels.update(walk(root, t))
    for s in slugs:
        rels.update(walk(root, "projects/%s/memory" % s))
        d = os.path.join(root, "projects", s)
        if safe(root, "projects/" + s) and os.path.isdir(d):
            rels.update("projects/%s/%s" % (s, n) for n in os.listdir(d) if n.endswith(".jsonl"))
    return rels


def settings(root):
    data = read(root, "settings.json")
    try:
        obj = json.loads(data) if data else {}
    except ValueError:
        sys.exit("sync: %s/settings.json is not valid JSON" % root)
    out = {}
    for k in KEYS:
        if k in obj:
            out[(k,)] = obj[k]
    for k, subs in SPLIT.items():
        for sub, v in (obj.get(k) or {}).items():
            if (subs is None or sub in subs) and not (k == "enabledPlugins" and sub.split("@")[0] in FORCED_OFF):
                out[(k, sub)] = v
    return out


def digest(data):
    return None if data is None else hashlib.sha256(data).hexdigest()


def jdigest(v):
    return None if v is None else digest(json.dumps(v, sort_keys=True).encode())


def classify(h, s, b):
    if h == s:
        return "same"
    if s == b:
        return "pull"
    if h == b:
        return "push"
    return "conflict"


def clean(text):
    # Terminal escapes in agent-written files could hide what you approve.
    return re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069]",
                  lambda m: "\\x%02x" % ord(m.group()), text)


def show(a, b, name):
    def lines(d):
        return [] if d is None else d.decode("utf-8", "replace").splitlines()
    if b"\0" in (a or b"") + (b or b""):
        print("    binary: %s -> %s bytes" % (len(a or b""), len(b or b"")))
        return
    for line in difflib.unified_diff(lines(a), lines(b), "host/" + name, "sandbox/" + name, lineterm=""):
        print("    " + clean(line))


class Sync:
    def __init__(self, args):
        self.host, self.shared, self.state = args.host, args.shared, args.state
        self.backup = os.path.join(self.state, "backups", time.strftime("%Y%m%d-%H%M%S"))
        self.base_path = os.path.join(self.state, "base.json")
        self.base = json.load(open(self.base_path)) if os.path.exists(self.base_path) else {"files": {}, "settings": {}}

    def write(self, root, rel, data, mode_from=None):
        if not safe(root, rel):
            print("    skipped (symlink in path): " + rel)
            return False
        path = os.path.join(root, rel)
        if root == self.host and os.path.exists(path):
            dest = os.path.join(self.backup, rel)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            shutil.copy2(path, dest)
        if data is None:
            if os.path.exists(path):
                os.remove(path)
            return True
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + ".sync-tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o644)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        # Host-side modes are preserved; the sandbox can't grant execute bits.
        ref = os.path.join(mode_from or root, rel)
        if os.path.exists(path):
            shutil.copymode(path, tmp)
        elif mode_from == self.host and os.path.exists(ref):
            shutil.copymode(ref, tmp)
        os.replace(tmp, path)
        return True

    def write_setting(self, root, key, value):
        data = read(root, "settings.json")
        obj = json.loads(data) if data else {}
        node = obj
        for part in key[:-1]:
            node = node.setdefault(part, {})
        if value is None:
            node.pop(key[-1], None)
        else:
            node[key[-1]] = value
        return self.write(root, "settings.json", (json.dumps(obj, indent=2) + "\n").encode())

    def save(self):
        os.makedirs(self.state, exist_ok=True)
        with open(self.base_path, "w") as f:
            json.dump(self.base, f, indent=1, sort_keys=True)


def ask(prompt, choices):
    while True:
        try:
            a = input("    %s [%s] " % (prompt, "/".join(choices))).strip().lower()
        except EOFError:
            return choices[-1]
        if a in choices:
            return a


def main():
    ap = argparse.ArgumentParser(prog=PROG + " sync")
    ap.add_argument("--host", required=True)
    ap.add_argument("--shared", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--apply", action="store_true", help="apply changes (default: dry run)")
    ap.add_argument("--pull", action="store_true", help="apply host -> sandbox changes only")
    ap.add_argument("--slug", help="also seed this workspace's project memory")
    args = ap.parse_args()
    if os.path.islink(args.shared):
        sys.exit("sync: shared dir is a symlink, refusing")
    os.makedirs(args.shared, exist_ok=True)
    s = Sync(args)

    projects = os.path.join(args.shared, "projects")
    slugs = set(s.base.get("slugs", []))
    if args.slug:
        slugs.add(args.slug)
    if safe(args.shared, "projects") and os.path.isdir(projects):
        slugs.update(os.listdir(projects))
    pending = []

    files = file_items(args.host, slugs) | file_items(args.shared, slugs)
    for rel in sorted(files | set(s.base["files"])):
        h, sh = read(args.host, rel), read(args.shared, rel)
        kind = classify(digest(h), digest(sh), s.base["files"].get(rel))
        if kind == "same":
            if h is None:
                s.base["files"].pop(rel, None)
            else:
                s.base["files"][rel] = digest(h)
        else:
            pending.append(("files", rel, kind, h, sh))

    hs, ss = settings(args.host), settings(args.shared)
    keys = set(hs) | set(ss) | {tuple(json.loads(k)) for k in s.base["settings"]}
    for key in sorted(keys):
        h, sh, name = hs.get(key), ss.get(key), json.dumps(list(key))
        kind = classify(jdigest(h), jdigest(sh), s.base["settings"].get(name))
        if kind == "same":
            if h is None:
                s.base["settings"].pop(name, None)
            else:
                s.base["settings"][name] = jdigest(h)
        else:
            pending.append(("settings", key, kind, h, sh))

    plugins_changed = False
    left = 0
    for section, key, kind, h, sh in pending:
        label = key if section == "files" else "settings: " + ".".join(key)
        winner = None
        if kind == "pull":
            winner = "host" if (args.pull or args.apply) else None
        if not args.pull:
            print("%-9s %s" % ({"pull": "host->sbx", "push": "sbx->host", "conflict": "CONFLICT"}[kind], clean(label)))
        if args.apply and not args.pull and kind != "pull":
            a = None
            while winner is None and a != "n":
                if kind == "push":
                    a = ask("copy to host? (d = diff)", ["y", "d", "n"])
                    winner = "sandbox" if a == "y" else None
                else:
                    a = ask("keep which side? (d = diff)", ["host", "sandbox", "d", "n"])
                    winner = a if a in ("host", "sandbox") else None
                if a == "d":
                    if section == "files":
                        show(h, sh, key)
                    else:
                        show(json.dumps(h, indent=2).encode(), json.dumps(sh, indent=2).encode(), label)
        if winner is None:
            left += 1
            continue
        if winner == "host":
            ok = (s.write(args.shared, key, h, args.host) if section == "files"
                  else s.write_setting(args.shared, key, h))
            value = h
        else:
            ok = (s.write(args.host, key, sh) if section == "files"
                  else s.write_setting(args.host, key, sh))
            value = sh
            plugins_changed |= section == "settings" and key[0] in ("enabledPlugins", "extraKnownMarketplaces")
        if ok:
            name = key if section == "files" else json.dumps(list(key))
            if value is None:
                s.base[section].pop(name, None)
            else:
                s.base[section][name] = digest(value) if section == "files" else jdigest(value)

    s.base["slugs"] = sorted(slugs)
    if args.apply or args.pull:
        s.save()
    if args.pull:
        if left:
            print("%s: %d sandbox change(s) waiting: run `%s sync`" % (PROG, left, PROG))
        return
    if not pending:
        print("In sync.")
    elif not args.apply:
        print("\nDry run. `%s sync --apply` to apply." % PROG)
    if plugins_changed:
        print("Plugin settings changed on the host: run `claude plugin install <name>` for anything new.")
    if os.path.isdir(s.backup):
        print("Overwritten host files are backed up in " + s.backup)


if __name__ == "__main__":
    main()
