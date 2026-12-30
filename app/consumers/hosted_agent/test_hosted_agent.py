import asyncio
import json
import os
import unittest
from types import SimpleNamespace
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

import httpx2
from azure.identity.aio import ManagedIdentityCredential
from agent_framework.exceptions import ChatClientException

from main import GatewayAuth, Settings, build_agent


ENV = {
    "APIM_GATEWAY_URL": "https://gateway.example",
    "APIM_TOKEN_AUDIENCE": "api://gateway-app",
    "MODEL_DEPLOYMENT": "example-deployment",
    "APIM_MODEL_BASE_PATH": "/model-api/openai/v1",
    "APIM_ORDERS_PATH": "/orders-api/list-orders",
    "APIM_MCP_PATH": "/orders-mcp/mcp",
    "APIM_MCP_TOOL_NAME": "get_order",
}


class Credential:
    def __init__(self):
        self.scopes = []
        self.closed = False

    async def get_token(self, scope):
        self.scopes.append(scope)
        return SimpleNamespace(token="test-token")

    async def close(self):
        self.closed = True


class ConfigTests(unittest.TestCase):
    def test_requires_all_configuration(self):
        for key in ENV:
            with self.subTest(key=key):
                env = ENV.copy()
                del env[key]
                with self.assertRaises(ValueError):
                    Settings.from_env(env)

    def test_rejects_bad_destinations(self):
        for key, value in [
            ("APIM_GATEWAY_URL", "http://gateway.example"),
            ("APIM_GATEWAY_URL", "https://other@gateway.example"),
            ("APIM_GATEWAY_URL", "https://gateway.example/extra"),
            ("APIM_MCP_PATH", "//evil.example/x"),
            ("APIM_ORDERS_PATH", "/x/../y"),
            ("APIM_MODEL_BASE_PATH", "/x/%2e%2e/y"),
            ("APIM_TOKEN_AUDIENCE", "api://gateway-app/.default"),
        ]:
            with self.subTest(key=key, value=value):
                env = dict(ENV, **{key: value})
                with self.assertRaises(ValueError):
                    Settings.from_env(env)


class RoutingTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.credential = Credential()
        self.requests = []
        self.settings = Settings.from_env(ENV)

    async def asyncTearDown(self):
        if hasattr(self, "close_agent"):
            await self.close_agent()
            self.assertTrue(self.credential.closed)

    async def test_report_and_model_route_and_propagate_errors(self):
        def handler(request):
            self.requests.append(request)
            return httpx2.Response(403, json={"error": {"message": "denied"}})

        agent, report, _, self.close_agent = build_agent(
            self.settings, self.credential, transport=httpx2.MockTransport(handler)
        )
        with self.assertRaises(httpx2.HTTPStatusError):
            await report()
        with self.assertRaises(ChatClientException):
            await agent.client.get_response("hello")
        self.assertEqual(
            [request.url.path for request in self.requests],
            ["/orders-api/list-orders", "/model-api/openai/v1/responses"],
        )
        for request in self.requests:
            self.assertEqual(request.headers["Authorization"], "Bearer test-token")
            self.assertNotIn("api-key", request.headers)
        self.assertEqual(json.loads(self.requests[1].content)["model"], "example-deployment")
        self.assertEqual(self.credential.scopes, ["api://gateway-app/.default"] * 2)

    async def test_token_failure_never_sends_gateway_request(self):
        class FailingCredential(Credential):
            async def get_token(self, scope):
                raise RuntimeError("token acquisition failed")

        self.credential = FailingCredential()
        def handler(request):
            self.requests.append(request)
            return httpx2.Response(200)

        agent, report, _, self.close_agent = build_agent(
            self.settings, self.credential, transport=httpx2.MockTransport(handler)
        )
        with self.assertRaises(RuntimeError):
            await report()
        with self.assertRaises(ChatClientException):
            await agent.client.get_response("hello")
        self.assertEqual(self.requests, [])

    async def test_model_does_not_follow_cross_origin_redirect(self):
        def handler(request):
            self.requests.append(request)
            return httpx2.Response(307, headers={"Location": "https://elsewhere.example/responses"})

        agent, _, _, self.close_agent = build_agent(
            self.settings, self.credential, transport=httpx2.MockTransport(handler)
        )
        with self.assertRaises(ChatClientException):
            await agent.client.get_response("hello")
        self.assertEqual(len(self.requests), 1)
        self.assertEqual(self.requests[0].url.host, "gateway.example")

    async def test_refuses_to_send_gateway_token_to_another_origin(self):
        auth = GatewayAuth(self.credential, self.settings)
        async with httpx2.AsyncClient(
            auth=auth, transport=httpx2.MockTransport(lambda r: httpx2.Response(200))
        ) as client:
            with self.assertRaises(ValueError):
                await client.get("https://elsewhere.example/")
        self.assertEqual(self.credential.scopes, [])

    async def test_mcp_initialize_discover_and_call_use_gateway_token(self):
        def handler(request):
            self.requests.append(request)
            if request.method == "DELETE":
                return httpx2.Response(200)
            if request.method == "GET":
                return httpx2.Response(405)
            message = json.loads(request.content)
            method = message.get("method")
            if method == "notifications/initialized":
                return httpx2.Response(202)
            if method == "server/discover":
                return httpx2.Response(
                    200,
                    json={"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32601, "message": "Method not found"}},
                )
            results = {
                "ping": {},
                "initialize": {
                    "protocolVersion": "2025-11-25",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "offline-test", "version": "1"},
                },
                "tools/list": {
                    "tools": [
                        {"name": "get_order", "inputSchema": {"type": "object", "properties": {}}},
                        {"name": "not_allowed", "inputSchema": {"type": "object", "properties": {}}},
                    ]
                },
                "tools/call": {"content": [{"type": "text", "text": "test result"}]},
            }
            return httpx2.Response(
                200,
                headers={"Mcp-Session-Id": "test-session"},
                json={"jsonrpc": "2.0", "id": message["id"], "result": results[method]},
            )

        _, _, mcp, self.close_agent = build_agent(
            self.settings, self.credential, transport=httpx2.MockTransport(handler)
        )
        await mcp.connect()
        self.assertEqual([item.name for item in mcp.functions], ["get_order"])
        await mcp.call_tool("get_order")
        methods = [
            json.loads(request.content).get("method")
            for request in self.requests
            if request.method == "POST"
        ]
        self.assertIn("initialize", methods)
        self.assertIn("tools/list", methods)
        self.assertIn("tools/call", methods)
        for request in self.requests:
            self.assertEqual(request.url.path, "/orders-mcp/mcp")
            self.assertEqual(request.headers["Authorization"], "Bearer test-token")
        self.assertTrue(self.credential.scopes)
        self.assertEqual(set(self.credential.scopes), {"api://gateway-app/.default"})
        await mcp.close()

    async def test_real_azure_identity_uses_hosted_token_endpoint(self):
        requests = []

        async def token_service(reader, writer):
            request = await reader.readuntil(b"\r\n\r\n")
            requests.append(request.decode("ascii"))
            body = json.dumps({
                "access_token": "simulated-token",
                "expires_on": "4102444800",
                "resource": "api://gateway-app",
                "token_type": "Bearer",
            }).encode()
            writer.write(
                b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                + str(len(body)).encode() + b"\r\nConnection: close\r\n\r\n" + body
            )
            await writer.drain()
            writer.close()
            await writer.wait_closed()

        server = await asyncio.start_server(token_service, "127.0.0.1", 0)
        port = server.sockets[0].getsockname()[1]
        try:
            with patch.dict(os.environ, {
                "IDENTITY_ENDPOINT": f"http://127.0.0.1:{port}/token",
                "IDENTITY_HEADER": "test-identity-header",
            }, clear=True):
                async with ManagedIdentityCredential() as credential:
                    async with httpx2.AsyncClient(
                        auth=GatewayAuth(credential, self.settings),
                        transport=httpx2.MockTransport(
                            lambda r: httpx2.Response(200, json={"authorization": r.headers["Authorization"]})
                        ),
                    ) as client:
                        response = await client.get("https://gateway.example/report")
                        self.assertEqual(response.json()["authorization"], "Bearer simulated-token")
            first_line, *headers = requests[0].split("\r\n")
            query = parse_qs(urlsplit(first_line.split()[1]).query)
            self.assertEqual(query["resource"], ["api://gateway-app"])
            self.assertEqual(query["api-version"], ["2019-08-01"])
            self.assertNotIn("client_id", query)
            self.assertIn("x-identity-header: test-identity-header", [h.lower() for h in headers])
        finally:
            server.close()
            await server.wait_closed()


if __name__ == "__main__":
    unittest.main()
