# Running the lab

The lab demonstrates the patterns in this repository. It is optional and is not a production deployment.

## Requirements

- Azure CLI
- Python 3
- OpenSSL
- Permission to create resources, role assignments and Entra applications
- Quota for the configured models
- A non-production subscription

The lab costs money until it is deleted.

## Commands

Choose a non-production subscription, region and resource group. Creating the resource group and the lab incurs charges.

```bash
SUB=<azure-subscription-id>
RG=<resource-group>
LOCATION=<azure-region>
ME=$(az ad signed-in-user show --query id -o tsv)

az bicep build --file infra/main.bicep --stdout >/dev/null

az group create --subscription "$SUB" --name "$RG" --location "$LOCATION"
az deployment group create \
  --subscription "$SUB" \
  --resource-group "$RG" \
  --name lab \
  --template-file infra/main.bicep \
  --parameters userObjectId="$ME"
```

Create the Foundry agent first, then redeploy with its ID:

```bash
python3 app/foundry_agent.py "$SUB" "$RG"
az deployment group create \
  --subscription "$SUB" \
  --resource-group "$RG" \
  --name lab \
  --template-file infra/main.bicep \
  --parameters userObjectId="$ME" foundryAgentId=<agent-object-id>
python3 app/foundry_agent.py "$SUB" "$RG"
```

For later redeployments, always pass both `userObjectId` and the existing `foundryAgentId`; omitting the latter removes the agent from the gateway's allowlist.

Run the 30 live checks:

```bash
caffeinate -i python3 tests/test.py "$SUB" "$RG"
```

The `caffeinate` command prevents a Mac from sleeping during rate and token checks.
On other systems, run `python3 tests/test.py "$SUB" "$RG"`.

**The live test changes an Entra app credential.** It runs `az ad app credential reset` for the lab's `app-b`, which can replace existing credentials. Use only a dedicated lab app after approval. It also makes billable model and safety calls. Removing its local temporary files does not remove the registered certificate from Entra.

## What the lab tests

- Missing, wrong and valid keys
- Key and Entra combinations
- Caller authorization
- REST call limits
- MCP call limits
- AI token limits
- Prompt safety
- Caller names in gateway logs

## Lab limitations

The lab uses:

- Classic Developer APIM
- Made-up REST responses
- Lab Container Apps secrets
- Runtime package installation
- No private network
- No production alerting

It has not been validated for v2 tiers, streaming AI answers, Responses, Anthropic or Vertex AI formats, or several regions.

## Cleanup

After you no longer need the lab, delete its resource group and the Entra app registrations created outside it. Foundry can also leave an agent identity blueprint app registration. Review those registrations individually before deleting them; deleting a resource group does not remove them. Removing resources is irreversible and stops the lab.
