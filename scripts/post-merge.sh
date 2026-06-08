#!/bin/bash
set -e
pnpm install --frozen-lockfile
pnpm --filter db push

# Ensure branch protection rules on GitHub stay in sync with policy.
# The API call is idempotent (HTTP PUT), so it is safe to run on every merge.
bash scripts/configure-branch-protection.sh

bash scripts/sync-to-github.sh
