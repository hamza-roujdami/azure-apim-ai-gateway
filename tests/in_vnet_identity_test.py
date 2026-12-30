import sys
import types
import unittest
from unittest.mock import patch

from in_vnet_identity import credentials, load_config


def settings():
    return {
        "APIM_URL": "https://gateway.example",
        "TOKEN_AUDIENCE": "api://gateway",
        "TENANT_ID": "tenant",
        "APP_B_CLIENT_ID": "app-b",
        "APP_B_IDENTITY_CLIENT_ID": "app-identity",
        "TESTER_IDENTITY_CLIENT_ID": "tester-identity",
        "APIM_KEY_APP_B": "key-b",
        "APIM_KEY_MASTER": "master-key",
    }


class InVnetIdentityTests(unittest.TestCase):
    def test_requires_all_settings_without_exposing_values(self):
        env = settings()
        del env["APIM_KEY_MASTER"]
        with self.assertRaisesRegex(ValueError, "APIM_KEY_MASTER") as error:
            load_config(env)
        self.assertNotIn("key-b", str(error.exception))

    def test_rejects_non_origin_gateway_and_invalid_scope(self):
        for name, value in (
            ("APIM_URL", "http://gateway.example"),
            ("APIM_URL", "https://gateway.example/path"),
            ("APIM_URL", "https://user:pass@gateway.example"),
            ("TOKEN_AUDIENCE", "api://gateway/.default"),
        ):
            with self.subTest(name=name, value=value):
                env = settings()
                env[name] = value
                with self.assertRaises(ValueError):
                    load_config(env)

    def test_uses_separate_managed_identities_and_federated_assertion(self):
        calls = []

        class ManagedIdentity:
            def __init__(self, client_id):
                self.client_id = client_id

            def __enter__(self):
                return self

            def __exit__(self, *args):
                pass

            def get_token(self, scope):
                calls.append((self.client_id, scope))
                return types.SimpleNamespace(token=f"token-{self.client_id}")

        class ClientAssertion:
            def __init__(self, tenant, client, assertion):
                self.tenant, self.client, self.assertion = tenant, client, assertion

            def __enter__(self):
                return self

            def __exit__(self, *args):
                pass

            def get_token(self, scope):
                calls.append((self.tenant, self.client, self.assertion(), scope))
                return types.SimpleNamespace(token="federated-token")

        identity = types.ModuleType("azure.identity")
        identity.ManagedIdentityCredential = ManagedIdentity
        identity.ClientAssertionCredential = ClientAssertion
        with patch.dict(sys.modules, {"azure": types.ModuleType("azure"), "azure.identity": identity}):
            keys, tokens = credentials(load_config(settings()))

        self.assertEqual(keys["app-b"], "key-b")
        self.assertEqual(tokens, {"app-b": "federated-token", "you": "token-tester-identity"})
        self.assertEqual(calls, [
            ("app-identity", "api://AzureADTokenExchange/.default"),
            ("tenant", "app-b", "token-app-identity", "api://gateway/.default"),
            ("tester-identity", "api://gateway/.default"),
        ])


if __name__ == "__main__":
    unittest.main()
