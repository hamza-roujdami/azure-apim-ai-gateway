# MCP server example

This example describes an MCP server exposed through APIM.

## Discovery

The MCP client connects to:

```text
https://<apim-gateway>/orders-mcp/mcp
```

The client must authenticate and be authorized to discover approved tools.

## Invocation

The gateway should authorize:

- The MCP session
- Tool discovery
- The named tool
- The underlying resource or tenant

Each tool call should have a correlation ID and a traceable caller name.

## Required behavior

| Result | Meaning |
|---|---|
| `200` | Tool request was accepted |
| `401` | Identity is missing or invalid |
| `403` | Caller cannot discover or invoke the tool |
| `429` | MCP or tool limit reached |
| `5xx` | MCP or gateway dependency failed |

Discovery, connection setup and tool invocation can create separate gateway calls. Measure all of them before selecting limits.
