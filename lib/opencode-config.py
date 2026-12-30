# Runs on the host: stdin is two JSON documents, one per line-group, separated by a NUL: the
# shared opencode.json and the one the sandbox kit shipped. stdout is the shared one with the
# local model added and the kit's MCP gateway carried over.
import json
import os
import sys

# Written inside the sandbox, so only ever treated as data
shared, kit = (json.loads(part.strip() or "{}") for part in sys.stdin.read().split("\0"))
config = shared
if kit.get("mcp"):
    config["mcp"] = {**config.get("mcp", {}), **kit["mcp"]}

model = os.environ["LLM_MODEL"]
context = int(os.environ["LLM_CONTEXT"])
config.setdefault("$schema", "https://opencode.ai/config.json")
config["autoupdate"] = False
config["share"] = "disabled"
config["provider"] = {
    "local": {
        "npm": "@ai-sdk/openai-compatible",
        "name": "Local inference",
        "options": {"baseURL": os.environ["LLM_URL"], "apiKey": os.environ["LLM_PLACEHOLDER"]},
        "models": {
            model: {
                "name": model,
                # OpenCode compacts when the conversation reaches `input`, less its own buffer
                # (15%, at least 16k), so `input` is the whole window
                "limit": {"context": context, "input": context, "output": min(context // 4, 16384)},
            }
        },
    }
}
config["model"] = f"local/{model}"
# Only the local model: the sandbox's other providers would send code elsewhere
config["enabled_providers"] = ["local"]
# The sandbox is the safety layer, as for Claude Code
config["permissions"] = [{"action": "*", "resource": "*", "effect": "allow"}]
home = os.environ["BOX_HOME"]
config["instructions"] = [
    home + "/.sbx/kit-guidance.md",  # what the sandbox kit tells agents
    home + "/.sbx/shared/CLAUDE.md",  # synced with your Claude config
    home + "/.sbx/shared/plugin-styles.md",
]
config["skills"] = [home + "/.sbx/shared/plugin-skills"]
json.dump(config, sys.stdout, indent=2)
