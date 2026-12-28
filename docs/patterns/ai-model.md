# AI model pattern

Use this pattern for AI model endpoints exposed through APIM.

## Baseline

Required:

- Authenticate the application or agent.
- Authorize access to the model or deployment.
- Use managed identity for the gateway-to-model connection.
- Apply a backend timeout.
- Record model, deployment, caller and status.

Recommended:

- Apply call and token limits.
- Emit token usage metrics.
- Add prompt safety for the model's risk profile.
- Filter secrets and highly sensitive values.
- Alert on authorization failures, limit responses and latency.

Optional:

- Semantic caching
- Model routing or load balancing
- Response safety
- PII filtering
- Per-user or per-agent budgets
- Streaming-specific checks

## Policy order

For a chat-completions style endpoint:

1. Validate caller identity.
2. Resolve and trace the caller.
3. Authorize the deployment.
4. Apply call and token limits.
5. Check prompt safety.
6. Apply caching, routing or load balancing.
7. Send the request to the model with managed identity.
8. Record usage and result.

The provider-facing route should not receive the caller's APIM subscription key or application token.

## Limits

Use:

- Call limits for abusive or accidental bursts.
- Token limits for cost and capacity.
- Concurrency limits for hot or expensive deployments.
- Longer-term budgets for a product or environment.

The limit that crosses a token budget may still receive a result in some provider and policy combinations. Define the desired behavior and test it rather than assuming blocked calls have no upstream cost.

## Safety

Prompt and response checks add latency and cost. Separate required safety controls from optional checks.

Test:

- Normal prompts
- Prompt-injection attempts
- Harmful content
- Sensitive data
- Model or policy false positives
- Degraded safety-service behavior

Document what the policy does and does not protect.

## Test cases

| Scenario | Expected result |
|---|---|
| Valid caller under limits | Model result |
| Invalid or missing identity | `401` |
| Valid caller without model permission | `403` |
| Call limit exceeded | `429` |
| Token budget exceeded | `429` according to tested policy behavior |
| Unsafe prompt | Documented `403` or gateway decision |
| Safety service unavailable | Documented fail-open or fail-closed behavior |
| Backend timeout | Documented timeout response |

## Known lab behavior

The lab uses managed identity for model access and demonstrates prompt safety. It has tested classic Developer behavior for call and token limits. Streaming and v2 tiers remain untested here.
