"""Heartbeat — Timer-triggered health check for the Foundry Helper agent.

Runs every 30 seconds, invokes the deployed agent via the Foundry
Responses API, and logs health status with response time to
Application Insights.

Supports both local (localhost:8088) and remote (Foundry) agent endpoints
via the AGENT_ENDPOINT environment variable.
"""

import json
import logging
import os
import time
import urllib.request

import azure.functions as func

app = func.FunctionApp()

logger = logging.getLogger("heartbeat")

# Environment-driven configuration
# For local dev: AGENT_ENDPOINT=http://localhost:8088/responses
# For deployed:  AGENT_ENDPOINT={project_endpoint}/applications/{name}/protocols/openai/responses?api-version=2025-11-15-preview
AGENT_ENDPOINT = os.environ.get(
    "AGENT_ENDPOINT", "http://localhost:8088/responses"
)
AGENT_NAME = os.environ.get("AGENT_NAME", "foundry-helper")
HEALTH_CHECK_PROMPT = "health check — respond with OK"


def _get_auth_header() -> dict:
    """Return auth header if needed (not needed for local)."""
    if "localhost" in AGENT_ENDPOINT or "127.0.0.1" in AGENT_ENDPOINT:
        return {}

    from azure.identity import DefaultAzureCredential

    client_id = os.environ.get("AZURE_CLIENT_ID", "")
    credential = DefaultAzureCredential(
        managed_identity_client_id=client_id if client_id else None,
    )
    token = credential.get_token("https://ai.azure.com/.default").token
    return {"Authorization": f"Bearer {token}"}


def _invoke_agent() -> dict:
    """Call the agent's Responses API endpoint."""
    body = json.dumps({
        "input": HEALTH_CHECK_PROMPT,
        "stream": False,
    }).encode()

    headers = {"Content-Type": "application/json"}
    headers.update(_get_auth_header())

    req = urllib.request.Request(
        AGENT_ENDPOINT, data=body, headers=headers, method="POST",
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
        result = _invoke_agent()
        elapsed_ms = (time.monotonic() - start) * 1000

        # Extract the assistant reply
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
