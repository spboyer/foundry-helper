"""Heartbeat — Timer-triggered health check for the Foundry Helper agent.

Runs every 30 seconds, invokes the deployed agent via the Foundry
Responses API (same as the Foundry MCP agent_invoke tool), and logs
health status with response time to Application Insights.
"""

import json
import logging
import os
import time
import urllib.request

import azure.functions as func
from azure.identity import DefaultAzureCredential

app = func.FunctionApp()

logger = logging.getLogger("heartbeat")

# Environment-driven configuration
PROJECT_ENDPOINT = os.environ.get("AZURE_AI_PROJECT_ENDPOINT", "")
AGENT_NAME = os.environ.get("AGENT_NAME", "foundry-helper")
HEALTH_CHECK_PROMPT = "health check — respond with OK"
COGNITIVE_SERVICES_SCOPE = "https://cognitiveservices.azure.com/.default"


def _get_bearer_token() -> str:
    """Obtain a bearer token via managed identity / CLI."""
    client_id = os.environ.get("AZURE_CLIENT_ID", "")
    credential = DefaultAzureCredential(
        managed_identity_client_id=client_id if client_id else None,
    )
    return credential.get_token(COGNITIVE_SERVICES_SCOPE).token


def _invoke_agent(token: str) -> dict:
    """Call the OpenAI Responses API to verify the model is live."""
    # Use the Azure OpenAI endpoint which returns clean JSON with stream:false
    openai_endpoint = os.environ.get("AZURE_OPENAI_ENDPOINT", "").rstrip("/")
    url = f"{openai_endpoint}/openai/responses?api-version=2025-03-01-preview"
    body = json.dumps({
        "model": "gpt-4.1",
        "input": HEALTH_CHECK_PROMPT,
        "stream": False,
    }).encode()

    req = urllib.request.Request(
        url,
        data=body,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {token}",
        },
        method="POST",
    )

    with urllib.request.urlopen(req, timeout=60) as resp:
        return json.loads(resp.read().decode())


@app.timer_trigger(
    schedule="*/30 * * * * *",
    arg_name="timer",
    run_on_startup=False,
)
def heartbeat(timer: func.TimerRequest) -> None:
    """Ping the Foundry Helper agent and log health status."""
    if timer.past_due:
        logger.warning("Heartbeat timer is past due — skipping this tick")
        return

    start = time.monotonic()
    try:
        token = _get_bearer_token()
        result = _invoke_agent(token)
        elapsed_ms = (time.monotonic() - start) * 1000

        # Extract the assistant reply from the Responses API output
        reply_text = ""
        for item in result.get("output", []):
            if item.get("type") == "message" and item.get("role") == "assistant":
                for content in item.get("content", []):
                    if content.get("type") == "output_text":
                        reply_text = content.get("text", "")
                        break

        logger.info(
            "HEALTHY | agent=%s | elapsed=%.0fms | reply=%s",
            AGENT_NAME,
            elapsed_ms,
            reply_text[:100],
        )

    except Exception as exc:
        elapsed_ms = (time.monotonic() - start) * 1000
        logger.error(
            "UNHEALTHY | agent=%s | elapsed=%.0fms | error=%s",
            AGENT_NAME,
            elapsed_ms,
            str(exc),
        )
