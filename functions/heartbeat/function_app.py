"""Heartbeat — Timer-triggered health check for the Foundry Helper agent.

Runs every 30 seconds, invokes the deployed agent via the Foundry MCP
server at mcp.ai.azure.com, and logs health status with response time
to Application Insights.
"""

import json
import logging
import os
import time

import azure.functions as func
from azure.identity import DefaultAzureCredential
from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client

app = func.FunctionApp()

logger = logging.getLogger("heartbeat")

# Environment-driven configuration
PROJECT_ENDPOINT = os.environ.get("AZURE_AI_PROJECT_ENDPOINT", "")
AGENT_NAME = os.environ.get("AGENT_NAME", "foundry-helper")
HEALTH_CHECK_PROMPT = "health check — respond with OK"
FOUNDRY_MCP_URL = "https://mcp.ai.azure.com"
MCP_SCOPE = "https://ai.azure.com/.default"


def _get_bearer_token() -> str:
    """Obtain a bearer token via managed identity / CLI."""
    client_id = os.environ.get("AZURE_CLIENT_ID", "")
    credential = DefaultAzureCredential(
        managed_identity_client_id=client_id if client_id else None,
    )
    return credential.get_token(MCP_SCOPE).token


async def _invoke_via_mcp() -> str:
    """Call the agent through the Foundry MCP server."""
    token = _get_bearer_token()
    headers = {"Authorization": f"Bearer {token}"}

    async with streamablehttp_client(FOUNDRY_MCP_URL, headers=headers) as (
        read_stream,
        write_stream,
        _,
    ):
        async with ClientSession(read_stream, write_stream) as session:
            await session.initialize()

            result = await session.call_tool(
                "agent_invoke",
                arguments={
                    "projectEndpoint": PROJECT_ENDPOINT,
                    "agentName": AGENT_NAME,
                    "inputText": HEALTH_CHECK_PROMPT,
                },
            )

            # Extract text from MCP tool result
            for content in result.content:
                if hasattr(content, "text"):
                    return content.text
            return ""


@app.timer_trigger(
    schedule="*/30 * * * * *",
    arg_name="timer",
    run_on_startup=False,
)
def heartbeat(timer: func.TimerRequest) -> None:
    """Ping the Foundry Helper agent and log health status."""
    import asyncio

    if timer.past_due:
        logger.warning("Heartbeat timer is past due — skipping this tick")
        return

    start = time.monotonic()
    try:
        reply_text = asyncio.run(_invoke_via_mcp())
        elapsed_ms = (time.monotonic() - start) * 1000

        # Try to parse as JSON to get the agent reply
        try:
            data = json.loads(reply_text)
            agent_reply = ""
            for item in data.get("output", []):
                if item.get("type") == "message" and item.get("role") == "assistant":
                    for c in item.get("content", []):
                        if c.get("type") == "output_text":
                            agent_reply = c.get("text", "")
                            break
            reply_text = agent_reply or reply_text[:100]
        except (json.JSONDecodeError, TypeError):
            reply_text = reply_text[:100]

        logger.info(
            "HEALTHY | agent=%s | elapsed=%.0fms | reply=%s",
            AGENT_NAME,
            elapsed_ms,
            reply_text,
        )

    except Exception as exc:
        elapsed_ms = (time.monotonic() - start) * 1000
        logger.error(
            "UNHEALTHY | agent=%s | elapsed=%.0fms | error=%s",
            AGENT_NAME,
            elapsed_ms,
            str(exc),
        )
