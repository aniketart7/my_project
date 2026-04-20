#!/bin/bash

set -eo pipefail

# configure-branch-protection.sh
# Applies GitHub branch protection rules to `main`:
#   - Requires at least 1 approving pull request review before merging
#   - Blocks direct pushes (enforces PR workflow)
#   - Disallows force-pushes
#
# Required env vars:
#   GITHUB_TOKEN      - Personal access token with repo/admin:repo_hook scope
#   GITHUB_REPO_URL   - Full HTTPS URL of the repo, e.g. https://github.com/owner/repo

if [ -z "$GITHUB_TOKEN" ]; then
  echo "ERROR: GITHUB_TOKEN is not set."
  exit 1
fi

if [ -z "$GITHUB_REPO_URL" ]; then
  echo "ERROR: GITHUB_REPO_URL is not set."
  exit 1
fi

# Parse owner/repo from the URL (strips trailing .git if present)
REPO_PATH="${GITHUB_REPO_URL#https://github.com/}"
REPO_PATH="${REPO_PATH%.git}"

BRANCH="main"

echo "Configuring branch protection for '${BRANCH}' on '${REPO_PATH}' ..."

HTTP_STATUS=$(curl -s -o /tmp/bp_response.json -w "%{http_code}" \
  -X PUT \
  -H "Authorization: Bearer ${GITHUB_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/${REPO_PATH}/branches/${BRANCH}/protection" \
  -d '{
    "required_status_checks": null,
    "enforce_admins": false,
    "required_pull_request_reviews": {
      "required_approving_review_count": 1,
      "dismiss_stale_reviews": false,
      "require_code_owner_reviews": false
    },
    "restrictions": null,
    "allow_force_pushes": false,
    "allow_deletions": false,
    "block_creations": false,
    "required_conversation_resolution": false
  }')

if [ "$HTTP_STATUS" -eq 200 ]; then
  echo "Branch protection successfully applied to '${BRANCH}'."
  echo "  - 1 approving review required before merging"
  echo "  - Direct pushes to '${BRANCH}' are now blocked"
  echo "  - Force-pushes to '${BRANCH}' are disabled"
else
  echo "ERROR: GitHub API returned HTTP ${HTTP_STATUS}."
  echo "Response:"
  cat /tmp/bp_response.json
  exit 1
fi
