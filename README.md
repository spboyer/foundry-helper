# foundry-helper

A Microsoft Foundry hosted agent powered by GitHub Copilot SDK, pre-loaded with [Azure Skills](https://github.com/microsoft/azure-skills) for managing Foundry projects, models, agents, and evaluations.

## What It Does

This agent exposes the Foundry Responses API and uses the Copilot SDK with 20+ Azure skills and MCP servers (Azure MCP, Foundry MCP) to perform live Azure and Foundry operations:

- **Create and manage Foundry projects** — provision resources, configure connections
- **Deploy and invoke agents** — containerize, push to ACR, register hosted agents
- **Run evaluations** — batch evals, prompt optimization, dataset management
- **Model operations** — discover, deploy, benchmark, and compare models
- **Azure resource management** — via 200+ Azure MCP tools across 40+ services

## Architecture

```
┌─────────────────────────────────────────────────┐
│            Foundry Agent Service                 │
│                                                  │
│  ┌────────────────────────────────────────────┐  │
│  │  foundry-helper container                  │  │
│  │                                            │  │
│  │  CopilotAdapter (agentserver-copilot)      │  │
│  │  ├── Copilot SDK session                   │  │
│  │  ├── Azure Skills (20+ skills)             │  │
│  │  ├── Azure MCP Server (200+ tools)         │  │
│  │  ├── Foundry MCP                           │  │
│  │  └── ToolAcl (tools_acl.yaml)              │  │
│  └────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────┘
```

## Prerequisites

- Python 3.11+
- Node.js 18+ (for MCP servers)
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (`az login`)
- [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/) (`azd auth login`)
- Docker (for container builds)
- GitHub authentication (`gh auth login` or `GITHUB_TOKEN`)

## Local Development

```bash
# Install dependencies
uv venv && source .venv/bin/activate
uv pip install -r requirements.txt

# Configure environment
cp .env.template .env
# Edit .env with your settings

# Run the agent
python main.py
```

The server starts on `http://0.0.0.0:8088`.

### Test with REST calls

**Non-streaming:**
```bash
curl -sS -H "Content-Type: application/json" \
  -X POST http://localhost:8088/responses \
  -d '{"input":"What AI models are available in Foundry?","stream":false}'
```

**Streaming (SSE):**
```bash
curl -N -H "Content-Type: application/json" \
  -X POST http://localhost:8088/responses \
  -d '{"input":"List my Foundry projects","stream":true}'
```

**Health checks:**
```bash
curl http://localhost:8088/liveness
curl http://localhost:8088/readiness
```

## Docker Build

```bash
docker build --platform linux/amd64 -t foundry-helper:latest .
```

## Deploy to Azure

### Using azd

```bash
azd up
```

### Manual Deployment to Foundry Agent Service

1. Build and push the container:
```bash
az acr login --name <acr-name>
docker build --platform linux/amd64 -t <acr-name>.azurecr.io/foundry-helper:latest .
docker push <acr-name>.azurecr.io/foundry-helper:latest
```

2. Register as a hosted agent:
```python
from azure.ai.projects import AIProjectClient
from azure.ai.projects.models import (
    ImageBasedHostedAgentDefinition,
    ProtocolVersionRecord,
    AgentProtocol,
)
from azure.identity import DefaultAzureCredential

client = AIProjectClient(
    endpoint="https://<project>.services.ai.azure.com/api/projects/<name>",
    credential=DefaultAzureCredential(),
)

agent = client.agents.create_version(
    agent_name="foundry-helper",
    definition=ImageBasedHostedAgentDefinition(
        container_protocol_versions=[
            ProtocolVersionRecord(protocol=AgentProtocol.RESPONSES, version="v1")
        ],
        cpu="1",
        memory="2Gi",
        image="<acr>.azurecr.io/foundry-helper:latest",
        environment_variables={
            "COPILOT_MODEL": "gpt-4.1",
            "TOOL_ACL_PATH": "/app/tools_acl.yaml",
        },
    ),
)
print(f"Agent created: {agent.name} v{agent.version}")
```

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `COPILOT_MODEL` | `gpt-5` | Model for Copilot sessions |
| `TOOL_ACL_PATH` | `tools_acl.yaml` | Path to YAML tool ACL file |
| `AZURE_AI_FOUNDRY_RESOURCE_URL` | — | Foundry endpoint for BYOK mode |
| `AZURE_AI_FOUNDRY_API_KEY` | — | API key for local dev (not for prod) |
| `GITHUB_TOKEN` | — | GitHub PAT for Copilot SDK auth |
| `AZURE_CLIENT_ID` | — | Managed Identity client ID (set by infra) |

## Tool Access Control

The `tools_acl.yaml` file controls which tools the agent can use. Key policies:

- **Default deny** — only explicitly allowed operations are permitted
- **Azure CLI** — `az` and `azd` commands are allowed
- **MCP tools** — all MCP read tools allowed; delete operations denied
- **Shell** — safe inspection commands allowed; destructive commands blocked
- **URLs** — only Microsoft, Azure, and GitHub domains allowed

## Project Structure

```
foundry-helper/
├── main.py                  # Agent entry point
├── agent.yaml               # AgentSchema definition (for azd ai agent)
├── tools_acl.yaml           # Tool access control rules
├── Dockerfile               # Container image definition
├── requirements.txt         # Python dependencies
├── pyproject.toml           # Project metadata
├── azure.yaml               # azd service configuration
├── .env.template            # Environment variable template
├── .foundry/
│   └── agent-metadata.yaml  # Foundry workspace metadata
├── scripts/
│   └── install-skills.sh    # Azure Skills installer (used in Docker build)
└── infra/
    ├── main.bicep            # Subscription-scoped entry point
    └── resources.bicep       # Resource definitions (ACR, ACA, KV, etc.)
```

## agent.yaml (AgentSchema)

The `agent.yaml` follows the [AgentSchema](https://microsoft.github.io/AgentSchema/) spec — the declarative format used by `azd ai agent` and Microsoft Foundry:

```yaml
name: foundry-helper
kind: hosted
protocols:
  - protocol: responses
    version: v1
dockerfilePath: ./Dockerfile
resources:
  cpu: "1"
  memory: 2Gi
```

Deploy with the azd AI agent extension:
```bash
azd extension install azure.ai.agents
azd ai agent init
azd ai agent deploy
```

## Based On

- [azure-ai-agentserver-copilot](https://github.com/tonybaloney/azure-sdk-for-python/tree/agentserver-copilot/sdk/agentserver/azure-ai-agentserver-copilot) — Copilot SDK adapter for Foundry Agent Server
- [microsoft/azure-skills](https://github.com/microsoft/azure-skills) — Azure Skills plugin with MCP servers
