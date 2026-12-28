# Policy catalog

This catalog describes desired controls by behavior. The names below are conceptual labels, not necessarily implemented APIM policies or available fragments. See [Existing lab policies](#existing-lab-policies) for what is actually included.

## Identity

| Policy | Level | Use |
|---|---|---|
| `identity.jwt` | Required for protected APIs | Validate issuer, audience and tenant before authorization |
| `identity.managed` | Required for Azure-to-Azure callers | Use managed identity for the gateway and agents |
| `identity.subscription` | Recommended for external products | Identify the product or application, but do not treat a key as the only authentication mechanism |
| `identity.caller-name` | Recommended | Write a stable caller name to traces and logs |

Subscription keys identify a subscription and support quota or access separation. Use a JWT or another strong identity mechanism when the caller performs an authenticated action.

## Authorization

| Policy | Level | Use |
|---|---|---|
| `authorization.api` | Required for protected APIs | Allow named callers or roles on named APIs |
| `authorization.tool` | Required for MCP tools | Allow a caller only to discover or invoke approved tools |
| `authorization.backend` | Required | Give APIM an identity that is limited to the required upstream permissions |

## Traffic

| Policy | Level | Use |
|---|---|---|
| `traffic.rate` | Recommended | Limit calls by authenticated caller or subscription |
| `traffic.tokens` | Recommended for AI models | Limit input and output tokens by caller or deployment |
| `traffic.concurrency` | Optional | Limit concurrent model or tool requests |
| `traffic.quota` | Optional | Set a longer-term budget or product quota |

A call limit and a token limit solve different problems. Apply both only after measuring normal and burst traffic.

Test limit behavior in short bursts and allow limits to recover before the next scenario.

## Safety

| Policy | Level | Use |
|---|---|---|
| `safety.prompt` | Optional | Check AI prompts before the model |
| `safety.output` | Optional | Check model output before returning it |
| `privacy.pii` | Optional | Detect or mask sensitive data based on the workload |
| `privacy.secret` | Optional | Prevent credentials or secrets from being sent to a tool or model |

Safety controls add cost and latency. They are not perfect and should be tested with representative data and threat cases.

## Resilience

| Policy | Level | Use |
|---|---|---|
| `resilience.timeout` | Required | Bound upstream waits |
| `resilience.retry` | Recommended | Retry only safe, retryable operations |
| `resilience.circuit` | Optional | Stop repeated calls to a failed dependency |
| `resilience.fallback` | Optional | Return a documented degraded result |

Do not retry MCP operations, model requests or mutations without checking idempotency and provider behavior.

## Observability

| Policy | Level | Use |
|---|---|---|
| `observability.correlation` | Required | Preserve or create a request correlation ID |
| `observability.caller` | Recommended | Record a stable caller name or ID |
| `observability.policy` | Recommended | Record policy decisions and reasons |
| `observability.tokens` | Recommended for AI | Record model, deployment and token usage |
| `observability.alert` | Recommended | Alert on authorization failures, limits and upstream errors |

Do not log tokens, secrets or full sensitive prompts unless the organization has an approved purpose, retention and access model.

## Existing lab policies

The optional lab currently demonstrates these policy files:

| File | Catalog behavior |
|---|---|
| `policies/sign-in.xml` | Identity, caller name and API authorization |
| `policies/rate-limits.xml` | Call limits |
| `policies/token-limits.xml` | Token limits |
| `policies/content-safety.xml` | Prompt safety |

The lab also records policy decisions and caller names in gateway logs.
