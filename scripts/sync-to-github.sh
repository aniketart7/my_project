#!/bin/bash

set -eo pipefail

# send_failure_notification <message>
# Sends an alert to configured destinations when a sync failure occurs.
# Set SLACK_WEBHOOK_URL to receive Slack notifications.
send_failure_notification() {
  local message="$1"

  if [ -n "$SLACK_WEBHOOK_URL" ]; then
    local payload
    if command -v jq > /dev/null 2>&1; then
      payload=$(jq -Rn --arg text "$message" '{text:$text}')
    else
      payload=$(printf '{"text":"%s"}' "$message")
    fi
    curl -s -X POST -H 'Content-type: application/json' \
      --data "$payload" \
      "$SLACK_WEBHOOK_URL" > /dev/null 2>&1 \
      && echo "Failure notification sent to Slack." \
      || echo "WARNING: Failed to send Slack notification."
  else
    echo "NOTE: No notification destination configured. Set SLACK_WEBHOOK_URL to receive sync failure alerts."
  fi
}

if [ -z "$GITHUB_TOKEN" ]; then
  echo "ERROR: GITHUB_TOKEN secret is not set. Skipping GitHub sync."
  send_failure_notification "GitHub sync failed: GITHUB_TOKEN secret is not set."
  exit 1
fi

if [ -z "$GITHUB_REPO_URL" ]; then
  echo "ERROR: GITHUB_REPO_URL secret is not set. Skipping GitHub sync."
  send_failure_notification "GitHub sync failed: GITHUB_REPO_URL secret is not set."
  exit 1
fi

REPO_HOST="${GITHUB_REPO_URL#https://}"

# Branches that block direct pushes and require a pull request review before
# merging. Code is instead pushed to a staging branch so that a PR can be
# opened and approved. Override by setting the env var to a comma-separated
# list (e.g. "main,release").
PR_REVIEW_BRANCHES="${PR_REVIEW_BRANCHES:-main}"

# Branches that already existed before PR-review enforcement were listed here
# as PROTECTED_BRANCHES (force-push disabled). That set is now subsumed by
# PR_REVIEW_BRANCHES; keep the variable for clarity.
PROTECTED_BRANCHES="$PR_REVIEW_BRANCHES"

push_branch_to_github() {
  local local_branch="$1"
  local remote_branch="$2"
  local extra_flags="${3:-}"
  GIT_TERMINAL_PROMPT=0 \
    git \
      -c credential.helper= \
      -c "url.https://x-token-auth:${GITHUB_TOKEN}@${REPO_HOST}.insteadOf=https://${REPO_HOST}" \
      push "https://${REPO_HOST}" "${local_branch}:${remote_branch}" $extra_flags 2>&1 \
    | sed "s|${GITHUB_TOKEN}|***|g"
}

requires_pr_review() {
  local branch="$1"
  echo "$PR_REVIEW_BRANCHES" | tr ',' '\n' | grep -qx "$branch"
}

is_protected() {
  local branch="$1"
  echo "$PROTECTED_BRANCHES" | tr ',' '\n' | grep -qx "$branch"
}

FAILED_BRANCHES=()

while IFS= read -r branch; do
  echo "Syncing branch '$branch' -> GitHub ..."

  # Branches that require a PR review cannot be pushed to directly.
  # Push to a staging branch (replit-sync/<branch>) instead; a developer
  # must open and approve a pull request to land the changes on <branch>.
  if requires_pr_review "$branch"; then
    STAGING_BRANCH="replit-sync/${branch}"
    echo "NOTE: '$branch' requires a pull request review. Pushing to staging branch '$STAGING_BRANCH' instead."
    # The staging branch is not protected and may have diverged (e.g. after a
    # rebase or history rewrite on the Replit side). Force-push is safe here
    # because this branch exists solely as a PR source — it is never merged
    # into directly.
    if push_branch_to_github "$branch" "$STAGING_BRANCH" "--force"; then
      echo "Sync complete for '$branch' -> '$STAGING_BRANCH'."
      echo "ACTION REQUIRED: Open a pull request from '$STAGING_BRANCH' to '$branch' on GitHub and obtain at least 1 approving review before merging."
    else
      echo "ERROR: Push to staging branch '$STAGING_BRANCH' failed for '$branch'."
      FAILED_BRANCHES+=("$branch")
    fi
    continue
  fi

  if push_branch_to_github "$branch" "$branch"; then
    echo "Sync complete for '$branch'."
    continue
  fi

  if is_protected "$branch"; then
    echo "ERROR: Push to GitHub failed for protected branch '$branch'. Force-push is permanently disabled."
    FAILED_BRANCHES+=("$branch")
    continue
  fi

  if [ "${GITHUB_SYNC_FORCE:-false}" = "true" ]; then
    echo "Normal push failed for '$branch' and GITHUB_SYNC_FORCE=true — retrying with --force ..."
    if push_branch_to_github "$branch" "$branch" "--force"; then
      echo "Sync complete (forced) for '$branch'."
    else
      echo "ERROR: Force-push also failed for '$branch'."
      FAILED_BRANCHES+=("$branch")
    fi
  else
    echo "ERROR: Push to GitHub failed for '$branch'. Set GITHUB_SYNC_FORCE=true to allow force-push (not available for protected branches)."
    FAILED_BRANCHES+=("$branch")
  fi
done < <(git branch --format='%(refname:short)')

if [ ${#FAILED_BRANCHES[@]} -gt 0 ]; then
  echo "ERROR: The following branches failed to sync: ${FAILED_BRANCHES[*]}"
  send_failure_notification "GitHub sync failed for branches: ${FAILED_BRANCHES[*]}. Check post-merge logs for details."
  exit 1
fi

echo "All branches synced successfully."
