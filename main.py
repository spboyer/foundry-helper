"""Foundry Helper — A hosted agent for managing Microsoft Foundry projects.

This agent uses the GitHub Copilot SDK adapter to expose a Foundry-compatible
Responses API endpoint. It comes pre-loaded with Azure Skills (from
microsoft/azure-skills) providing 20+ curated skills and MCP servers for
live Azure and Foundry operations.

Usage
-----
1. Start the agent server locally (defaults to 0.0.0.0:8088)::

       python main.py

2. Test with a non-streaming request::

       curl -sS -H "Content-Type: application/json" \\
         -X POST http://localhost:8088/responses \\
         -d '{"input":"List my Foundry projects","stream":false}'

3. Test with a streaming request (SSE)::

       curl -N -H "Content-Type: application/json" \\
         -X POST http://localhost:8088/responses \\
         -d '{"input":"What AI models are available in Foundry?","stream":true}'

Environment variables
---------------------
AZURE_AI_FOUNDRY_RESOURCE_URL
    Azure AI Foundry resource URL for BYOK mode.
AZURE_AI_FOUNDRY_API_KEY
    Static API key for local dev (falls back to DefaultAzureCredential).
COPILOT_MODEL
    Model deployment name (default: gpt-4.1).
TOOL_ACL_PATH
    Path to YAML tool ACL file (default: tools_acl.yaml beside this script).
GITHUB_TOKEN
    GitHub PAT for Copilot SDK authentication.
"""

import asyncio
import logging
import os
from pathlib import Path

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(name)s: %(message)s",
)
logger = logging.getLogger(__name__)

from azure.ai.agentserver.copilot import from_copilot

# Resolve the ACL file: TOOL_ACL_PATH env var takes priority; otherwise fall
# back to tools_acl.yaml sitting next to this script.
_HERE = Path(__file__).parent
_DEFAULT_ACL = _HERE / "tools_acl.yaml"

_acl_path = os.getenv("TOOL_ACL_PATH") or (
    str(_DEFAULT_ACL) if _DEFAULT_ACL.exists() else None
)


async def main() -> None:
    logger.info("Starting Foundry Helper agent...")
    if _acl_path:
        logger.info("Tool ACL: %s", _acl_path)
    else:
        logger.warning("No tool ACL configured — all tools will be approved")

    agent = from_copilot(acl_path=_acl_path)
    await agent.run_async()


if __name__ == "__main__":
    asyncio.run(main())
