import json
import pathlib
import subprocess
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]


class ReferenceTemplateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        result = subprocess.run(
            ["az", "bicep", "build", "--file", "infra/reference.bicep", "--stdout"],
            cwd=ROOT,
            check=True,
            capture_output=True,
            text=True,
        )
        cls.template = json.loads(result.stdout)

    def test_identity_inputs_cannot_be_omitted_or_empty(self):
        for name in ("jwtAudience", "allowedCallerObjectId"):
            with self.subTest(name=name):
                parameter = self.template["parameters"][name]
                self.assertNotIn("defaultValue", parameter)
                self.assertGreater(parameter.get("minLength", 0), 0)

    def test_validation_and_authorization_precede_limits(self):
        variables = self.template["variables"]
        identity = variables["jwtPolicy"]
        inbound = variables["inboundPolicy"]
        self.assertIn("validate-azure-ad-token", identity)
        self.assertIn("allowedCallerObjectId", identity)
        self.assertIn('code="403"', identity)
        self.assertIn("variables('jwtPolicy')", inbound)
        self.assertLess(inbound.index("{0}"), inbound.index("rate-limit-by-key"))
        self.assertNotIn("context.Request.IpAddress", inbound)

    def test_subscription_key_is_removed_from_header_and_query(self):
        policy = self.template["variables"]["inboundPolicy"]
        self.assertIn('name="Ocp-Apim-Subscription-Key" exists-action="delete"', policy)
        self.assertIn('name="subscription-key" exists-action="delete"', policy)

    def test_sample_does_not_disable_authentication(self):
        parameters = json.loads((ROOT / "infra/reference.parameters.json").read_text())["parameters"]
        self.assertTrue(parameters["requireSubscriptionKey"]["value"])
        self.assertNotIn("jwtAudience", parameters)


if __name__ == "__main__":
    unittest.main()
