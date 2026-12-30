"""Call the APIM gateway using an Entra app certificate and an APIM subscription key."""

import argparse
import asyncio
import json
import os
import uuid
from urllib.parse import urlsplit

import httpx2
from azure.identity.aio import CertificateCredential
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client
from mcp.types import CallToolResult


def setting(name):
    value = os.environ.get(name, "").strip()
    if not value:
        raise ValueError(f"{name} is required")
    return value


def gateway_origin(value):
    parsed = urlsplit(value)
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or parsed.path not in ("", "/")
        or parsed.query
        or parsed.fragment
    ):
        raise ValueError("APIM_GATEWAY_URL must be an HTTPS origin without a path")
    _ = parsed.port
    return value.rstrip("/")


class GatewayAuth(httpx2.Auth):
    def __init__(self, credential, gateway, audience, key):
        self.credential = credential
        self.origin = httpx2.URL(gateway)
        self.scope = audience + "/.default"
        self.key = key

    async def async_auth_flow(self, request):
        url = request.url
        if (url.scheme, url.host, url.port) != (self.origin.scheme, self.origin.host, self.origin.port):
            raise ValueError("Refusing to send credentials to another origin")
        token = await self.credential.get_token(self.scope)
        request.headers["Authorization"] = f"Bearer {token.token}"
        request.headers["Ocp-Apim-Subscription-Key"] = self.key
        yield request


def agent_answer(result):
    """The text of the agent's reply in an A2A message/send result (a task or a message)."""
    messages = result.get("history", []) + ([result] if result.get("kind") == "message" else [])
    for item in result.get("artifacts") or []:
        messages.append(item)
    replies = [m for m in messages if m.get("role", "agent") == "agent"]
    if not replies:
        return ""
    return "".join(p.get("text", "") for p in replies[-1].get("parts", []) if p.get("kind", "text") == "text")


async def run(client, gateway, action, model):
    if action == "rest":
        response = await client.get(gateway + "/orders-api/list-orders")
    elif action == "agent":
        # A2A over JSON-RPC: ask the orders agent, which APIM publishes as an agent API.
        response = await client.post(gateway + "/orders-agent/", json={
            "jsonrpc": "2.0",
            "id": str(uuid.uuid4()),
            "method": "message/send",
            "params": {"message": {
                "kind": "message",
                "role": "user",
                "messageId": str(uuid.uuid4()),
                "parts": [{"kind": "text", "text": "What is the status of order ORD-1001?"}],
            }},
        })
        response.raise_for_status()
        body = response.json()
        if "error" in body:
            raise RuntimeError(f"A2A error {body['error'].get('code')}")
        return body["result"]
    elif action == "responses":
        response = await client.post(
            gateway + "/model-api/openai/v1/responses",
            json={"model": model, "input": "Say hello.", "max_output_tokens": 128},
        )
    elif action == "embeddings":
        response = await client.post(
            gateway + "/embeddings-api/openai/v1/embeddings",
            json={"model": model, "input": "A package is ready for delivery."},
        )
    else:
        async with streamable_http_client(gateway + "/orders-mcp/mcp", http_client=client) as (read, write):
            async with ClientSession(read, write) as session:
                await session.initialize()
                result = await session.call_tool("get_order", {})
        if not isinstance(result, CallToolResult) or result.is_error:
            raise RuntimeError("The MCP tool reported an error")
        return result.model_dump(mode="json", exclude_none=True)
    response.raise_for_status()
    result = response.json()
    if action == "responses" and result.get("status") != "completed":
        raise RuntimeError(f"Response did not complete: {result.get('status')}")
    return result


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("rest", "responses", "embeddings", "mcp", "agent"))
    args = parser.parse_args()
    gateway = gateway_origin(setting("APIM_GATEWAY_URL"))
    audience = setting("APIM_TOKEN_AUDIENCE")
    if audience.endswith(("/", "/.default")) or any(c.isspace() for c in audience):
        raise ValueError("APIM_TOKEN_AUDIENCE must be a resource identifier without a trailing slash")
    model = setting("MODEL_DEPLOYMENT") if args.action in ("responses", "embeddings") else ""
    async with CertificateCredential(
        tenant_id=setting("AZURE_TENANT_ID"),
        client_id=setting("AZURE_CLIENT_ID"),
        certificate_path=setting("AZURE_CLIENT_CERTIFICATE_PATH"),
        password=os.environ.get("AZURE_CLIENT_CERTIFICATE_PASSWORD"),
    ) as credential:
        auth = GatewayAuth(credential, gateway, audience, setting("APIM_SUBSCRIPTION_KEY"))
        async with httpx2.AsyncClient(auth=auth, follow_redirects=False, timeout=60, trust_env=False) as client:
            result = await run(client, gateway, args.action, model)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    asyncio.run(main())
