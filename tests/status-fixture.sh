#!/bin/sh
set -eu

read -r request
printf '%s\n' "$request" | jq -e '.id == 1 and .method == "initialize" and .params.capabilities.experimentalApi' >/dev/null
printf '{"id":1,"result":{}}\n'
read -r request
printf '%s\n' "$request" | jq -e '.method == "initialized"' >/dev/null
read -r request
printf '%s\n' "$request" | jq -e '.id == 2 and .method == "remoteControl/status/read"' >/dev/null
printf '{"id":2,"result":{"status":"connected"}}\n'
