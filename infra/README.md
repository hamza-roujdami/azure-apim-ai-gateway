# Platform and deployment

[`../main.bicep`](../main.bicep) deploys three layers into one resource group. Only the test console is public.

| Layer | File | What it creates |
|---|---|---|
| Platform | `infra/main.bicep` | Log Analytics and the modules below |
| | `modules/network.bicep` | VNet with subnets for APIM, private endpoints, Foundry agents, consumers and the console; NAT gateway; private DNS zones |
| | `modules/apim.bicep` | APIM Standard v2 with a private endpoint and VNet integration, and its Azure Monitor logger |
| | `modules/foundry.bicep` | Private Foundry account (Entra ID only), model deployments, the `agents` project and its capability host |
| | `modules/identity.bicep` | Managed identities for the consumers, the gateway's Entra app (token audience) and the external app's Entra app |
| | `modules/container-apps.bicep` | An internal environment for the consumers and an external one for the console, with private DNS |
| Gateway | `../gateway/main.bicep` | APIs for models, tools (REST, MCP) and agents (A2A), policy fragments, the all-APIs policy, products and subscriptions |
| Consumers | `../app/main.bicep` | Foundry connections to APIM, the agent on Container Apps, the external app, the setup and test jobs, the console |

## Before you start

- Azure CLI with Bicep and the Container Apps extension (`az extension add --name containerapp`),
  signed in with `az login`; Bash and Python 3. A **non-production** subscription.
- Rights to create resources, role assignments and Microsoft Entra app registrations.
- Quota for the models in `main.bicep` (GlobalStandard, 50K tokens per minute each) in your region.
  Global Standard can process prompts outside the deployment region.
- Cost: APIM Standard v2, a NAT gateway, model calls, Content Safety and compute
  (including hosted-agent compute and three always-on Container Apps replicas) incur charges while the lab is running.
- The public console has no sign-in. Anyone with its URL can invoke the lab consumers and generate charges.
  Keep the lab temporary; add authentication before shared or production use.
- Some subscriptions refuse the NAT gateway's public IP with `SubscriptionNotRegisteredForFeature ...
  AllowBringYourOwnPublicIpAddress`. In our lab subscription,
  `az feature register --subscription "$SUB" --namespace Microsoft.Network --name AllowBringYourOwnPublicIpAddress`
  was approved at once. Then run `az provider register --subscription "$SUB" -n Microsoft.Network`.

The containers install their Python packages at start, through the NAT gateway. No container registry is needed.
For production, build images instead.

## 1. Deploy

```bash
SUB="<subscription-id>"
RG="rg-ai-gateway-lab"
az group create --subscription "$SUB" -n "$RG" -l uaenorth
./deploy.sh "$SUB" "$RG" uaenorth
```

[`deploy.sh`](../deploy.sh) does what one Bicep run can't:

1. APIM v2 can only be created with public access on. The first run uses `Enabled`; once the private endpoint
   exists, the script disables public access and verifies it **before starting agent setup**.
   If the initial deployment fails or is interrupted, the script attempts to disable public access before exiting.
   If Azure rejects that recovery operation, it reports an error; disable public access before retrying.
2. The Foundry agents get their identities only when they are created. The script starts the
   `job-setup-agents` job (inside the VNet), reads the two IDs from its logs and deploys again so the
   sign-in policy knows them.

Running it again reuses the agent IDs from the last deployment. To pass them yourself, set
`FOUNDRY_AGENT_ID` and `HOSTED_AGENT_ID`.
Use a dedicated resource group for this lab, not a group containing other APIM instances.

## 2. Change the agents

Rerun the setup job after you change the hosted agent code or the prompt agent instructions:

```bash
az containerapp job start --subscription "$SUB" -g "$RG" -n job-setup-agents
az containerapp job logs show --subscription "$SUB" -g "$RG" -n job-setup-agents --container setup --format text
```

## 3. Try it

Open the `consoleUrl` output; no sign-in or administrator consent is needed. Pick a consumer and ask a question,
or run the external app scenarios. The consumers still authenticate to the private APIM gateway.

Run the gateway checks (who are you, call limits, token limits, prompt safety) from inside the VNet:

```bash
az containerapp job start --subscription "$SUB" -g "$RG" -n job-gateway-tests
az containerapp job logs show --subscription "$SUB" -g "$RG" -n job-gateway-tests --container tests
```

See who called and what APIM answered with [`queries/what-happened.kql`](../queries/what-happened.kql) in the
Log Analytics workspace. A new workspace can take about 30 minutes to show the first gateway logs.

## 4. Clean up

The Entra app registrations live outside the resource group. Note them before you delete it:

```bash
az ad app list --filter "startswith(displayName,'AI gateway lab')" --query "[].{name:displayName,id:appId}" -o table
az group delete --subscription "$SUB" -n "$RG"
az ad app delete --id <appId>   # only apps belonging to this lab, not other lab deployments
```

Foundry accounts are soft-deleted. Purge the account if you want to reuse its name.

## Notes

- Bicep doesn't delete what you remove from it. Delete old APIs, operations or policies by hand.
- `networkInjections` on the Foundry account can only be set when the account is created.
- Foundry agent tools (MCP, OpenAPI, A2A) reach the private gateway through the agent subnet only when the project
  has a [capability host](https://learn.microsoft.com/azure/foundry/agents/how-to/tools/toolbox-network-isolation).
  Without it, the prompt agent's MCP call failed with `tool_user_error`.
- The console explicitly disables Container Apps authentication, including on an existing deployment.
  Removing an old auth configuration from Bicep alone would not disable it.
  Older deployments may still have an unused console Entra app registration; deleting it is a separate cleanup step.
- The orders REST API is a mock (`return-response`). Replace it with your own backend.
- `orders-agent` uses the A2A preview API version of APIM. APIM supports the JSON-RPC binding only.
