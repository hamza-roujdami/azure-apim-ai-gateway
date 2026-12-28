# Azure API Management: AI Gateway and API Governance

> Community project. Not an official Microsoft product.

AI applications and agents rely on models, tools and APIs. Teams need a way to control who can use them, manage usage and costs, and understand what happens.

This project helps teams use Azure API Management (APIM) as a shared gateway for:

- REST APIs
- MCP servers and tools
- AI models
- AI agents

It separates the controls into reusable patterns. Start with one pattern, add only what you need, and test the behavior.

## Start here

| You are | Start with |
|---|---|
| Exposing a REST API | [REST API pattern](docs/patterns/rest-api.md) |
| Exposing tools through MCP | [MCP pattern](docs/patterns/mcp.md) |
| Calling AI models through APIM | [AI model pattern](docs/patterns/ai-model.md) |
| Designing a platform standard | [Adoption guide](docs/adoption.md) |
| Selecting a policy | [Policy catalog](docs/policy-catalog.md) |

Small examples:

- [AI model](examples/ai-model/)
- [REST API](examples/rest-api/)
- [MCP server](examples/mcp-server/)

## The default gateway flow

```text
Caller
  |
  v
Azure API Management
  1. Identify the caller
  2. Authorize the API or tool
  3. Apply limits and optional safeguards
  4. Send a safe, identifiable request upstream
  |
  v
REST API | MCP server | AI model
```

The patterns aim for predictable responses; exact responses depend on the policy and upstream service:

- `401`: the caller is not identified or the token is invalid.
- `403`: access or a safety check was denied.
- `429`: the caller exceeded a call or token limit.
- `502`/`503`/`504`: an upstream or gateway dependency failed.

## A small policy model

Use the minimum controls needed for the workload:

| Level | Meaning |
|---|---|
| Required | Needed for the gateway baseline |
| Recommended | Usually needed for a managed platform |
| Optional | Needed only for a specific risk or workload |
| Not applicable | Do not add the control |

The patterns separate:

- **Identity:** Who is calling?
- **Authorization:** What may it call or use?
- **Traffic:** How many calls or tokens may it consume?
- **Safety:** Is an AI prompt or response allowed?
- **Resilience:** How should upstream failures and retries behave?
- **Observability:** What caller and response information is recorded?

The policy catalog describes desired behaviors; not every listed control is implemented in this repository.

## Use as a platform team

A platform team should publish:

- A secure baseline
- Approved policy fragments
- A few API and agent patterns
- Identity and authorization requirements
- SLO and alerting expectations
- Exceptions with an owner and expiry date

Application teams should choose a pattern, supply their API contract, and test negative cases. They should not copy all policies by default.

## Use as an application developer

Choose one of these starting points:

1. Use the REST pattern for a normal HTTP API.
2. Use the MCP pattern for tools that agents discover and call.
3. Use the AI model pattern for model endpoints.
4. Combine patterns only when the application uses more than one capability.

Keep application-specific authorization close to the application, while keeping platform-wide authentication and trace rules in APIM.

## Repository contents

```text
docs/        adoption and API-pattern guides
infra/       deployable infrastructure modules
policies/    policy examples used by the optional lab
app/         external app and agent examples
tests/       live lab checks
queries/     log and troubleshooting queries
examples/    small integration examples
```

## Customer starter deployment

The [customer starter](docs/customer-deployment.md) is intended to deploy APIM, one Foundry model, managed identity, call limits, token limits and optional prompt safety. **It has not yet been tested end to end.**

The starter is not production-ready until networking, identity, availability, operations and regional requirements are reviewed.

## Optional lab

The repository includes a complete Azure lab that demonstrates the patterns in one deployment. It is useful for learning and testing, but it is not the recommended first deployment.

The lab:

- Uses classic Developer APIM
- Contains made-up REST responses
- Includes REST APIs, MCP servers and AI models
- Demonstrates key-only and key-plus-Entra access
- Demonstrates managed identity for agents
- Includes 30 live checks

See [Running the lab](docs/running-the-lab.md).

## Production status

The lab is tested, but it is not production-ready. Before production, at least consider:

- Private connectivity and WAF placement
- A production APIM tier
- Managed identity and Key Vault
- Key rotation
- API schema and content validation
- Alerting and response-time objectives
- Container images for applications
- v2 tier behavior and regional testing

Some behaviors have not been tested: v2 tiers, streaming AI answers, Responses, Anthropic and Vertex AI formats, and several regions.

## Documentation

- [Adoption guide](docs/adoption.md)
- [Policy catalog](docs/policy-catalog.md)
- [Customer starter deployment](docs/customer-deployment.md)
- [REST API pattern](docs/patterns/rest-api.md)
- [MCP pattern](docs/patterns/mcp.md)
- [AI model pattern](docs/patterns/ai-model.md)
- [Running the lab](docs/running-the-lab.md)

## License

[MIT](LICENSE)
