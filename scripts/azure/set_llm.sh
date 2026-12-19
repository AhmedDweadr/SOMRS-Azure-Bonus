#!/usr/bin/env bash
# Run on YOUR computer: store the LLM settings for the in-app agent on the Azure VM and restart it.
# The API key is typed without echo and sent over SSH stdin: it is not saved on your computer,
# not in shell history and not in any file in Git. It lives only in ~/somrs/.env on the VM.
# Any OpenAI-compatible endpoint works, for example:
#   Gemini      https://generativelanguage.googleapis.com/v1beta/openai
#   Groq        https://api.groq.com/openai/v1
#   OpenRouter  https://openrouter.ai/api/v1
# Pick a model that supports tool calling from the provider's current model list.
# Usage: scripts/azure/set_llm.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/azure/azure_resources.env
read -rp "LLM base URL (ends before /chat/completions): " URL
read -rp "Model name: " MODEL
read -rsp "API key (hidden): " APIKEY; echo
[[ "$URL" =~ ^https://[A-Za-z0-9./:_-]+$ ]] || { echo "ERROR: URL must start with https:// and have no spaces"; exit 1; }
[[ "$MODEL" =~ ^[A-Za-z0-9./:_-]{1,100}$ ]] || { echo "ERROR: bad model name"; exit 1; }
[[ "$APIKEY" =~ ^[A-Za-z0-9._:-]{8,300}$ ]] || { echo "ERROR: key has unexpected characters or length"; exit 1; }
printf 'LLM_BASE_URL=%s\nLLM_MODEL=%s\nLLM_API_KEY=%s\n' "${URL%/}" "$MODEL" "$APIKEY" | \
  ssh -i "$KEY" -o ConnectTimeout=15 -o LogLevel=ERROR "azureuser@$PUBLIC_IP" '
    set -e; cd ~/somrs; umask 077
    while IFS= read -r line; do k=${line%%=*}; grep -v "^$k=" .env > .env.tmp || true; mv .env.tmp .env; printf "%s\n" "$line" >> .env; done
    sudo docker compose -f compose.yaml -f compose.azure.yaml up -d agent >/dev/null && echo "agent restarted with the new LLM settings"'
