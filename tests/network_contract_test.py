import ipaddress
import json
import pathlib
import subprocess
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]


def build(path):
    result = subprocess.run(["az", "bicep", "build", "--file", str(ROOT / path), "--stdout"], check=True, capture_output=True, text=True)
    return json.loads(result.stdout)


def resources(template, kind):
    items = template["resources"].values() if isinstance(template["resources"], dict) else template["resources"]
    return [r for r in items if r["type"] == kind]


class PrivateNetworkContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        vnet = resources(build("infra/modules/network.bicep"), "Microsoft.Network/virtualNetworks")[0]
        cls.address_space = ipaddress.ip_network(vnet["properties"]["addressSpace"]["addressPrefixes"][0])
        cls.subnets = {subnet["name"]: subnet["properties"] for subnet in vnet["properties"]["subnets"]}
        cls.consumers = build("app/consumers.bicep")

    def test_subnets_are_distinct_and_inside_the_vnet(self):
        networks = [ipaddress.ip_network(subnet["addressPrefix"]) for subnet in self.subnets.values()]
        for index, network in enumerate(networks):
            self.assertTrue(network.subnet_of(self.address_space))
            for other in networks[index + 1:]:
                self.assertFalse(network.overlaps(other))

    def test_service_delegations_and_subnet_sizes(self):
        for name, service in (
            ("apim", "Microsoft.Web/serverFarms"),
            ("foundry-agents", "Microsoft.App/environments"),
            ("consumers", "Microsoft.App/environments"),
            ("console", "Microsoft.App/environments"),
        ):
            with self.subTest(subnet=name):
                subnet = self.subnets[name]
                self.assertLessEqual(ipaddress.ip_network(subnet["addressPrefix"]).prefixlen, 27)
                self.assertEqual([item["properties"]["serviceName"] for item in subnet["delegations"]], [service])
        self.assertNotIn("delegations", self.subnets["private-endpoints"])

    def test_gateway_requires_explicit_public_access_phase_and_private_endpoint(self):
        template = build("infra/modules/apim.bicep")
        public_access = template["parameters"]["publicNetworkAccess"]
        self.assertNotIn("defaultValue", public_access)
        self.assertEqual(set(public_access["allowedValues"]), {"Enabled", "Disabled"})
        gateway = template["resources"]["apim"]
        self.assertEqual(gateway["properties"]["publicNetworkAccess"], "[parameters('publicNetworkAccess')]")
        self.assertEqual(gateway["properties"]["virtualNetworkType"], "External")
        endpoint = template["resources"]["endpoint"]
        self.assertEqual(endpoint["properties"]["parameters"]["groupId"]["value"], "Gateway")

    def test_foundry_is_private_entra_only_and_injects_agents_into_the_vnet(self):
        account = build("infra/modules/foundry.bicep")["resources"]["foundry"]["properties"]
        self.assertEqual(account["publicNetworkAccess"], "Disabled")
        self.assertTrue(account["disableLocalAuth"])
        self.assertEqual(account["networkInjections"][0]["scenario"], "agent")
        self.assertFalse(account["networkInjections"][0]["useMicrosoftManagedNetwork"])
        # Without it, prompt-agent MCP calls to the private gateway fail with tool_user_error.
        caphost = build("infra/modules/foundry.bicep")["resources"]["projectCapabilityHost"]
        self.assertEqual(caphost["properties"]["capabilityHostKind"], "Agents")

    def test_only_the_test_console_is_public(self):
        environments = resources(build("infra/modules/container-apps.bicep"), "Microsoft.App/managedEnvironments")
        internal = {e["name"].split("'")[1]: e["properties"]["vnetConfiguration"]["internal"] for e in environments}
        self.assertEqual(internal, {"cae-consumers-{0}": True, "cae-console-{0}": False})
        apps = resources(self.consumers, "Microsoft.App/containerApps")
        self.assertEqual({app["name"] for app in apps}, {"ca-aca-agent", "ca-app-b"})
        ui = build("app/console.bicep")
        console = resources(ui, "Microsoft.App/containerApps")[0]
        self.assertTrue(console["properties"]["configuration"]["ingress"]["external"])
        auth = resources(ui, "Microsoft.App/containerApps/authConfigs")[0]["properties"]
        self.assertFalse(auth["platform"]["enabled"])
        self.assertEqual(auth["globalValidation"]["unauthenticatedClientAction"], "AllowAnonymous")
        self.assertFalse(resources(ui, "Microsoft.Graph/applications"))
        self.assertFalse(resources(ui, "Microsoft.Graph/servicePrincipals"))

    def test_external_app_reads_its_key_from_a_secret(self):
        app = next(a for a in resources(self.consumers, "Microsoft.App/containerApps") if a["name"] == "ca-app-b")
        env = json.dumps(app["properties"]["template"]["containers"][0]["env"])
        self.assertIn("'APIM_KEY', 'secretRef', 'apim-key'", env)
        self.assertIn("'ENTRA_APP_ID'", env)

    def test_in_vnet_job_uses_two_identities_and_secret_refs(self):
        job = next(j for j in resources(self.consumers, "Microsoft.App/jobs") if j["name"] == "job-gateway-tests")
        self.assertIn("app-b", json.dumps(job["identity"]))
        self.assertIn("tester", json.dumps(job["identity"]))
        configuration = job["properties"]["configuration"]
        self.assertEqual(configuration["triggerType"], "Manual")
        self.assertEqual(configuration["replicaRetryLimit"], 0)
        env = json.dumps(job["properties"]["template"]["containers"][0]["env"])
        for name, secret in (("APIM_KEY_APP_B", "app-b-key"), ("APIM_KEY_MASTER", "master-key")):
            self.assertIn(f"'{name}', 'secretRef', '{secret}'", env)
        self.assertEqual(len(configuration["secrets"]), 2)


if __name__ == "__main__":
    unittest.main()
