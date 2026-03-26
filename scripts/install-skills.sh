#!/usr/bin/env bash
# Install microsoft/azure-skills plugin for Copilot SDK discovery.
# This script is run during Docker build to bake skills into the image.
set -euo pipefail

SKILLS_REPO="https://github.com/microsoft/azure-skills.git"
PLUGIN_SRC=".github/plugins/azure-skills"
PLUGIN_DEST="${HOME}/.copilot/plugins/azure-skills"

echo "==> Cloning microsoft/azure-skills..."
TMPDIR=$(mktemp -d)
git clone --depth 1 "${SKILLS_REPO}" "${TMPDIR}/azure-skills"

echo "==> Installing plugin to ${PLUGIN_DEST}..."
mkdir -p "${PLUGIN_DEST}"

# Copy skills directory
if [ -d "${TMPDIR}/azure-skills/${PLUGIN_SRC}/skills" ]; then
    cp -r "${TMPDIR}/azure-skills/${PLUGIN_SRC}/skills" "${PLUGIN_DEST}/skills"
    echo "    Copied skills/"
fi

# Copy MCP configuration
if [ -f "${TMPDIR}/azure-skills/${PLUGIN_SRC}/.mcp.json" ]; then
    cp "${TMPDIR}/azure-skills/${PLUGIN_SRC}/.mcp.json" "${PLUGIN_DEST}/.mcp.json"
    echo "    Copied .mcp.json"
fi

# Copy plugin README if present
if [ -f "${TMPDIR}/azure-skills/${PLUGIN_SRC}/README.md" ]; then
    cp "${TMPDIR}/azure-skills/${PLUGIN_SRC}/README.md" "${PLUGIN_DEST}/README.md"
    echo "    Copied README.md"
fi

# Clean up
rm -rf "${TMPDIR}"

echo "==> Skills installed. Listing:"
find "${PLUGIN_DEST}/skills" -maxdepth 1 -type d | sort
echo "==> Done."
