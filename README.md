# foundry-helper

A Microsoft Foundry hosted agent powered by the [GitHub Copilot SDK adapter](https://github.com/tonybaloney/azure-sdk-for-python/tree/agentserver-copilot/sdk/agentserver/azure-ai-agentserver-copilot), pre-loaded with [Azure Skills](https://github.com/microsoft/azure-skills) for managing Foundry projects, models, agents, and evaluations.

## What It Does

This agent runs as a **hosted agent on ADC (Azure Dev Compute)** via the Foundry Agent Service. It uses the Copilot SDK with 20+ Azure skills and MCP servers to perform live Azure and Foundry operations:

- **Create and manage Foundry projects** — provision resources, configure connections
- **Deploy and invoke agents** — containerize, push to ACR, register hosted agents
- **Run evaluations** — batch evals, prompt optimization, dataset management
- **Model operations** — discover, deploy, benchmark, and compare models
- **Azure resource management** — via 200+ Azure MCP tools across 40+ services

## Architecture

```
┌─────────────────────────────────────────────────┐
│         Foundry Agent Service (ADC)              │
│                                                  │
│  ┌────────────────────────────────────────────┐  │
│  │  foundry-helper container                  │  │
│  │                                            │  │
│  │  CopilotAdapter (agentserver-copilot)      │  │
│  │  ├── Copilot SDK session (port 8088)       │  │
│  │  ├── Azure Skills (20+ skills)             │  │
│  │  ├── Azure MCP Server (200+ tools)         │  │
│  │  ├── Foundry MCP                           │  │
│  │  └── ToolAcl (tools_acl.yaml)              │  │
│  └────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────┘
```

## Prerequisites

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) — `az login`
- [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/) (v1.23+) — `azd auth login`
- [azd AI agent extension](https://aka.ms/azd-ai-agent-docs):
  ```bash
  azd extension install azure.ai.agents
  ```
- Docker Desktop (running, for local builds)
- A GitHub PAT token with Copilot access

## Quick Start — Deploy to Foundry

### 1. Clone and configure

```bash
git clone <this-repo>
cd foundry-helper

# Set your GitHub token (required for Copilot SDK)
cp .env.template .env
# Edit .env and set GITHUB_TOKEN=ghp_...
```

### 2. Initialize the agent project

If starting fresh (no existing Foundry project):
```bash
azd ai agent init --src . --model gpt-4.1
```

Or point to an existing Foundry project:
```bash
azd ai agent init --src . --project-id <your-project-resource-id> --model-deployment gpt-4.1
```

### 3. Set GITHUB_TOKEN in azd environment

```bash
source .env
azd env set GITHUB_TOKEN "$GITHUB_TOKEN"
```

### 4. Deploy

```bash
azd up
```

This provisions: AI Services account → Foundry project → model deployment → ACR → capability host (ADC) → builds and pushes container → creates and starts the hosted agent.

### 5. Test

```bash
# Via azd CLI
azd ai agent invoke "What can you help me with?"

# Via curl (non-streaming)
ENDPOINT=$(azd env get-value AZURE_AI_PROJECT_ENDPOINT)
TOKEN=$(az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv)

curl -sS -X POST "${ENDPOINT}/openai/responses?api-version=2025-05-15-preview" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "input": "What tools do you have?",
    "agent": {"name": "foundry-helper", "type": "agent_reference"},
    "stream": false
  }'
```

## Local Development

```bash
uv venv && source .venv/bin/activate
uv pip install -r requirements.txt
pip install "azure-ai-agentserver-copilot @ git+https://github.com/tonybaloney/azure-sdk-for-python.git@agentserver-copilot#subdirectory=sdk/agentserver/azure-ai-agentserver-copilot"

export GITHUB_TOKEN=ghp_...
python main.py
# Server starts on http://0.0.0.0:8088

curl -sS -X POST http://localhost:8088/responses \
  -H "Content-Type: application/json" \
  -d '{"input":"Hello","stream":false}'
```

## Environment Variables

| Variable | Required | Description |
|----------|----------|-------------|
| `GITHUB_TOKEN` | **Yes** | GitHub PAT for Copilot SDK authentication |
| `COPILOT_MODEL` | No | Model deployment name (default: `gpt-4.1`) |
| `TOOL_ACL_PATH` | No | Path to YAML ACL file (default: `tools_acl.yaml`) |
| `AZURE_OPENAI_ENDPOINT` | Auto | Set by azd from Foundry project |
| `AZURE_AI_PROJECT_ENDPOINT` | Auto | Set by azd from Foundry project |
| `AZURE_AI_MODEL_DEPLOYMENT_NAME` | Auto | Set by azd from deployment config |
| `APPLICATIONINSIGHTS_CONNECTION_STRING` | Auto | Set by azd for observability |

## Project Structure

```
foundry-helper/
├── main.py                  # Agent entry point (CopilotAdapter)
├── agent.yaml               # AgentSchema definition (hosted agent)
├── azure.yaml               # azd service + infra configuration
├── Dockerfile               # Container image (Python 3.12 + Node.js 20)
├── tools_acl.yaml           # Tool access control rules
├── requirements.txt         # Python dependencies
├── .dockerignore            # Docker build exclusions
├── .env.template            # Environment variable template
├── scripts/
│   └── install-skills.sh    # Azure Skills installer (runs in Docker build)
└── infra/                   # Bicep templates (azd ai agent pattern)
    ├── main.bicep
    ├── main.parameters.json
    └── core/                # AI project, ACR, monitoring, etc.
```

## Key Files

### agent.yaml
Declares the hosted agent for Foundry using [AgentSchema](https://microsoft.github.io/AgentSchema/). Environment variables use `${VAR}` syntax — resolved from azd env at deploy time.

### azure.yaml
azd service config with `host: azure.ai.agent`. Controls container resources, model deployments, and startup command. Requires the `azure.ai.agents` extension.

### Dockerfile
Builds on `python:3.12-slim` with Node.js 20 (for MCP servers via npx). Copies source into `/app/user_agent/` (Foundry convention). Installs `azure-ai-agentserver-copilot` from source and bakes in Azure Skills.

### tools_acl.yaml
YAML-based security rules controlling which tools the Copilot SDK can execute. Default deny with explicit allows for `az`, `azd`, git, curl, jq, and safe inspection commands.

## Tool Access Control

The `tools_acl.yaml` gates every tool invocation:

- **Default deny** — only explicitly allowed operations are permitted
- **Azure CLI** — `az` and `azd` commands allowed for Foundry management
- **MCP tools** — read tools allowed; delete operations denied
- **Shell** — safe inspection commands only; destructive commands blocked
- **URLs** — Microsoft, Azure, GitHub, and Python docs domains only

## Troubleshooting

| Issue | Solution |
|-------|----------|
| `azd ai agent invoke` returns no text | The Copilot SDK adapter's SSE streaming is truncated — `response.output_text.delta` events don't arrive. Use `curl` with `"stream": false` instead (see below). This is a known issue in `azure-ai-agentserver-copilot`. |
| `Session not found` error on invoke | The Copilot SDK session expired. Use `--new-session --new-conversation` flags. |
| `FOUNDRY_AGENT_ENDPOINT` conflict | Unset this shell variable if it points to another project: `unset FOUNDRY_AGENT_ENDPOINT` |
| `enableHostedAgentVNext` 400 error | Your subscription must be allowlisted for the vNext private preview. See [Getting Access](https://github.com/microsoft/hosted-agents-vnext-private-preview). |
| Remote build fails "write too long" | Ensure `.dockerignore` excludes `.git`, `.venv`, `infra`, etc. |
| Container port mismatch | The adapter listens on port 8088 (via `DEFAULT_AD_PORT`). Don't change `EXPOSE` in Dockerfile. |
| `azure-ai-agentserver-copilot` not on PyPI | Install from git source (see Dockerfile). |

### Streaming Limitation

The `azure-ai-agentserver-copilot` adapter has a known SSE streaming issue where `response.output_text.delta` events are not emitted through the Foundry gateway. The workaround is to use non-streaming requests:

```bash
ENDPOINT=$(azd env get-value AZURE_AI_PROJECT_ENDPOINT)
TOKEN=$(az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv)

curl -sS -X POST "${ENDPOINT}/openai/responses?api-version=2025-05-15-preview" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"input":"What is 2+2?","agent":{"name":"foundry-helper","type":"agent_reference"},"stream":false}'
```

## Based On

- [azure-ai-agentserver-copilot](https://github.com/tonybaloney/azure-sdk-for-python/tree/agentserver-copilot/sdk/agentserver/azure-ai-agentserver-copilot) — Copilot SDK adapter for Foundry Agent Server
- [microsoft/azure-skills](https://github.com/microsoft/azure-skills) — Azure Skills plugin (20+ skills + MCP servers)
- [Azure-Samples/azd-ai-starter-basic](https://github.com/Azure-Samples/azd-ai-starter-basic) — azd AI agent starter template
- [microsoft/AgentSchema](https://github.com/microsoft/AgentSchema) — Declarative agent YAML specification
