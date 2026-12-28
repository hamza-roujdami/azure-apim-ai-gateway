# MCP pattern

Use this pattern when APIM exposes MCP tools or acts as a gateway to an MCP server.

## Baseline

Required:

- Authenticate the agent or application.
- Authorize MCP session and tool discovery.
- Authorize each tool or tool category separately.
- Trace the tool name and request result.
- Remove gateway credentials before forwarding to an external MCP server.
- Apply timeouts to tool calls.

Recommended:

- Apply limits per tool or tool category.
- Limit tool discovery and invocation separately.
- Bind tools to the minimum data and operations required.
- Redact secrets and sensitive fields.
- Record MCP method and tool name without logging payload secrets.

Optional:

- Output filtering
- User or tenant approval
- Human approval for destructive tools
- Per-user, per-tool and per-session quotas

## Identity and authorization

Use an identity that represents the caller. Do not authorize only the MCP connection.

The gateway should answer:

- May this caller discover the tool?
- May this caller invoke the tool?
- May this caller access the requested object or tenant?
- Which downstream identity will perform the operation?

For a tool built from a REST operation, authorization should cover both the MCP tool and the underlying REST operation.

## Call accounting

MCP connections, discovery calls and tool calls can all generate gateway traffic.

Account for:

- Session creation
- Tool discovery
- Tool invocation
- Notifications or streaming messages
- Retries

Apply limits at the smallest layer that reflects the risk. One limit for the MCP server and another for a sensitive tool may be valid, but teams should understand how counters combine.

## Test cases

| Scenario | Expected result |
|---|---|
| Valid caller discovers tools | Approved tools only |
| Unauthorized caller discovers tools | `401` or `403` |
| Authorized caller invokes approved tool | Tool result |
| Caller invokes unapproved tool | `403` |
| Tool over its limit | `429` |
| MCP server unavailable | Documented gateway or upstream error |
| External MCP server | APIM credentials removed before forwarding |

## Known lab behavior

The lab distinguishes an MCP server built from a REST API from a pass-through external MCP server. Tool discovery and session messages also count as calls. Test tool and REST counters together before setting limits.
