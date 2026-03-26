FROM python:3.12-slim AS base

ENV PYTHONUNBUFFERED=1
ENV DEBIAN_FRONTEND=noninteractive

WORKDIR /app

# ---------------------------------------------------------------------------
# System dependencies: Node.js 18+, Azure CLI, git
# ---------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl \
        ca-certificates \
        gnupg \
        git \
        jq \
    && mkdir -p /etc/apt/keyrings \
    # Node.js 20 LTS
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
        | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
        > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    # Azure CLI
    && curl -sL https://aka.ms/InstallAzureCLIDeb | bash \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Python dependencies
# ---------------------------------------------------------------------------
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# ---------------------------------------------------------------------------
# Application code
# ---------------------------------------------------------------------------
COPY main.py .
COPY tools_acl.yaml .

# ---------------------------------------------------------------------------
# Install Azure Skills plugin globally for Copilot SDK discovery
# ---------------------------------------------------------------------------
COPY scripts/install-skills.sh /tmp/install-skills.sh
RUN chmod +x /tmp/install-skills.sh && /tmp/install-skills.sh && rm /tmp/install-skills.sh

# ---------------------------------------------------------------------------
# Non-root user
# ---------------------------------------------------------------------------
RUN useradd -m appuser \
    && chown -R appuser:appuser /app \
    && chown -R appuser:appuser /home/appuser
USER appuser

# Ensure npm global installs work for appuser (npx for MCP servers)
ENV NPM_CONFIG_PREFIX=/home/appuser/.npm-global
ENV PATH="/home/appuser/.npm-global/bin:${PATH}"

EXPOSE 8088

CMD ["python", "main.py"]
