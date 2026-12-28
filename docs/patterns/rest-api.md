# REST API pattern

Use this pattern for an HTTP API protected by APIM.

## Baseline

Required:

- Choose whether the API is public, subscription-based or identity-based.
- Validate identity for every protected operation.
- Authorize the caller for the API operation.
- Apply a timeout to the backend.
- Preserve or create a correlation ID.
- Record caller, API, status and reason.

Recommended:

- Apply call limits by caller or subscription.
- Validate request and response content against the API contract.
- Use managed identity or Key Vault for backend credentials.
- Add retry rules only to safe operations.
- Alert on `401`, `403`, `429`, timeout and upstream errors.

Optional:

- Add a schema or content-validation policy.
- Add quotas or concurrency limits.
- Add WAF and private connectivity.
- Add caching for safe and cacheable responses.

## Authentication choices

| Choice | Use when |
|---|---|
| Microsoft Entra token | The caller has an identity and can request a scoped access token |
| Subscription key | The platform needs product or application quota separation |
| Key plus token | A stolen key or stolen token alone must not provide access |
| Public access | The endpoint is intentionally anonymous |
| Client certificate | The workload cannot use a supported identity flow |

Do not use a subscription key as the only proof that a caller is allowed to perform an action.

## Policy order

A protected REST API should usually follow this order:

1. Validate identity.
2. Resolve and trace the caller.
3. Authorize the API operation.
4. Validate content.
5. Apply limits.
6. Select and authenticate to the backend.
7. Apply resilience.
8. Record the result.

Keep the product or API policy small. Put shared rules in reusable policy fragments.

## Test cases

| Scenario | Expected result |
|---|---|
| No identity | `401` |
| Invalid identity | `401` |
| Valid identity, no permission | `403` |
| Valid caller under the limit | `2xx` |
| Caller over the limit | `429` |
| Invalid request contract | `400` or documented validation response |
| Backend timeout | Documented timeout response |
| Backend failure | Retry or circuit-breaker behavior completed |

## Known lab behavior

The current lab demonstrates key-only access, key-plus-token access and token-only access. It also demonstrates caller-specific limits and shared API limits. These examples apply to the classic Developer tier tested in December 2026. Test policy behavior again on v2 tiers.
