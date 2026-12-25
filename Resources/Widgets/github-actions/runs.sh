#!/bin/sh
# Example for the public Notchly project. No logs, commit titles or tokens.
set -eu
notice() {
    printf '{"error":"%s"}\n' "$1"
    exit 0
}
command -v gh >/dev/null 2>&1 || notice missing
gh auth status --hostname github.com >/dev/null 2>&1 || notice login
data=$(gh run list --repo dxom9kl/Notchly --limit 6 \
    --json workflowName,status,conclusion,url,createdAt --jq '{repo:"dxom9kl/Notchly", runs:.}' 2>/dev/null) || notice offline
printf '%s\n' "$data"
