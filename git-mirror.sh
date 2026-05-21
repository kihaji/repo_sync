#!/usr/bin/env bash
#
# git-mirror.sh - One-way mirror of a git repo from a source to a mirror.
#
# Pulls every branch and tag from <source-url> into a persistent bare mirror
# clone on this box, then pushes them to <mirror-url>. Sync is exact and
# one-way: branches/tags deleted on source are also removed on the mirror.
#
# Auth is assumed to be handled out-of-band (SSH keys or a git credential
# helper); no secrets are stored or injected by this script.
#
# Usage: git-mirror.sh <source-url> <mirror-url> [cache-dir]
#
# Example weekly cron entry (Sundays at 02:00). Use absolute paths and an
# explicit cache-dir so the same persistent clone is reused every week:
#
#   0 2 * * 0 /home/kihaji/projects/git_swap/git-mirror.sh \
#       https://internal.example.com/group/repo.git \
#       https://external.example.com/group/repo.git \
#       /home/kihaji/projects/git_swap/cache/repo.git \
#       >> /home/kihaji/projects/git_swap/git-mirror.log 2>&1
#
set -euo pipefail

usage() {
    cat >&2 <<EOF
Usage: $(basename "$0") <source-url> <mirror-url> [cache-dir]

  source-url   Git URL to pull from (e.g. internal GitLab).
  mirror-url   Git URL to push to   (e.g. external GitLab).
  cache-dir    Optional path for the local bare mirror clone.
               Defaults to <script-dir>/cache/<repo-name>.git
EOF
    exit 2
}

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

# --- args ---------------------------------------------------------------
[ "$#" -ge 2 ] && [ "$#" -le 3 ] || usage
SOURCE_URL="$1"
MIRROR_URL="$2"
CACHE_DIR="${3:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Derive a sane cache dir from the source repo name when not supplied.
if [ -z "$CACHE_DIR" ]; then
    repo_name="$(basename "${SOURCE_URL%/}")"   # last path segment
    repo_name="${repo_name%.git}"               # strip trailing .git
    [ -n "$repo_name" ] || repo_name="repo"
    CACHE_DIR="$SCRIPT_DIR/cache/${repo_name}.git"
fi

# Report which step failed if we exit non-zero.
current_step="startup"
trap 'rc=$?; [ $rc -ne 0 ] && log "FAILED during: ${current_step} (exit ${rc})"' EXIT

# --- clone or update ----------------------------------------------------
if [ -d "$CACHE_DIR" ]; then
    current_step="fetch"
    log "Updating existing mirror clone: $CACHE_DIR"
    cd "$CACHE_DIR"

    # Keep origin pointed at the requested source in case it changed.
    existing_url="$(git config --get remote.origin.url || true)"
    if [ "$existing_url" != "$SOURCE_URL" ]; then
        log "Re-pointing origin: '$existing_url' -> '$SOURCE_URL'"
        git remote set-url origin "$SOURCE_URL"
    fi

    git fetch --prune origin
else
    current_step="clone"
    log "Creating mirror clone: $SOURCE_URL -> $CACHE_DIR"
    mkdir -p "$(dirname "$CACHE_DIR")"
    git clone --mirror "$SOURCE_URL" "$CACHE_DIR"
    cd "$CACHE_DIR"
fi

ref_count="$(git for-each-ref --format='%(refname)' | wc -l | tr -d ' ')"
log "Source synced: ${ref_count} local refs."

# --- push to mirror -----------------------------------------------------
# Push directly by URL so the mirror URL/credentials are never persisted
# in the cache repo's config. --mirror makes the destination match exactly,
# including deletions of refs removed on source.
current_step="push"
log "Pushing all refs to mirror: $MIRROR_URL"
git push --mirror "$MIRROR_URL"

current_step="done"
log "Mirror complete."
