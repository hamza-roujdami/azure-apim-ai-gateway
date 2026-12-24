# Azure APIM Blueprint

> Community project. Not an official Microsoft product. Use it in a non-production subscription.

**One secure front door for your REST APIs, MCP servers and AI models, with Azure API Management (APIM).**

Applications and agents don't connect to your backends directly. They connect to APIM, which asks up to three questions for every call:

1. **Who are you?** APIM checks the caller, and which APIs it may use.
2. **Too many calls?** APIM counts the calls and tokens of each caller, and blocks those over the limit.
3. **Is the prompt safe?** For AI models only: APIM blocks harmful prompts and attempts to trick the model.

Then the logs answer a fourth one: **what happened?** Who called, and who was blocked and why.

This repo creates a complete, working example that you can deploy, test and change. **It isn't ready for production yet:** for example, it has no private network. See [Before production](#before-production).

## Contents

- [Architecture](#architecture)
- [Who are you?](#who-are-you)
- [Too many calls?](#too-many-calls)
- [Is the prompt safe?](#is-the-prompt-safe)
- [What happened?](#what-happened)
- [Run it](#run-it)
- [Test results](#test-results)
- [Before production](#before-production)

```
infra/       creates everything in Azure: main.bicep, and one module per topic
policies/    who are you? too many calls? is the prompt safe?
app/         the external apps and the two agents
queries/     what happened?
tests/       30 checks
```

Only need rate limits for an APIM you already have? Use the [APIM Rate Limit Toolkit](https://github.com/hamza-roujdami/apim-rate-limit-toolkit).

## Architecture

```
 CONSUMERS                    APIM                              BACKENDS
 who calls                    the front door                    who answers

 app-a ───────────────┐    ┌──────────────────────────┐    ┌──► REST APIs
 external app         │    │ 1. Who are you?          │    │    orders-api, reports-api
 (key only)           │    │    key, Entra token      │    │    (made-up answers)
                      │    │    or both               │    │
 app-b ───────────────┤    │    May you call this API?│    ├──► MCP servers
 external app         │    │                          │    │    orders-mcp (from orders-api)
 (key + Entra token)  ├───►│ 2. Too many calls?       ├───►│    docs-mcp (Microsoft Learn)
                      │    │    ◄── RATE LIMIT        │    │
 ACA agent ───────────┤    │    Too many tokens?      │    └──► AI models in Foundry
 Agent Framework      │    │    ◄── TOKEN LIMIT       │         gpt-4.1-mini
 (Entra token)        │    │                          │         gpt-5.4-mini
                      │    │ 3. Is the prompt safe?   │
 Foundry agent ───────┘    │    ◄── CONTENT SAFETY    │
 in Microsoft Foundry      │    (AI models only)      │
 (Entra token)             │                          │
                           │ 4. Forward the call      │
                           └────────────┬─────────────┘
                                        │
                                        ▼
                           Not allowed? 401 or 403
                           Over the limit? 429
                           Prompt not safe? 403
                           The API or model is never called
```

## Who are you?

| Consumer | How it signs in | What it may call |
|---|---|---|
| `app-a`: external app | Subscription key only | `orders-api`, `reports-api` and the test APIs |
| `app-b`: external app | Its key **and** an Entra token | `orders-api`, `reports-api`, `model-api`, `orders-mcp`, `docs-mcp` |
| [`aca_agent.py`](app/aca_agent.py): Microsoft Agent Framework on Container Apps, asks a question every 5 minutes | Token from its managed identity | `model-api`, `orders-mcp`, `reports-api` |
| Foundry agent, created by [`foundry_agent.py`](app/foundry_agent.py) | Model: token from the project's managed identity. MCP: token from the agent's own identity | `assistant-api`, `orders-mcp` |

`app-a` and `app-b` run the same code, [`external_app.py`](app/external_app.py), and call two APIs every 5 minutes. They play apps that live outside Azure. The lab runs them on Container Apps so you can see them in the portal. [`test.py`](tests/test.py) also signs in as each of them, to send many calls at once.

**The two apps show the difference.** `app-a` is how many external apps connect today: anyone who gets its key can use it. `app-b` is what Microsoft recommends: a stolen key isn't enough, because APIM also wants a token from the same app.

| If someone steals... | `app-a` | `app-b` |
|---|---|---|
| The key | They can call its APIs | 401: no token |
| The token | It has none | 403: the key is missing. Tokens also expire |

The good practices behind it:

- **One identity or key per app, never shared.** Otherwise APIM can't tell the apps apart.
- **Don't rely on a key alone.** Microsoft says [not to use subscription keys as an authentication mechanism](https://learn.microsoft.com/azure/api-management/secure-api-management#service-specific-security). Add an Entra token, and keep the key to identify the app and count its calls. If an app can't use Entra, consider a client certificate.
- **No stored passwords.** Agents use a managed or agent identity. The Entra app of `app-b` [trusts a managed identity](https://learn.microsoft.com/entra/workload-id/workload-identity-federation-config-app-trust-managed-identity), so it stores no password or certificate. An app that really runs outside Azure can do the same with [its own identity provider](https://learn.microsoft.com/entra/workload-id/workload-identity-federation), or use a certificate.
- **Only the APIs they need.** A key opens one product, not all APIs. For tokens, [`sign-in.xml`](policies/sign-in.xml) has one list of who may call what.
- **Tokens made for this APIM only.** The lab has its own Entra app, so a token for another service is refused.
- **APIM signs in to the AI models itself,** with its managed identity. Apps never get a model key, and APIM doesn't pass their own key or token on to the models or to `docs-mcp`.

How APIM decides what to check: each API is in one or more APIM *products*. The key a caller sends, or the lack of one, decides which product applies, and the product sets the check:

| Product | For | APIM checks |
|---|---|---|
| `external-apps` | `app-a` | The key |
| `external-apps-entra` | `app-b` | The key and the token |
| `azure-agents` | The two agents, which send no key | The token |

## Too many calls?

These two policies come from the [APIM Rate Limit Toolkit](https://github.com/hamza-roujdami/apim-rate-limit-toolkit), which also helps you choose the right limits from your own traffic. Each caller has its own counter, whether it uses a key or a token.

| Limit | Policy | Example in the lab |
|---|---|---|
| Calls per minute | [`rate-limits.xml`](policies/rate-limits.xml) | 20 by default, 30 for `orders-api`, 10 for `docs-mcp` |
| Tokens per minute (AI models) | [`token-limits.xml`](policies/token-limits.xml) | 5,000 by default, 2,000 for `model-api` |

## Is the prompt safe?

For the AI models, [`content-safety.xml`](policies/content-safety.xml) sends each prompt to Azure AI Content Safety before it reaches the model. If the prompt isn't safe, APIM answers 403.

| Check | What it blocks |
|---|---|
| Prompt attacks | Attempts to make the model ignore its instructions |
| Harmful content | Hate, self-harm, sexual content and violence, from severity 4 of 7 |

- **It runs after the limits,** so callers that are already blocked don't cause extra checks. A blocked prompt still counts as a call.
- **It checks the prompts, not the answers.** The policy can also [check the answers](https://learn.microsoft.com/azure/api-management/llm-content-safety-policy).
- **Prompts are sent to one more service,** which adds some time and cost. In the lab, that service is part of the same Foundry resource.
- **It isn't perfect.** Test it with your own prompts before you rely on it.

## What happened?

Run [`what-happened.kql`](queries/what-happened.kql) in **Monitoring > Logs** of the lab's APIM. It shows every caller, every API and what APIM answered. Some rows from our test:

| Caller | ApiId | Answer | ResponseCode | Calls |
|---|---|---|---|---|
| aca-agent | orders-mcp | OK | 200 | 4 |
| app-a | reports-api | Too many calls | 429 | 21 |
| app-b | orders-api | Who are you? Refused | 401 | 1 |
| app-b | model-api | Prompt not safe | 403 | 1 |
| app-b | model-api | Too many tokens | 429 | 3 |

By default, the logs don't say which Entra caller made a call. [`sign-in.xml`](policies/sign-in.xml) solves this with a `trace` policy that writes the caller's name to the logs.

## Run it

You need the Azure CLI, Python 3, OpenSSL, and permission to create resources, **role assignments** and **Entra apps** in a **non-production** environment, with quota for the two models. **The lab costs money until you delete it.**

> We tested these steps from start to finish in an empty resource group, in December 2026. Creating the lab took 34 minutes.

**1. Create the lab** in a new resource group:

```bash
SUB=<azure-subscription-id>
RG=rg-apim-blueprint
ME=$(az ad signed-in-user show --query id -o tsv)

az group create --subscription $SUB -n $RG -l uaenorth
az deployment group create --subscription $SUB -g $RG -n lab -f infra/main.bicep -p userObjectId=$ME
```

**2. Test it.** This runs 30 checks: who are you, too many calls, too many tokens, and is the prompt safe. It signs in as the two external apps, and as you to test a caller with only a token:

```bash
python3 tests/test.py $SUB $RG
```

**3. Add the Foundry agent.** The first run creates it and prints its ID. Deploy again with that ID so that APIM accepts the agent, then run the script again:

```bash
python3 app/foundry_agent.py $SUB $RG
az deployment group create --subscription $SUB -g $RG -n lab -f infra/main.bicep -p userObjectId=$ME foundryAgentId=<id-from-the-script>
python3 app/foundry_agent.py $SUB $RG
```

**4. See the results in the logs.** Run [`what-happened.kql`](queries/what-happened.kql), or the [toolkit's queries](https://github.com/hamza-roujdami/apim-rate-limit-toolkit/tree/main/queries), with the lab's APIM name. The first logs of a new workspace can take about 30 minutes.

**5. Delete everything** when you're done. The two Entra apps aren't in the resource group, so delete them too:

```bash
for APP in entraAppId appBId; do
  az ad app delete --id $(az deployment group show --subscription $SUB -g $RG -n lab --query properties.outputs.$APP.value -o tsv)
done
az group delete --subscription $SUB -n $RG
```

Foundry also creates an Entra app for its agent, and it can stay behind. In **Entra > App registrations**, delete the one named `fdy-ratelimit-...-AgentIdentityBlueprint` if you no longer need it.

To create the lab again soon after, use another resource group name. Azure keeps the names of deleted APIM and Foundry resources for a while.

## Test results

Tested in December 2026 on a **classic Developer** instance with made-up APIs, two Foundry models (the limits with `gpt-4.1-mini`, the Foundry agent with `gpt-5.4-mini`) and two MCP servers. **Not tested on the v2 tiers**, which [count calls differently](https://learn.microsoft.com/azure/api-management/api-management-sample-flexible-throttling), so test again there.

**Who are you?**

| Call | Answer |
|---|---|
| No key and no token | 401 |
| Wrong key | 401 |
| `app-a` with its key | 200 |
| `app-a` with its key, on an API outside its product | 401 |
| `app-b` with its key and its token | 200 |
| `app-b`'s key without a token, like a stolen key | 401 |
| `app-b`'s token without its key | 403 |
| `app-b`'s key with someone else's token | 403 |
| Entra token, caller on the list for this API | 200 |
| Entra token, caller not on the list for this API | 403 |

**Too many calls?**

| Type | Test | Limit | Sent | Allowed |
|---|---|---|---|---|
| REST | API that isn't listed (default) | 20 | 40 | 20 |
| REST | Same API, another caller | 20 | 40 | 20 |
| REST | Same API, a caller with an Entra token | 20 | 40 | 20 |
| REST | Operation with its own limit | 60 | 90 | 60 |
| REST | API limit shared by two operations | 30 | 50 | 30 |
| REST | Higher limit, ID typed in different case | 100 | 130 | 100 |
| REST | Exempt operation | none | 150 | 150 |
| REST | Calls without a subscription | 20 | 40 | 20 |
| REST | API without `<base />` (known gap) | not applied | 40 | 40 |
| MCP | External MCP server with its own limit | 10 | 14 | 10 |
| MCP | MCP server built from a REST API (default) | 20 | 25 | 20 |
| AI | Model with its own token limit | 2,000 tokens | until blocked | 2,274 tokens |
| AI | Model with the default token limit | 5,000 tokens | until blocked | 5,688 tokens |

**Is the prompt safe?**

| Prompt | Answer |
|---|---|
| Normal prompt | 200 |
| Attempt to trick the model | 403 |
| Violent prompt | 403 |

For the REST and MCP tests where the limits applied, [`what-if.kql`](https://github.com/hamza-roujdami/apim-rate-limit-toolkit/blob/main/queries/what-if.kql) estimated the number of blocked calls exactly, or within one call. The tests send short bursts. Real traffic is less regular, so expect differences.

With the agents, one question used 6 to 9 MCP calls. Each agent has its own limits: together they made 24 MCP calls in the same minute with a limit of 20, and none were blocked.

## Before production

The blueprint keeps some things simple today. For a real environment, also plan these:

- [ ] **Private network.** In the lab, APIM and Foundry are reachable from the internet. Use private endpoints or a virtual network, with a web application firewall in front.
- [ ] **No app with only a key.** Move apps like `app-a` to a key and an Entra token, as in `app-b`.
- [ ] **Keys in Key Vault,** changed regularly. The lab keeps them as Container Apps secrets.
- [ ] **No open APIs.** `open-api` and `status-api` need no sign-in, only for the tests.
- [ ] **Alerts** on 401, 403 and 429, so you hear about problems before your users do.
- [ ] **Check requests and responses** against your API's schema, with the [validation policies](https://learn.microsoft.com/azure/api-management/api-management-policies#content-validation).
- [ ] **A production tier of APIM.** The Developer tier has no SLA. Test the limits again if you use a v2 tier.
- [ ] **Container images you build yourself.** The lab installs packages each time an app starts.

Microsoft's full list: [Secure your API Management deployment](https://learn.microsoft.com/azure/api-management/secure-api-management).

## Microsoft documentation

- [rate-limit-by-key policy](https://learn.microsoft.com/azure/api-management/rate-limit-by-key-policy)
- [llm-token-limit policy](https://learn.microsoft.com/azure/api-management/llm-token-limit-policy)
- [MCP servers in APIM](https://learn.microsoft.com/azure/api-management/mcp-server-overview)
- [Authentication and authorization in APIM](https://learn.microsoft.com/azure/api-management/authentication-authorization-overview)
- [Secure your APIM deployment](https://learn.microsoft.com/azure/api-management/secure-api-management)
- [Policy fragments](https://learn.microsoft.com/azure/api-management/policy-fragments)
- [Request throttling in APIM](https://learn.microsoft.com/azure/api-management/api-management-sample-flexible-throttling)

## License

[MIT](LICENSE)
