# Enterprise AI gateway with Azure API Management

To build AI systems and applications, field engineers (FDEs) need access to **models, tools and agents**.
Platform teams need a simple way to provide that access with the right security, policies and visibility.

This community reference shows how to use **Azure API Management as an AI gateway** for both teams—with
a private, deployable lab to try the scenarios end to end.

> Community project, MIT license. Not an official Microsoft product, and not production-ready as is.

## How it works

```text
  API consumers                   AI gateway (Azure APIM)             Backends
  ─────────────                   ───────────────────────             ────────
  Foundry prompt agent    ─┐      Model APIs                     ┌─> AI models
  Foundry hosted agent    ─┤      REST APIs and MCP servers      ├─> REST APIs / MCP servers
  Agent on Container Apps ─┼────> A2A agent APIs ────────────────┤
  External app            ─┘                                    └─> Agents

                                 Policies: authentication · authorization
                                 request / token limits · content safety
                                 Diagnostics: logs · token usage
```

API consumers call APIs exposed by the APIM gateway rather than calling backend services directly.
Every consumer has its own identity. Gateway policies check who is calling, which APIs they may use,
and how much they may use. APIM calls the model backend with **its own** managed identity, so no consumer
ever holds a model key. In this lab, the orders REST API is mocked inside APIM rather than using a separate backend.

## Private network

The lab deploys to **UAE North** by default: one VNet, separate subnets for APIM integration, private
endpoints, Foundry agents, consumers and the console. APIM and Foundry have public network access disabled.
Private DNS resolves their endpoints; the consumers run in an internal Container Apps environment.

The Chainlit console is the only public application endpoint and **does not require sign-in**.
Anyone with its URL can invoke the lab consumers and generate model charges. Use it only as a temporary
lab; add authentication before exposing it for shared or production use.

A NAT gateway provides outbound internet access for package downloads and the Microsoft Learn MCP server; this is not an
internet-isolated deployment. Global Standard model processing can occur outside the deployment region.

## Consumers and how they sign in

| Consumer | Calls | Credential sent to APIM | Microsoft guidance it follows |
|---|---|---|---|
| Foundry prompt agent | Model, MCP | Project managed identity (model), agent identity (MCP) | [Bring your own AI gateway](https://learn.microsoft.com/azure/foundry/agents/how-to/ai-gateway), [Agent identity](https://learn.microsoft.com/azure/foundry/agents/concepts/agent-identity) |
| Foundry hosted agent | Model, REST, MCP | Agent instance identity | [Hosted agents](https://learn.microsoft.com/azure/foundry/agents/concepts/hosted-agents) |
| Agent Framework agent on Container Apps | Model, REST, MCP | Managed identity | [Managed identities in Container Apps](https://learn.microsoft.com/azure/container-apps/managed-identity) |
| External app (simulated on Container Apps) | Model, embeddings, REST, MCP, agent (A2A) | Entra app token **and** APIM subscription key | [Protect an API with Entra ID](https://learn.microsoft.com/azure/api-management/api-management-howto-protect-backend-with-aad) |

The external app stands for an application outside Azure. Here it runs inside the VNet, because the gateway
is private. A real external app needs private connectivity (VPN or ExpressRoute) and a certificate or its own
platform's workload identity instead of a managed identity.

## Gateway policies: what is required and what is optional

| Need | Policy | Required? |
|---|---|---|
| Who are you, and may you call this API? | [`sign-in.xml`](gateway/policies/sign-in.xml) (`validate-azure-ad-token`) | Required |
| Fair use: calls per caller | [`rate-limits.xml`](gateway/policies/rate-limits.xml) (`rate-limit-by-key`) | Required |
| Cost control: tokens per caller | [`token-limits.xml`](gateway/policies/token-limits.xml) (`llm-token-limit`) | Baseline for chat model APIs; not applied to embeddings |
| Prompt safety | [`content-safety.xml`](gateway/policies/content-safety.xml) (`llm-content-safety`) | Optional: adds latency and cost |
| Backend credentials | `authentication-managed-identity` in the model APIs | Required |
| Who called and what APIM answered | [`queries/what-happened.kql`](queries/what-happened.kql) | Recommended |

[`gateway.xml`](gateway/policies/gateway.xml) is the all-APIs policy that runs sign-in, then the rate limits.
These are the lab's policy choices, not universal APIM requirements. Content safety is enabled on the chat
model APIs; omit its fragment if it is not needed.

## Deploy

Clone the repository and complete the [prerequisites and cost notes](infra/README.md#before-you-start) first.

```bash
az group create --subscription <subscription-id> -n rg-ai-gateway-lab -l uaenorth
./deploy.sh <subscription-id> rg-ai-gateway-lab uaenorth
```

The script deploys and turns off APIM public access before creating the Foundry agents, then adds their
identities to the sign-in policy. Details and clean-up are in [`infra/README.md`](infra/README.md).

## What is tested

- **Offline:** Bicep builds; contract checks for the network, gateway, Foundry, ingress and policies; unit tests
  for the consumers, the agent setup job and the console.
- **Live, private Standard v2 lab:** sign-in and authorization for every consumer, rate limits, MCP call counting,
  token limits, prompt safety, Foundry agents through APIM. See [`tests/test.py`](tests/test.py).
- **Browser:** all four consumers answered through the anonymous console. The external app completed its REST,
  Responses, embeddings, MCP and A2A scenarios.
- **Good to know:** on v2 tiers, rate and token limits are approximate. In our lab more calls than the limit got
  through before APIM answered 429. Don't use them as exact quotas.
- **Not yet tested live:** streaming answers, other model formats (Anthropic, Vertex AI), several regions, a real
  app outside Azure over VPN or ExpressRoute, and a fresh deployment of the current reorganized templates and
  script into an empty resource group.

## Repository

The code separates platform, gateway and consumers. [`main.bicep`](main.bicep) deploys all three.

| Path | Layer | What it holds |
|---|---|---|
| [`infra/`](infra/README.md) | Platform | Azure resources only: network, APIM, Foundry and models, identities, Container Apps environments |
| [`gateway/`](gateway/) | Gateway | APIM configuration: `models.bicep`, `tools.bicep` (REST and MCP), `agents.bicep` (A2A), `policies.bicep`, `products.bicep`, and the policy XML in `policies/` |
| [`app/`](app/) | Consumers | Foundry connections, the consumers in `consumers/`, the Chainlit console in `ui/` |
| [`queries/`](queries/) | Operations | Log Analytics query: every caller and what APIM answered |
| [`tests/`](tests/) | | Offline checks, and the live gateway checks that run inside the VNet |

## APIM terms used here

- **API** and **operation**: the contract consumers call. Models: `model-api`, `assistant-api` (for Foundry
  agents), `embeddings-api`. REST: `orders-api` (mocked by a policy). MCP servers: `orders-mcp`, `docs-mcp`.
  Agent: `orders-agent`, an [A2A agent API](https://learn.microsoft.com/azure/api-management/agent-to-agent-api)
  in front of the Agent Framework agent.
- **Backend**: the service APIM calls. Here: Foundry for models, Content Safety, Microsoft Learn for `docs-mcp`,
  and the agent on Container Apps for `orders-agent`.
- **MCP server**: `orders-mcp` is built from `orders-api`. `docs-mcp` passes calls through to an existing MCP server.
- **Product**: a group of APIs. `external-apps` (subscription key and Entra token, approval required) and
  `azure-agents` (Entra token only, no subscription).
- **Subscription**: a key for a product. It identifies an app, not a user. It does not replace a token.
- **Policy fragment**: reusable policy XML (`sign-in`, `rate-limits`, `token-limits`, `content-safety`).

[MIT license](LICENSE) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)
