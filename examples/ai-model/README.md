# AI model example

This example targets the customer starter, which has not yet been tested end to end. Use it only after that deployment is available.

## Request

```bash
curl "$APIM_URL/ai/chat/completions" \
  -H "Authorization: Bearer $ACCESS_TOKEN" \
  -H "Ocp-Apim-Subscription-Key: $APIM_SUBSCRIPTION_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "chat-model",
    "messages": [{"role":"user","content":"Say hello."}],
    "max_tokens": 20
  }'
```

Set `APIM_URL` to the gateway URL and `ACCESS_TOKEN` to an access token for the configured APIM audience. Set `APIM_SUBSCRIPTION_KEY` to the starter application's key. If subscription keys are disabled, omit that header. Replace `chat-model` if you chose a different deployment name. Keep keys and tokens out of logs.

## Required behavior

| Result | Meaning |
|---|---|
| `200` | Caller is allowed and the model answered |
| `401` | Identity is missing or invalid |
| `403` | Identity is valid but is not allowed |
| `429` | Call or token limit reached |
| `5xx` | APIM or upstream dependency failed |

## Recommended before production

- Use managed identity for the application or agent.
- Put application-specific authorization in the caller allowlist.
- Set call and token limits from measured traffic.
- Decide fail-open or fail-closed behavior for content safety.
- Redact secrets and sensitive values from logs.
- Test streaming separately.
