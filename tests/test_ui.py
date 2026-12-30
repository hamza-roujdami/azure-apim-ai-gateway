import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app" / "ui"))
import chainlit_app as ui  # noqa: E402

ENV = {
    "ACA_AGENT_URL": "https://aca-agent.internal",
    "EXTERNAL_APP_URL": "https://external-app.internal",
    "PROJECT_ENDPOINT": "https://foundry/api/projects/agents",
    "PROMPT_AGENT_NAME": "orders-prompt-agent",
    "HOSTED_AGENT_NAME": "orders-hosted-agent",
}


async def fake_token():
    return "foundry-token"


class UiTests(unittest.IsolatedAsyncioTestCase):
    async def call(self, profile, text, handler):
        seen = []

        def record(request):
            seen.append(request)
            return handler(request)

        with patch.dict(os.environ, ENV), patch.object(ui, "foundry_token", fake_token):
            async with httpx.AsyncClient(transport=httpx.MockTransport(record)) as http:
                return await ui.call_consumer(profile, text, http), seen

    async def test_container_apps_agent(self):
        answer, seen = await self.call("Agent on Container Apps", "hi", lambda r: httpx.Response(200, json={"answer": "done"}))
        self.assertEqual((answer, str(seen[0].url)), ("done", "https://aca-agent.internal/ask"))
        self.assertNotIn("Authorization", seen[0].headers)

    async def test_external_app_formats_statuses(self):
        results = [{"scenario": "rest", "status": "completed", "detail": "ok"}, {"scenario": "responses", "status": "error", "http_status": 429}]
        answer, seen = await self.call("External app", "REST", lambda r: httpx.Response(200, json={"results": results}))
        self.assertEqual(json.loads(seen[0].content), {"scenario": "rest"})
        self.assertIn("**responses**: error 429", answer)

    async def test_prompt_agent_uses_agent_reference(self):
        body = {"output": [{"type": "message", "content": [{"type": "output_text", "text": "shipped"}]}]}
        answer, seen = await self.call("Foundry prompt agent", "q", lambda r: httpx.Response(200, json=body))
        self.assertEqual(answer, "shipped")
        self.assertEqual(str(seen[0].url), "https://foundry/api/projects/agents/openai/v1/responses")
        self.assertEqual(json.loads(seen[0].content)["agent_reference"], {"type": "agent_reference", "name": "orders-prompt-agent"})
        self.assertEqual(seen[0].headers["Authorization"], "Bearer foundry-token")

    async def test_hosted_agent_endpoint(self):
        answer, seen = await self.call("Foundry hosted agent", "q", lambda r: httpx.Response(200, json={"output_text": "ok"}))
        self.assertEqual(answer, "ok")
        self.assertEqual(seen[0].url.path, "/api/projects/agents/agents/orders-hosted-agent/endpoint/protocols/openai/responses")

    async def test_foundry_failed_response_is_reported(self):
        for profile in ("Foundry prompt agent", "Foundry hosted agent"):
            with self.subTest(profile=profile):
                answer, _ = await self.call(profile, "q", lambda r: httpx.Response(200, json={"status": "failed", "output": []}))
                self.assertIn("failed", answer)

    async def test_incomplete_response_is_not_presented_as_complete(self):
        body = {"status": "incomplete", "output_text": "partial answer"}
        answer, _ = await self.call("Foundry hosted agent", "q", lambda r: httpx.Response(200, json=body))
        self.assertIn("incomplete", answer)
        self.assertNotEqual(answer, "partial answer")


if __name__ == "__main__":
    unittest.main()
