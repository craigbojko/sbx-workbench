# Sourced by opencode-sbx and init.sh: the local model API and how sandboxes reach it.
# config.sh or the environment can override any of these.
LLM_HOST=${SBX_LLM_HOST:-inference.lab.daemon.systems}
LLM_URL=https://$LLM_HOST/v1
LLM_MODEL=${SBX_LLM_MODEL:-qwen4-35b-a3b-compact}
LLM_CONTEXT=${SBX_LLM_CONTEXT:-131072}
# What sandboxes send as the API key. sbx's proxy swaps the real one in, on requests to
# LLM_HOST only, so this value is not a secret.
LLM_PLACEHOLDER=sbx-cs-local-inference
# Prints the real key. Used once, by init.sh --inference.
LLM_KEY_CMD=${SBX_LLM_KEY_CMD:-"ssh root@10.182.2.27 'python3 -c \"import json;print(json.load(open(\\\"/var/lib/strata/service.json\\\"))[\\\"api_key\\\"],end=\\\"\\\")\"'"}

llm_secret_stored() { sbx secret ls 2>/dev/null | grep -qF "$LLM_PLACEHOLDER"; }
