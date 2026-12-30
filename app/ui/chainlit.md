# AI gateway test console

Pick a consumer in the chat profile list. Every call goes through Azure API Management.

This lab console has no sign-in. Anyone with its URL can trigger paid model calls.

| Consumer | Signs in to APIM with |
|---|---|
| Foundry prompt agent | Project managed identity (model), agent identity (MCP) |
| Foundry hosted agent | Agent identity |
| Agent on Container Apps | User-assigned managed identity |
| External app | Subscription key and Entra app token |

Look up each call in Log Analytics (`ApiManagementGatewayLogs`).
