"""Chainlit test console. The only public endpoint of the lab.

Anonymous access is for lab use only: anyone with the URL can trigger paid calls.
Every call is made server-side with the UI's managed identity. No token reaches the browser.
Each chat profile is one APIM consumer.
"""

import os

import chainlit as cl
import httpx
from azure.identity.aio import ManagedIdentityCredential

FOUNDRY_SCOPE = "https://ai.azure.com/.default"
TIMEOUT = httpx.Timeout(180, connect=10)
credential = None

PROFILES = {
    "Foundry prompt agent": "A Foundry prompt agent. Model and MCP server through APIM, using the project and agent identities.",
    "Foundry hosted agent": "A Foundry hosted agent (Agent Framework). Model, REST API and MCP through APIM, using the agent identity.",
    "Agent on Container Apps": "An Agent Framework agent on Container Apps. Model, REST API and MCP through APIM, using a managed identity.",
    "External app": "A simulated external app. APIM subscription key plus an Entra app token, no stored secret.",
}
STARTERS = {
    "External app": [("Run all scenarios", "all"), ("REST API", "rest"), ("Model (Responses)", "responses"), ("Embeddings", "embeddings"), ("MCP tool", "mcp"), ("Agent (A2A)", "agent")],
}
AGENT_STARTERS = [("Order status", "What is the status of order ORD-1001?"), ("Recent orders", "List the recent orders.")]


def env(name):
    value = os.environ.get(name, "").strip()
    if not value:
        raise RuntimeError(f"{name} is not configured")
    return value


async def foundry_token():
    global credential
    if credential is None:
        credential = ManagedIdentityCredential(client_id=os.environ.get("AZURE_CLIENT_ID"))
    return (await credential.get_token(FOUNDRY_SCOPE)).token


def response_text(body):
    """Text from a Responses API body."""
    if body.get("output_text"):
        return body["output_text"]
    return "".join(
        part.get("text", "")
        for item in body.get("output", []) if item.get("type") == "message"
        for part in item.get("content", []) if part.get("type") == "output_text"
    )


async def call_consumer(profile, text, http):
    if profile == "Agent on Container Apps":
        response = await http.post(f"{env('ACA_AGENT_URL')}/ask", json={"question": text})
        response.raise_for_status()
        return response.json()["answer"]
    if profile == "External app":
        scenario = text.strip().lower() if text.strip().lower() in {"all", "rest", "responses", "embeddings", "mcp", "agent"} else "all"
        response = await http.post(f"{env('EXTERNAL_APP_URL')}/run", json={"scenario": scenario})
        response.raise_for_status()
        return "\n".join(
            f"- **{r['scenario']}**: {r['status']}{' ' + str(r['http_status']) if r.get('http_status') else ''}"
            f"{' - ' + r['detail'] if r.get('detail') else ''}"
            for r in response.json()["results"]
        )
    project = env("PROJECT_ENDPOINT").rstrip("/")
    headers = {"Authorization": f"Bearer {await foundry_token()}"}
    if profile == "Foundry prompt agent":
        url = f"{project}/openai/v1/responses"
        body = {"input": text, "agent_reference": {"type": "agent_reference", "name": env("PROMPT_AGENT_NAME")}}
    elif profile == "Foundry hosted agent":
        url = f"{project}/agents/{env('HOSTED_AGENT_NAME')}/endpoint/protocols/openai/responses?api-version=v1"
        body = {"input": text}
    else:
        raise ValueError("unknown consumer")
    response = await http.post(url, json=body, headers=headers)
    response.raise_for_status()
    result = response.json()
    status = result.get("status")
    if status and status != "completed":
        return f"The agent response ended with status **{status}**."
    return response_text(result) or "(no text in the answer)"


@cl.set_chat_profiles
async def chat_profiles(user=None):
    return [cl.ChatProfile(name=name, markdown_description=description) for name, description in PROFILES.items()]


@cl.set_starters
async def starters(user=None, language=None):
    return [cl.Starter(label=label, message=message) for label, message in AGENT_STARTERS]


@cl.on_chat_start
async def start():
    profile = cl.user_session.get("chat_profile")
    if profile in STARTERS:
        actions = [cl.Action(name="scenario", payload={"scenario": s}, label=label) for label, s in STARTERS[profile]]
        await cl.Message(content="Pick a scenario, or type one: all, rest, responses, embeddings, mcp, agent.", actions=actions).send()


@cl.action_callback("scenario")
async def on_scenario(action):
    await answer(action.payload["scenario"])


@cl.on_message
async def on_message(message):
    await answer(message.content)


async def answer(text):
    profile = cl.user_session.get("chat_profile") or "Agent on Container Apps"
    async with cl.Step(name=profile, type="tool") as step:
        try:
            async with httpx.AsyncClient(timeout=TIMEOUT, follow_redirects=False) as http:
                content = await call_consumer(profile, text, http)
        except httpx.HTTPStatusError as error:
            content = f"The consumer answered HTTP {error.response.status_code}."
        except Exception as error:
            content = f"Call failed: {type(error).__name__}."
        step.output = content
    await cl.Message(content=content, author=profile).send()
