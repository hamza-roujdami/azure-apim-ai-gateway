# Customer starter deployment (not yet live-tested)

This experimental deployment is intended to create an AI model gateway in a resource group. It has not yet been deployed or tested end to end. Do not use it as a production deployment.

It includes:

- Azure API Management
- Log Analytics diagnostics
- One Foundry AI model deployment
- Managed identity from APIM to Foundry
- Call limits
- Token limits
- Optional prompt safety
- Optional subscription keys
- Microsoft Entra token validation and one authorized caller

## Before deployment

Confirm:

- Subscription and resource group
- Region
- APIM SKU
- Publisher details
- Model name and version
- Quota
- Whether subscription keys are required
- An Entra application representing the gateway and its token audience
- The Entra object ID of the caller allowed to use the API
- Whether prompt safety is required

Azure resources cost money. Preview, what-if and deployment changes require explicit approval.

## Build

```bash
az bicep build --file infra/reference.bicep --stdout >/dev/null
```

## Preview

```bash
SUB=<subscription-id>
RG=<resource-group>
AUDIENCE=<gateway-token-audience>
CALLER_OBJECT_ID=<allowed-caller-object-id>

az deployment group what-if \
  --subscription "$SUB" \
  --resource-group "$RG" \
  --template-file infra/reference.bicep \
  --parameters @infra/reference.parameters.json \
  --parameters jwtAudience="$AUDIENCE" allowedCallerObjectId="$CALLER_OBJECT_ID"
```

## Deploy

```bash
az deployment group create \
  --subscription "$SUB" \
  --resource-group "$RG" \
  --name ai-gateway \
  --template-file infra/reference.bicep \
  --parameters @infra/reference.parameters.json \
  --parameters jwtAudience="$AUDIENCE" allowedCallerObjectId="$CALLER_OBJECT_ID"
```

Always pass `--subscription`. Do not print subscription keys or access tokens.

## Entra authentication

Provide `jwtAudience` and `allowedCallerObjectId` when deploying. The template requires both values and validates Entra tokens against the tenant and audience. The caller's `oid` claim must match the configured object ID.

The checked-in parameters require an APIM subscription key as well as a token. The key is an additional access control, not a replacement for authentication; it is not bound to a specific Entra identity. Set `requireSubscriptionKey` to `false` for token-only access. This starter is designed for one caller; extend and test its authorization before adding more callers.

For a stronger design:

- Use one application or managed identity per caller.
- Require both a subscription key and Entra token only if key and identity separation is needed.
- Use managed identity for Azure-hosted agents.
- Do not store application secrets in source control or deployment parameters.

## Test

See [the AI model example](../examples/ai-model/).

The first test should verify:

- Valid caller gets `200`
- Missing token gets `401`
- Wrong audience or tenant gets `401`
- Unauthorized caller gets `403`
- Call limit produces `429`
- Token limit produces `429`
- Unsafe prompt behavior is documented
- Downstream errors are observable

## Production checklist

- [ ] Use a production or v2 APIM tier only after testing tier-specific behavior
- [ ] Add private connectivity
- [ ] Add WAF or application gateway if internet exposure is required
- [ ] Store secrets in Key Vault
- [ ] Add caller authorization
- [ ] Set limits from measured traffic
- [ ] Add schema validation
- [ ] Configure retries and timeouts
- [ ] Configure alerts
- [ ] Redact sensitive prompts and answers
- [ ] Add deployment rollback and ownership
