# Adoption guide

Adopt APIM in stages. Do not add every policy before you understand the application.

## 1. Define the workload

Record:

- API or tool protocol
- Caller types
- Required identity
- Public, private or hybrid exposure
- Data sensitivity
- Availability target
- Expected calls and burst shape
- AI token budget, where applicable

## 2. Start from a pattern

| Workload | Pattern |
|---|---|
| HTTP API | [REST API](patterns/rest-api.md) |
| MCP tools | [MCP](patterns/mcp.md) |
| AI model | [AI model](patterns/ai-model.md) |

The pattern defines a baseline. It does not define every production requirement.

## 3. Apply controls by level

### Required

Only controls that protect the gateway and all callers:

- Identity or explicit public-access decision
- Caller and correlation information
- Authorization for non-public APIs
- Baseline backend timeout
- Diagnostics

### Recommended

Controls that most managed platforms use:

- API or tool-specific limits
- Managed identity to the backend
- Secrets in Key Vault
- Schema validation
- Retry and circuit-breaker rules
- Alerting

### Optional

Controls added for a specific workload or risk:

- Prompt safety
- Output safety
- PII or secret filtering
- Semantic caching
- Model routing and load balancing
- Private endpoints

Do not enable a control without a test and an owner.

## 4. Test behavior

Test:

- Valid callers
- Missing or invalid credentials
- Unauthorized callers
- Limit boundaries
- Limit recovery
- Backend timeouts and failures
- Retry behavior
- Correlation and caller logs
- AI prompt and response behavior, where applicable

For MCP, test tool discovery separately from tool invocation. Discovering tools and invoking tools may produce more gateway calls than developers expect.

## 5. Publish operations

Document:

- How to obtain access
- Which audience and scopes are valid
- Expected HTTP status codes
- Rate-limit headers
- Retry guidance
- Log fields and trace identifiers
- Support owner
- Known limits

## Platform exceptions

Every exception should have:

- The policy skipped
- The workload and owner
- The risk accepted
- Compensating controls
- Review date
- Expiry date
