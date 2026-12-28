# REST API example

This example uses the REST pattern with a protected API.

## Request

```bash
curl "$APIM_URL/orders-api/get-order" \
  -H "Ocp-Apim-Subscription-Key: $APIM_SUBSCRIPTION_KEY"
```

For application authentication, use a Microsoft Entra token:

```bash
curl "$APIM_URL/orders-api/get-order" \
  -H "Authorization: Bearer $ACCESS_TOKEN"
```

## Required behavior

| Result | Meaning |
|---|---|
| `200` | Caller is allowed |
| `401` | Identity or key is missing or invalid |
| `403` | Identity is valid but not authorized |
| `429` | Caller exceeded the call limit |
| `5xx` | Backend or gateway dependency failed |

For a protected production API, prefer an Entra token or managed identity and use a subscription key only for product or quota separation.
