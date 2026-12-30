# Runs on the host: writes to stdout a tar of what OpenCode can use from the enabled Claude
# Code plugins (skills, and output styles as one instructions file).
import io
import json
import os
import re
import sys
import tarfile

host = sys.argv[1]
# claude-mem's skills need its memory service; voicemode needs an audio device
SKIP = ("claude-mem", "voicemode")


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


enabled = [p for p, on in load(host + "/settings.json").get("enabledPlugins", {}).items() if on]
installed = load(host + "/plugins/installed_plugins.json").get("plugins", {})
styles = []
with tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as tar:
    for plugin in sorted(enabled):
        entries = installed.get(plugin)
        if plugin.split("@")[0] in SKIP or not entries:
            continue
        root = entries[0]["installPath"]
        skills = root + "/skills"
        if os.path.isdir(skills):
            for name in sorted(os.listdir(skills)):
                if os.path.isdir(os.path.join(skills, name)):
                    tar.add(os.path.join(skills, name), "plugin-skills/" + name,
                            filter=lambda i: i if i.isfile() or i.isdir() else None)
                    print("opencode-sbx: skill %s (%s)" % (name, plugin), file=sys.stderr)
        out = root + "/output-styles"
        if os.path.isdir(out):
            for name in sorted(os.listdir(out)):
                with open(os.path.join(out, name)) as f:
                    styles.append(re.sub(r"\A---\n.*?\n---\n", "", f.read(), flags=re.S))
                print("opencode-sbx: output style %s (%s)" % (name, plugin), file=sys.stderr)
    data = "\n".join(styles).encode()
    info = tarfile.TarInfo("plugin-styles.md")
    info.size = len(data)
    info.mode = 0o644
    tar.addfile(info, io.BytesIO(data))
