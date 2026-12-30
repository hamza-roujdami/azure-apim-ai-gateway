import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
FAKE_AZ = r"""#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys

args = sys.argv[1:]
state_file = Path(os.environ["FAKE_STATE"])
state = json.loads(state_file.read_text())
with open(os.environ["FAKE_CALLS"], "a") as log:
    log.write(json.dumps(args) + "\n")
if "--subscription" not in args:
    sys.exit("subscription is required")

def save():
    state_file.write_text(json.dumps(state))

if args[:2] == ["group", "create"]:
    pass
elif args[:3] == ["deployment", "group", "list"]:
    print("ai-gateway" if state["existing"] else "")
elif args[:3] == ["deployment", "group", "show"]:
    parameters = {
        "foundryAgentId": {"value": "prompt-id"},
        "hostedAgentId": {"value": "hosted-id"},
        "apimPublicNetworkAccess": {"value": "Disabled"},
    }
    query = args[args.index("--query") + 1]
    if query == "properties.parameters":
        print(json.dumps(parameters))
    else:
        print(parameters[query.split(".")[2]]["value"] if state["existing"] else "")
elif args[:3] == ["deployment", "group", "create"]:
    mode = next(a.split("=", 1)[1] for a in args if a.startswith("apimPublicNetworkAccess="))
    state["gateway"] = True
    state["access"] = mode
    save()
    if mode == "Enabled" and os.environ.get("FAIL_DEPLOY"):
        sys.exit(42)
    print(json.dumps({
        "setupJobName": {"value": "job-setup-agents"},
        "testJobName": {"value": "job-gateway-tests"},
        "gatewayUrl": {"value": "https://gateway.example"},
        "consoleUrl": {"value": "https://console.example"},
    }))
elif args[:2] == ["apim", "list"]:
    print("test-gateway" if state["gateway"] else "")
elif args[:2] == ["apim", "update"]:
    if os.environ.get("FAIL_LOCKDOWN"):
        sys.exit("lockdown failed")
    state["access"] = "Disabled"
    save()
elif args[:2] == ["apim", "show"]:
    print(state["access"])
elif args[:3] == ["containerapp", "job", "start"]:
    print("setup-execution")
elif args[:4] == ["containerapp", "job", "execution", "show"]:
    print(os.environ.get("JOB_STATUS", "Succeeded"))
elif args[:4] == ["containerapp", "job", "logs", "show"]:
    if not os.environ.get("EMPTY_LOGS"):
        print('{"foundryAgentId": "prompt-id"}')
        print('{"hostedAgentId": "hosted-id"}')
else:
    sys.exit(f"unexpected az call: {args}")
"""


class DeployTests(unittest.TestCase):
    def run_deploy(self, existing=False, **settings):
        with tempfile.TemporaryDirectory() as directory:
            temp = Path(directory)
            az = temp / "az"
            az.write_text(FAKE_AZ)
            az.chmod(0o755)
            sleep = temp / "sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            state = temp / "state.json"
            state.write_text(json.dumps({
                "existing": existing, "gateway": existing, "access": "Disabled",
            }))
            calls = temp / "calls.jsonl"
            env = {
                **os.environ,
                "PATH": f"{temp}{os.pathsep}{os.environ['PATH']}",
                "TMPDIR": str(temp),
                "USER_OBJECT_ID": "test-user",
                "FOUNDRY_AGENT_ID": "",
                "HOSTED_AGENT_ID": "",
                "FAKE_STATE": str(state),
                "FAKE_CALLS": str(calls),
                **settings,
            }
            result = subprocess.run(
                ["bash", str(ROOT / "deploy.sh"), "test-sub", "test-rg"],
                env=env, capture_output=True, text=True, timeout=30,
            )
            history = [json.loads(line) for line in calls.read_text().splitlines()]
            self.assertEqual(list(temp.glob("ai-gateway.*")), [], "temporary outputs were not removed")
            return result, json.loads(state.read_text()), history

    def test_new_gateway_is_private_before_agent_setup(self):
        result, state, calls = self.run_deploy()
        self.assertEqual(result.returncode, 0, result.stderr)
        lock = next(i for i, c in enumerate(calls) if c[:2] == ["apim", "update"])
        setup = next(i for i, c in enumerate(calls) if c[:3] == ["containerapp", "job", "start"])
        self.assertLess(lock, setup)
        self.assertEqual(state["access"], "Disabled")
        self.assertIn("--subscription test-sub -g test-rg", result.stdout)

    def test_setup_failure_leaves_gateway_private(self):
        result, state, _ = self.run_deploy(JOB_STATUS="Failed")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(state["access"], "Disabled")
        self.assertIn("ended with Failed", result.stdout + result.stderr)

    def test_failed_initial_deployment_attempts_lockdown(self):
        result, state, calls = self.run_deploy(FAIL_DEPLOY="1")
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual(state["access"], "Disabled")
        self.assertFalse(any(c[:3] == ["containerapp", "job", "start"] for c in calls))

    def test_lockdown_failure_stops_before_agent_setup(self):
        result, _, calls = self.run_deploy(FAIL_LOCKDOWN="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(c[:3] == ["containerapp", "job", "start"] for c in calls))
        self.assertIn("public access", result.stderr.lower())

    def test_existing_gateway_reuses_agent_ids_without_public_access(self):
        result, state, calls = self.run_deploy(existing=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(state["access"], "Disabled")
        self.assertFalse(any("apimPublicNetworkAccess=Enabled" in c for c in calls))
        self.assertFalse(any(c[:3] == ["containerapp", "job", "start"] for c in calls))
        deployment = next(c for c in calls if c[:3] == ["deployment", "group", "create"])
        self.assertIn("foundryAgentId=prompt-id", deployment)
        self.assertIn("hostedAgentId=hosted-id", deployment)

    def test_missing_agent_logs_fail_with_recovery_instructions(self):
        result, state, _ = self.run_deploy(EMPTY_LOGS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(state["access"], "Disabled")
        self.assertIn("Could not read the agent IDs", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
