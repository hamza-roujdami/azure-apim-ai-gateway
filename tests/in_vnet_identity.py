"""Credentials for running the lab checks inside the private network."""

import os
from urllib.parse import urlsplit


def load_config(env=None):
    env = os.environ if env is None else env
    names = (
        "APIM_URL",
        "TOKEN_AUDIENCE",
        "TENANT_ID",
        "APP_B_CLIENT_ID",
        "APP_B_IDENTITY_CLIENT_ID",
        "TESTER_IDENTITY_CLIENT_ID",
        "APIM_KEY_APP_B",
        "APIM_KEY_MASTER",
    )
    missing = [name for name in names if not env.get(name, "").strip()]
    if missing:
        raise ValueError(f"Missing in-network test settings: {', '.join(missing)}")
    values = {name: env[name].strip() for name in names}
    url = urlsplit(values["APIM_URL"])
    if (
        url.scheme != "https"
        or not url.hostname
        or url.username is not None
        or url.password is not None
        or url.path not in ("", "/")
        or url.query
        or url.fragment
    ):
        raise ValueError("APIM_URL must be an HTTPS origin")
    _ = url.port
    audience = values["TOKEN_AUDIENCE"]
    if audience.endswith("/") or audience.endswith("/.default") or any(c.isspace() for c in audience):
        raise ValueError("TOKEN_AUDIENCE must be a resource identifier without a trailing slash or scope")
    return values


def credentials(config):
    # Import only for the in-network mode; the existing workstation runner
    # does not require the Azure Identity package.
    from azure.identity import ClientAssertionCredential, ManagedIdentityCredential

    scope = f"{config['TOKEN_AUDIENCE']}/.default"
    with ManagedIdentityCredential(client_id=config["APP_B_IDENTITY_CLIENT_ID"]) as app_identity:
        def assertion():
            return app_identity.get_token("api://AzureADTokenExchange/.default").token

        with ClientAssertionCredential(config["TENANT_ID"], config["APP_B_CLIENT_ID"], assertion) as app:
            app_token = app.get_token(scope).token

    with ManagedIdentityCredential(client_id=config["TESTER_IDENTITY_CLIENT_ID"]) as tester:
        tester_token = tester.get_token(scope).token

    keys = {
        "app-b": config["APIM_KEY_APP_B"],
        "all APIs": config["APIM_KEY_MASTER"],
        "wrong": "0" * 32,
    }
    return keys, {"app-b": app_token, "you": tester_token}
