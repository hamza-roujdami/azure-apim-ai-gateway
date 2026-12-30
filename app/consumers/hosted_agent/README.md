# Foundry hosted agent through APIM

This example hosts a Microsoft Agent Framework agent on the Foundry Responses
protocol. Its model uses the Responses API; its orders function and one
allowlisted MCP tool are invoked by the agent process. All three send an Entra
bearer token for the same explicitly configured APIM audience. In the lab, the
`job-setup-agents` job ([`setup_agents.py`](../setup_agents.py)) deploys it as
`orders-hosted-agent` with the variables below.

## Required configuration

Set these variables on the hosted agent version. The paths are examples only;
use the paths actually configured on your gateway.

| Variable | Meaning | Example |
|---|---|---|
| `APIM_GATEWAY_URL` | HTTPS gateway origin, no path | `https://gateway.example` |
| `APIM_TOKEN_AUDIENCE` | Entra resource identifier accepted by APIM, without `/.default` or a trailing slash | `api://gateway-app-id` |
| `MODEL_DEPLOYMENT` | Deployment name for a tool-calling Responses model | `gpt-4.1` |
| `APIM_MODEL_BASE_PATH` | Gateway path ending at the OpenAI v1 base; the SDK adds `/responses` | `/model-api/openai/v1` |
| `APIM_ORDERS_PATH` | Gateway path for the orders list GET operation | `/orders-api/list-orders` |
| `APIM_MCP_PATH` | Gateway path for the streamable HTTP MCP endpoint | `/orders-mcp/mcp` |
| `APIM_MCP_TOOL_NAME` | Exact name of the one MCP tool to expose | `get_order` |

Paths must start with `/` and cannot contain escapes, queries, fragments or
dot segments. The gateway must accept the same audience for all three APIs,
authorize the **agent instance identity**, and not require APIM subscription
keys for these calls. APIM must also be configured to reach and authenticate
to its backends. The root [`deploy.sh`](../../../deploy.sh) provisions these prerequisites
and authorizes the agent identity in the lab. Only connect to
a trusted gateway and trusted MCP server; tool descriptions and results are
untrusted input. The orders function and allowed MCP tool should be read-only.

Choose an available deployment that supports Responses and function calling.
The lab's model deployments are configured in [`main.bicep`](../../../main.bicep);
the setup job passes the deployment name to the hosted agent.

Foundry supplies `IDENTITY_ENDPOINT` and `IDENTITY_HEADER` to the hosted
container. Do not set or print these values yourself in production.
`ManagedIdentityCredential()` uses that token service without a client ID,
selecting the current agent instance identity. The project managed identity
is not available to the hosted code. A missing token service or failed
token request fails closed; there is no developer credential fallback.
The OpenAI SDK's `api_key` argument receives a callable that returns this
short-lived bearer token, **not an API key**.

Use Python 3.13 for the source-code runtime and `main.py` as the entry point.
Configure `PYTHONNOUSERSITE=1` in the hosted environment. `PORT` is optional;
the Responses host defaults to 8088. `FOUNDRY_PROJECT_ENDPOINT` is injected by
Foundry but is not used for model routing in this example.

## Offline tests

From the repository root, with Python 3.13 installed:

```sh
python3.13 -m venv app/consumers/hosted_agent/.venv
app/consumers/hosted_agent/.venv/bin/python -m pip install -r app/consumers/hosted_agent/requirements.txt
app/consumers/hosted_agent/.venv/bin/python -m unittest discover -s app/consumers/hosted_agent -p 'test_*.py' -v
```

Tests use an in-memory APIM/MCP transport and a loopback simulation of the
Foundry token service. They make no Azure or model calls. The real Azure
Identity credential is exercised against that simulation.

## Limitations

- The hosted agent has been deployed and invoked in the private UAE North lab,
  returning orders through APIM. The root deployment provides the networking,
  DNS, gateway policies and identities; this folder alone does not.
  See the root [tested scope and remaining limits](../../../README.md#what-is-tested).
- The hosting adapter is a release candidate. The tested MCP SDK emits a
  deprecation warning about its legacy ping API. Review compatibility before
  upgrading dependencies. In-flight background Responses are not configured
  for durable crash recovery.
- The Responses host may return HTTP 200 with a response whose `status` is
  `failed`; clients must inspect the response status and error.
- This is a lab example, not a production security boundary. Protect the
  agent endpoint, limit access to the agent identity and tools, and review
  telemetry settings. Do not enable HTTP body or credential logging; report
  and MCP results may be sensitive.

References: [Framework hosted agents](https://learn.microsoft.com/azure/foundry/how-to/develop/framework-hosted-agents),
[hosted-agent token service](https://learn.microsoft.com/azure/foundry/agents/concepts/hosted-agent-token-service),
[local MCP tools](https://learn.microsoft.com/agent-framework/agents/tools/local-mcp-tools),
and [OpenAI Responses client](https://learn.microsoft.com/agent-framework/integrations/by-component/model-providers/openai).
