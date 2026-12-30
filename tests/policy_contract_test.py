import pathlib
import unittest
import xml.etree.ElementTree as ET


ROOT = pathlib.Path(__file__).resolve().parents[1]


class PolicyContractTests(unittest.TestCase):
    def policy(self, name):
        path = ROOT / "gateway" / "policies" / name
        return path.read_text()

    def test_policy_fragments_have_required_structure(self):
        for name in ("sign-in.xml", "rate-limits.xml", "token-limits.xml", "content-safety.xml"):
            with self.subTest(name=name):
                text = self.policy(name)
                self.assertIn("<fragment>", text)
                self.assertIn("</fragment>", text)

    def test_sign_in_rejects_unknown_callers(self):
        text = self.policy("sign-in.xml")
        self.assertIn("validate-azure-ad-token", text)
        self.assertIn("Caller not allowed on this API", text)
        self.assertIn('failed-validation-httpcode="401"', text)
        self.assertIn('set-status code="403"', text)

    def test_hosted_agent_has_only_the_example_api_access(self):
        text = self.policy("sign-in.xml")
        self.assertIn('{ "hosted-agent", "HOSTED_AGENT_ID" }', text)
        api_lines = [line for line in text.splitlines() if 'new[]' in line]
        allowed = {line.split('"')[1] for line in api_lines if '"hosted-agent"' in line}
        self.assertEqual(allowed, {"model-api", "orders-mcp", "orders-api"})
        policies = (ROOT / "gateway/policies.bicep").read_text()
        self.assertIn("HOSTED_AGENT_ID: callers.hostedAgent", policies)

    def test_every_call_signs_in_before_rate_limits(self):
        root = ET.fromstring(self.policy("gateway.xml"))
        children = list(root.find("inbound"))
        self.assertEqual([c.get("fragment-id") for c in children], ["sign-in", "rate-limits"])

    def test_rate_limits_have_a_default_and_caller_key(self):
        text = self.policy("rate-limits.xml")
        self.assertIn("var defaultLimit = 20", text)
        self.assertIn("rate-limit-by-key", text)
        self.assertIn("counter-key=", text)

    def test_token_limits_are_per_caller(self):
        text = self.policy("token-limits.xml")
        self.assertIn("llm-token-limit", text)
        self.assertIn("counter-key=", text)
        self.assertIn("tokens-per-minute=", text)

    def test_content_safety_is_optional_in_lab_documentation(self):
        text = self.policy("content-safety.xml")
        self.assertIn("LAB ONLY", text)
        self.assertIn("llm-content-safety", text)


if __name__ == "__main__":
    unittest.main()
