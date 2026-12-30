import json
import unittest

import httpx

from setup_agents import build_zip, create_prompt_agent, deploy_hosted_agent


class SetupAgentsTests(unittest.TestCase):
    def test_zip_is_reproducible(self):
        files = {"main.py": b"print(1)", "requirements.txt": b"x==1"}
        self.assertEqual(build_zip(files), build_zip(dict(reversed(list(files.items())))))

    def test_zip_entries_are_readable_regular_files(self):
        import io, stat, zipfile
        data, _ = build_zip({"main.py": b"x", "requirements.txt": b"y"})
        for info in zipfile.ZipFile(io.BytesIO(data)).infolist():
            mode = info.external_attr >> 16
            self.assertTrue(stat.S_ISREG(mode) and mode & 0o044, info.filename)

    def test_prompt_agent_uses_apim_connections(self):
        seen = []

        def handler(request):
            seen.append(request)
            return httpx.Response(200, json={"name": "a", "version": "1", "instance_identity": {"principal_id": "p"}})

        with httpx.Client(base_url="https://p/api/projects/x/", transport=httpx.MockTransport(handler)) as http:
            create_prompt_agent(http, "a", "apim-models/lab-model-2", "https://gw")
        body = json.loads(seen[0].content)
        self.assertEqual(seen[0].url.path, "/api/projects/x/agents/a/versions")
        self.assertEqual(body["definition"]["model"], "apim-models/lab-model-2")
        tool = body["definition"]["tools"][0]
        self.assertEqual((tool["server_url"], tool["project_connection_id"]), ("https://gw/orders-mcp/mcp", "apim-orders-mcp"))

    def test_hosted_agent_create_then_poll(self):
        seen = []
        states = iter(["creating", "active"])

        def handler(request):
            seen.append(request)
            if request.method == "GET" and request.url.path.endswith("/agents/h"):
                return httpx.Response(404)
            if request.method == "POST":
                return httpx.Response(200, json={"versions": {"latest": {"version": "3"}}})
            return httpx.Response(200, json={"name": "h", "version": "3", "status": next(states)})

        with httpx.Client(base_url="https://p/", transport=httpx.MockTransport(handler)) as http:
            result = deploy_hosted_agent(http, "h", {"main.py": b"x", "requirements.txt": b"y"}, {"A": "1"}, poll_seconds=0)
        self.assertEqual(result["status"], "active")
        create = seen[1]
        self.assertEqual(create.url.path, "/agents")
        self.assertEqual(create.headers["x-ms-agent-name"], "h")
        self.assertEqual(create.headers["x-ms-code-zip-sha256"], build_zip({"main.py": b"x", "requirements.txt": b"y"})[1])
        body = create.content
        self.assertLess(body.index(b'name="metadata"'), body.index(b'name="code"'))
        self.assertIn(b'"PYTHONNOUSERSITE": "1"', body)

    def test_hosted_agent_update_omits_name_header(self):
        seen = []

        def handler(request):
            seen.append(request)
            if request.method == "POST":
                return httpx.Response(200, json={"versions": {"latest": {"version": "4"}}})
            if request.url.path.endswith("/agents/h"):
                return httpx.Response(200, json={"name": "h"})
            return httpx.Response(200, json={"status": "failed", "error": {"code": "BuildFailed"}})

        with httpx.Client(base_url="https://p/", transport=httpx.MockTransport(handler)) as http:
            with self.assertRaisesRegex(RuntimeError, "BuildFailed"):
                deploy_hosted_agent(http, "h", {"main.py": b"x"}, {}, poll_seconds=0)
        self.assertEqual(seen[1].url.path, "/agents/h")
        self.assertNotIn("x-ms-agent-name", seen[1].headers)


if __name__ == "__main__":
    unittest.main()
