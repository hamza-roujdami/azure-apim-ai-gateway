"""Simulated external application (app-b), hosted on Container Apps.

An internal HTTP service. Each call sends an APIM subscription key and an Entra app token.
The token comes from the app registration, which trusts this app's managed identity
(workload identity federation), so no secret or certificate is stored.
This simulates an external app's authentication, not its network path.
"""

import json
import os
from contextlib import asynccontextmanager
from typing import Literal

import httpx2
from azure.identity.aio import ClientAssertionCredential, ManagedIdentityCredential
from fastapi import FastAPI
from pydantic import BaseModel

from external_client import GatewayAuth, agent_answer, gateway_origin, run, setting

SCENARIOS = ("rest", "responses", "embeddings", "mcp", "agent")


def summarize(scenario, result):
    """A short, display-safe summary of a gateway result."""
    if scenario == "responses":
        return "".join(
            part.get("text", "")
            for item in result.get("output", []) if item.get("type") == "message"
            for part in item.get("content", [])
        )[:500]
    if scenario == "embeddings":
        data = result.get("data") or [{}]
        return f"{len(data[0].get('embedding', []))} dimensions"
    if scenario == "mcp":
        return " ".join(c.get("text", "") for c in result.get("content", []) if c.get("type") == "text")[:500]
    if scenario == "agent":
        return agent_answer(result)[:500]
    return json.dumps(result)[:500]


async def run_scenario(client, gateway, scenario, model, embedding):
    """Run one scenario. Logs status only, never credentials or response bodies."""
    deployment = {"responses": model, "embeddings": embedding}.get(scenario, "")
    detail = ""
    try:
        result = await run(client, gateway, scenario, deployment)
        event = {"scenario": scenario, "status": "result_received" if scenario == "mcp" else "completed"}
        detail = summarize(scenario, result)
    except httpx2.HTTPStatusError as error:
        event = {"scenario": scenario, "status": "error", "http_status": error.response.status_code}
    except Exception as error:
        event = {"scenario": scenario, "status": "error", "error_type": type(error).__name__}
    print(json.dumps(event), flush=True)
    return {**event, "detail": detail}


async def run_cycle(client, gateway, model, embedding):
    return [await run_scenario(client, gateway, s, model, embedding) for s in SCENARIOS]


def settings():
    audience = setting("TOKEN_AUDIENCE")
    if audience.endswith(("/", "/.default")) or any(c.isspace() for c in audience):
        raise ValueError("TOKEN_AUDIENCE must be a resource identifier without a trailing slash")
    return {
        "gateway": gateway_origin(setting("APIM_URL")),
        "audience": audience,
        "model": setting("MODEL_DEPLOYMENT"),
        "embedding": setting("EMBEDDING_DEPLOYMENT"),
    }


@asynccontextmanager
async def lifespan(app):
    config = settings()
    async with ManagedIdentityCredential(client_id=setting("IDENTITY_CLIENT_ID")) as identity:
        async def assertion():
            return (await identity.get_token("api://AzureADTokenExchange/.default")).token

        async with ClientAssertionCredential(setting("TENANT_ID"), setting("ENTRA_APP_ID"), assertion) as credential:
            auth = GatewayAuth(credential, config["gateway"], config["audience"], setting("APIM_KEY"))
            async with httpx2.AsyncClient(auth=auth, follow_redirects=False, timeout=60, trust_env=False) as client:
                app.state.client, app.state.config = client, config
                yield


app = FastAPI(title="external-app", lifespan=lifespan)


class Run(BaseModel):
    scenario: Literal["all", "rest", "responses", "embeddings", "mcp", "agent"] = "all"


@app.get("/healthz")
async def healthz():
    return {"status": "ok"}


@app.post("/run")
async def run_endpoint(body: Run):
    c = app.state.config
    if body.scenario == "all":
        results = await run_cycle(app.state.client, c["gateway"], c["model"], c["embedding"])
    else:
        results = [await run_scenario(app.state.client, c["gateway"], body.scenario, c["model"], c["embedding"])]
    return {"consumer": "external-app", "results": results}
