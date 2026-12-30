import json
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import httpx2

from external_app import run_cycle
from external_client import GatewayAuth, gateway_origin, run


class Credential:
    async def get_token(self, scope):
        if scope != "api://gateway/.default":
            raise ValueError("unexpected scope")
        return SimpleNamespace(token="test-token")


class ExternalClientTests(unittest.IsolatedAsyncioTestCase):
    async def test_simulated_app_runs_all_scenarios_when_one_is_rate_limited(self):
        requests = []

        def handler(request):
            requests.append(request)
            path = request.url.path
            if path.endswith("/responses"):
                return httpx2.Response(429)
            if path.endswith("/embeddings"):
                return httpx2.Response(200, json={"data": []})
            if path.endswith("/list-orders"):
                return httpx2.Response(200, json={"orders": []})
            if path == "/orders-agent/":
                message = json.loads(request.content)
                reply = {"role": "agent", "parts": [{"kind": "text", "text": "ORD-1001 has shipped."}]}
                return httpx2.Response(200, json={"jsonrpc": "2.0", "id": message["id"], "result": {"history": [message["params"]["message"], reply]}})
            if request.method == "DELETE":
                return httpx2.Response(200)
            if request.method == "GET":
                return httpx2.Response(405)
            message = json.loads(request.content)
            if message["method"] == "notifications/initialized":
                return httpx2.Response(202)
            results = {
                "initialize": {
                    "protocolVersion": "2025-11-25",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "offline", "version": "1"},
                },
                "tools/list": {
                    "tools": [{"name": "get_order", "inputSchema": {"type": "object", "properties": {}}}],
                },
                "tools/call": {"content": [{"type": "text", "text": "order"}]},
            }
            return httpx2.Response(
                200, headers={"Mcp-Session-Id": "test-session"},
                json={"jsonrpc": "2.0", "id": message["id"], "result": results[message["method"]]},
            )

        auth = GatewayAuth(Credential(), "https://gateway.example", "api://gateway", "test-key")
        with patch("builtins.print") as output:
            async with httpx2.AsyncClient(auth=auth, transport=httpx2.MockTransport(handler)) as client:
                await run_cycle(client, "https://gateway.example", "chat-model", "embedding-model")
        events = [json.loads(call.args[0]) for call in output.call_args_list]
        self.assertEqual(events, [
            {"scenario": "rest", "status": "completed"},
            {"scenario": "responses", "status": "error", "http_status": 429},
            {"scenario": "embeddings", "status": "completed"},
            {"scenario": "mcp", "status": "result_received"},
            {"scenario": "agent", "status": "completed"},
        ])
        self.assertEqual(json.loads(requests[1].content)["model"], "chat-model")
        self.assertEqual(json.loads(requests[2].content)["model"], "embedding-model")
        a2a = json.loads(requests[-1].content)
        self.assertEqual((requests[-1].url.path, a2a["method"]), ("/orders-agent/", "message/send"))
        self.assertTrue(all(request.headers["Authorization"] == "Bearer test-token" for request in requests))
        self.assertTrue(all(request.headers["Ocp-Apim-Subscription-Key"] == "test-key" for request in requests))

    async def test_rest_model_and_embedding_routes(self):
        requests = []

        def handler(request):
            requests.append(request)
            body = {"status": "completed"} if request.url.path.endswith("/responses") else {"data": []}
            return httpx2.Response(200, json=body)

        auth = GatewayAuth(Credential(), "https://gateway.example", "api://gateway", "test-key")
        async with httpx2.AsyncClient(auth=auth, transport=httpx2.MockTransport(handler)) as client:
            for action in ("rest", "responses", "embeddings"):
                await run(client, "https://gateway.example", action, "test-model")
        self.assertEqual([r.url.path for r in requests], [
            "/orders-api/list-orders", "/model-api/openai/v1/responses", "/embeddings-api/openai/v1/embeddings",
        ])
        for request in requests:
            self.assertEqual(request.headers["Authorization"], "Bearer test-token")
            self.assertEqual(request.headers["Ocp-Apim-Subscription-Key"], "test-key")
        self.assertEqual(json.loads(requests[1].content)["model"], "test-model")

    async def test_mcp_session_uses_gateway_credentials(self):
        requests = []

        def handler(request):
            requests.append(request)
            if request.method == "DELETE":
                return httpx2.Response(200)
            if request.method == "GET":
                return httpx2.Response(405)
            message = json.loads(request.content)
            method = message["method"]
            if method == "notifications/initialized":
                return httpx2.Response(202)
            results = {
                "initialize": {
                    "protocolVersion": "2025-11-25",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "offline", "version": "1"},
                },
                "tools/list": {
                    "tools": [{"name": "get_order", "inputSchema": {"type": "object", "properties": {}}}],
                },
                "tools/call": {"content": [{"type": "text", "text": "order"}]},
            }
            return httpx2.Response(
                200, headers={"Mcp-Session-Id": "test-session"},
                json={"jsonrpc": "2.0", "id": message["id"], "result": results[method]},
            )

        auth = GatewayAuth(Credential(), "https://gateway.example", "api://gateway", "test-key")
        async with httpx2.AsyncClient(auth=auth, transport=httpx2.MockTransport(handler)) as client:
            result = await run(client, "https://gateway.example", "mcp", "")
        self.assertEqual(result["content"][0]["text"], "order")
        for request in requests:
            self.assertEqual(request.url.path, "/orders-mcp/mcp")
            self.assertEqual(request.headers["Authorization"], "Bearer test-token")
            self.assertEqual(request.headers["Ocp-Apim-Subscription-Key"], "test-key")

    async def test_mcp_tool_error_is_not_reported_as_success(self):
        def handler(request):
            if request.method == "DELETE":
                return httpx2.Response(200)
            if request.method == "GET":
                return httpx2.Response(405)
            message = json.loads(request.content)
            method = message["method"]
            if method == "notifications/initialized":
                return httpx2.Response(202)
            results = {
                "initialize": {
                    "protocolVersion": "2025-11-25",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "offline", "version": "1"},
                },
                "tools/list": {
                    "tools": [{"name": "get_order", "inputSchema": {"type": "object", "properties": {}}}],
                },
                "tools/call": {"isError": True, "content": [{"type": "text", "text": "denied"}]},
            }
            return httpx2.Response(
                200, headers={"Mcp-Session-Id": "test-session"},
                json={"jsonrpc": "2.0", "id": message["id"], "result": results[method]},
            )

        async with httpx2.AsyncClient(transport=httpx2.MockTransport(handler)) as client:
            with self.assertRaisesRegex(RuntimeError, "MCP tool reported an error"):
                await run(client, "https://gateway.example", "mcp", "")

    async def test_other_origin_is_rejected(self):
        auth = GatewayAuth(Credential(), "https://gateway.example", "api://gateway", "test-key")
        async with httpx2.AsyncClient(auth=auth, transport=httpx2.MockTransport(lambda r: httpx2.Response(200))) as client:
            with self.assertRaises(ValueError):
                await client.get("https://elsewhere.example/")

    async def test_failed_response_is_not_reported_as_success(self):
        async with httpx2.AsyncClient(
            transport=httpx2.MockTransport(lambda r: httpx2.Response(200, json={"status": "failed"}))
        ) as client:
            with self.assertRaises(RuntimeError):
                await run(client, "https://gateway.example", "responses", "test-model")

    def test_gateway_must_be_https_origin(self):
        for value in ("http://gateway.example", "https://user@gateway.example", "https://gateway.example/path"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                gateway_origin(value)


if __name__ == "__main__":
    unittest.main()
