#!/usr/bin/env bash
# Deploy the whole AI gateway into one resource group, then lock it down.
#   ./deploy.sh <subscription-id> <resource-group> [location]
# A new private gateway needs a few steps, which this script runs for you:
#   1. APIM Standard v2 can only be created with public access on. A new gateway starts with it on.
#   2. The Foundry agents get their Entra identity when they are created, after the first deployment.
#      job-setup-agents creates them; the gateway then needs their IDs to let them in.
#   3. Public access is disabled before agent setup; the last deployment adds the agent IDs.
set -euo pipefail

SUB=${1:?usage: ./deploy.sh <subscription-id> <resource-group> [location]}
RG=${2:?usage: ./deploy.sh <subscription-id> <resource-group> [location]}
LOCATION=${3:-uaenorth}
NAME=ai-gateway
cd "$(dirname "$0")"

OUTPUTS=$(mktemp "${TMPDIR:-/tmp}/ai-gateway.XXXXXX")
PUBLIC_ACCESS_PENDING=false

disable_public_access() {
  local gateway access
  gateway=$(az apim list --subscription "$SUB" -g "$RG" --query '[0].name' -o tsv) || return
  if [[ -z "$gateway" ]]; then
    echo "No APIM instance was created." >&2
    return 0
  fi
  echo "Disabling APIM public access..."
  az apim update --subscription "$SUB" -g "$RG" -n "$gateway" \
    --set publicNetworkAccess=Disabled -o none || return
  access=$(az apim show --subscription "$SUB" -g "$RG" -n "$gateway" \
    --query publicNetworkAccess -o tsv) || return
  [[ "$access" == "Disabled" ]] || {
    echo "APIM public access is still $access." >&2
    return 1
  }
}

finish() {
  local status=$?
  trap - EXIT
  if [[ "$PUBLIC_ACCESS_PENDING" == true ]]; then
    echo "Deployment stopped before APIM public access was disabled. Attempting lockdown..." >&2
    if ! disable_public_access; then
      echo "ERROR: Could not disable APIM public access. Disable it in resource group $RG before continuing." >&2
      status=1
    fi
  fi
  rm -f "$OUTPUTS"
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

az group create --subscription "$SUB" -n "$RG" -l "$LOCATION" -o none
# Your object ID in the subscription's tenant, from your Azure token for it.
# (az ad signed-in-user uses the default account's tenant, which can differ.)
USER_ID=${USER_OBJECT_ID:-$(az account get-access-token --subscription "$SUB" --query accessToken -o tsv |
  python3 -c "import base64,json,sys;p=sys.stdin.read().split('.')[1];print(json.loads(base64.urlsafe_b64decode(p+'=='))['oid'])")}

LAST_PARAMETERS='{}'
LAST_DEPLOYMENT=$(az deployment group list --subscription "$SUB" -g "$RG" --query "[?name=='$NAME'].name | [0]" -o tsv)
if [[ -n "$LAST_DEPLOYMENT" ]]; then
  LAST_PARAMETERS=$(az deployment group show --subscription "$SUB" -g "$RG" -n "$NAME" \
    --query properties.parameters -o json)
fi

last() {
  python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get(sys.argv[2], {}).get("value", ""))' \
    "$LAST_PARAMETERS" "$1"
}
FOUNDRY_AGENT_ID=${FOUNDRY_AGENT_ID:-$(last foundryAgentId)}
HOSTED_AGENT_ID=${HOSTED_AGENT_ID:-$(last hostedAgentId)}

deploy() {
  echo "Deploying (APIM public access: $1)..."
  az deployment group create --subscription "$SUB" -g "$RG" -n "$NAME" \
    --template-file main.bicep --parameters main.bicepparam \
    --parameters apimPublicNetworkAccess="$1" userObjectId="$USER_ID" \
      foundryAgentId="$FOUNDRY_AGENT_ID" hostedAgentId="$HOSTED_AGENT_ID" \
    --query properties.outputs -o json > "$OUTPUTS"
}

GATEWAY=$(az apim list --subscription "$SUB" -g "$RG" --query '[0].name' -o tsv)
if [[ -z "$GATEWAY" ]]; then
  PUBLIC_ACCESS_PENDING=true
  deploy Enabled
  disable_public_access
  PUBLIC_ACCESS_PENDING=false
else
  deploy Disabled
fi

if [[ -z "$FOUNDRY_AGENT_ID" || -z "$HOSTED_AGENT_ID" ]]; then
  JOB=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["setupJobName"]["value"])' "$OUTPUTS")
  echo "Creating the Foundry agents ($JOB)..."
  EXEC=$(az containerapp job start --subscription "$SUB" -g "$RG" -n "$JOB" --query name -o tsv)
  for _ in $(seq 1 60); do
    STATUS=$(az containerapp job execution show --subscription "$SUB" -g "$RG" -n "$JOB" --job-execution-name "$EXEC" --query properties.status -o tsv)
    [[ "$STATUS" == "Succeeded" || "$STATUS" == "Failed" || "$STATUS" == "Stopped" ]] && break
    sleep 30
  done
  [[ "$STATUS" == "Succeeded" ]] || { echo "$JOB ended with $STATUS. See its logs."; exit 1; }
  for _ in $(seq 1 6); do
    LOGS=$(az containerapp job logs show --subscription "$SUB" -g "$RG" -n "$JOB" \
      --execution "$EXEC" --container setup --format text --tail 100)
    FOUNDRY_AGENT_ID=$(sed -n 's/.*"foundryAgentId": *"\([^"]*\)".*/\1/p' <<<"$LOGS" | tail -1)
    HOSTED_AGENT_ID=$(sed -n 's/.*"hostedAgentId": *"\([^"]*\)".*/\1/p' <<<"$LOGS" | tail -1)
    [[ -n "$FOUNDRY_AGENT_ID" && -n "$HOSTED_AGENT_ID" ]] && break
    sleep 20
  done
  if [[ -z "$FOUNDRY_AGENT_ID" || -z "$HOSTED_AGENT_ID" ]]; then
    echo "Could not read the agent IDs from the $JOB logs. Find them there and run again with"
    echo "  FOUNDRY_AGENT_ID=<id> HOSTED_AGENT_ID=<id> ./deploy.sh $SUB $RG $LOCATION"
    exit 1
  fi
  deploy Disabled
fi

python3 - "$OUTPUTS" "$SUB" "$RG" <<'PY'
import json, sys
o = json.load(open(sys.argv[1]))
print(f"\nGateway (private): {o['gatewayUrl']['value']}")
print(f"Test console:      {o['consoleUrl']['value']}")
print(f"Gateway tests:     az containerapp job start --subscription {sys.argv[2]} -g {sys.argv[3]} -n {o['testJobName']['value']}")
PY
