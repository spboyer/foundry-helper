FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1
ENV PYTHONDONTWRITEBYTECODE=1
ENV DEBIAN_FRONTEND=noninteractive

WORKDIR /app

# ---------------------------------------------------------------------------
# System dependencies: Node.js 20 (for MCP servers via npx), git
# ---------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl \
        ca-certificates \
        gnupg \
        git \
        jq \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
        | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
        > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Copy agent source (foundry-samples convention)
# ---------------------------------------------------------------------------
COPY . user_agent/

WORKDIR /app/user_agent

# Install azure-ai-agentserver-copilot from source (not yet on PyPI)
RUN pip install --no-cache-dir \
    "azure-ai-agentserver-copilot @ git+https://github.com/tonybaloney/azure-sdk-for-python.git@agentserver-copilot#subdirectory=sdk/agentserver/azure-ai-agentserver-copilot"

RUN if [ -f requirements.txt ]; then \
        pip install --no-cache-dir -r requirements.txt; \
    fi

# Install Azure Skills plugin for Copilot SDK
RUN chmod +x scripts/install-skills.sh && scripts/install-skills.sh

# Run as non-root user
RUN useradd --create-home appuser
USER appuser

EXPOSE 8088

CMD ["python", "main.py"]
