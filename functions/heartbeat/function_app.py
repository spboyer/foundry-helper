"""Heartbeat — Timer-triggered health check for the Foundry Helper agent.

Runs every 30 seconds, invokes the deployed agent via the Copilot SDK
using BYOK with managed identity bearer tokens, and logs health status
with response time to Application Insights.
"""

import asyncio
import logging
import os
import time

import azure.functions as func
from azure.identity import DefaultAzureCredential

app = func.FunctionApp()

logger = logging.getLogger("heartbeat")

# Environment-driven configuration (no hardcoded endpoints)
AZURE_OPENAI_ENDPOINT = os.environ.get("AZURE_OPENAI_ENDPOINT", "")
AGENT_NAME = os.environ.get("AGENT_NAME", "foundry-helper")
MODEL = os.environ.get("COPILOT_MODEL", "gpt-4.1")
HEALTH_CHECK_PROMPT = "health check — respond with OK"
COGNITIVE_SERVICES_SCOPE = "https://cognitiveservices.azure.com/.default"


def _get_bearer_token() -> str:
    """Obtain a bearer token for Azure AI via managed identity / CLI."""
    client_id = os.environ.get("AZURE_CLIENT_ID", "")
    credential = DefaultAzureCredential(
        managed_identity_client_id=client_id if client_id else None,
    )
    return credential.get_token(COGNITIVE_SERVICES_SCOPE).token


async def _check_agent() -> str:
    """Create a Copilot SDK session and send a health-check prompt."""
    from copilot import CopilotClient
    from copilot.types import PermissionHandler

    token = _get_bearer_token()
    base_url = f"{AZURE_OPENAI_ENDPOINT.rstrip('/')}/openai/v1/"

    client = CopilotClient()
    await client.start()

    try:
        session = await client.create_session(
            on_permission_request=PermissionHandler.approve_all,
            model=MODEL,
            provider={
                "type": "openai",
                "base_url": base_url,
                "bearer_token": token,
                "wire_api": "responses",
            },
        )

        response = await session.send_and_wait({"prompt": HEALTH_CHECK_PROMPT})
        await session.disconnect()
        return response.data.content if response else ""
    finally:
        await client.stop()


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
        reply_text = asyncio.run(_check_agent())
        elapsed_ms = (time.monotonic() - start) * 1000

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
