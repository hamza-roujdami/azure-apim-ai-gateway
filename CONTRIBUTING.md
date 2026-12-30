# Contributing

Keep it simple. Every change should make the reference easier to follow, not bigger.

## Add or change a policy

Say whether the policy is required or optional, what the caller gets back (status code and reason),
and what it costs in latency or money. Add a check to `tests/test.py` or a contract test.

`gateway/policies/rate-limits.xml` and `token-limits.xml` come from `apim-rate-limit-toolkit`.
Change them there first, then copy them here.

## Validate changes

```bash
python3 -m unittest discover -s tests -p '*_test.py'
PYTHONPATH=app/consumers python3 -m unittest tests/test_external_client.py tests/test_setup_agents.py
python3 -m unittest discover -s app/consumers/hosted_agent -p 'test_*.py'
python3 -m unittest discover -s tests -p test_ui.py   # in a venv with app/ui/requirements.txt
az bicep build --file main.bicep --stdout >/dev/null
```

Live Azure tests need a deployed lab and the owner's approval. Never commit keys, tokens or customer data.
