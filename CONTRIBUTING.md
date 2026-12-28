# Contributing

Keep examples simple and measurable.

## Add a policy

Every policy should include:

- Required or optional status
- Identity and authorization requirements
- HTTP result behavior
- Cost or latency impact
- Test cases
- Known API Management tier limitations

Change the rate-limit and token-limit policy in `apim-rate-limit-toolkit` first, then copy it here.

## Validate changes

```bash
python3 -m unittest discover -s tests -p policy_contract_test.py
python3 -m unittest discover -s tests -p test_reference_template.py
az bicep build --file infra/main.bicep --stdout >/dev/null
az bicep build --file infra/reference.bicep --stdout >/dev/null
```

Live Azure tests require an existing lab and explicit approval.
