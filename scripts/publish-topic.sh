#!/usr/bin/env bash
#
# Copy a topic branch into its own folder on main, through a pull request.
#
#   publish-topic.sh [branch] [folder]
#
#   branch   defaults to the branch you are on
#   folder   defaults to the branch name without "feature/"
#
# The topic branch and your working folder are never changed. The branch's
# commits become part of main's history, so they count as GitHub contributions
# once the pull request is merged with a merge commit (not squash or rebase).
# Run it again after adding commits to update the folder.

set -euo pipefail

die() { echo "Error: $*" >&2; exit 1; }

WORKTREE=""
HELPER=""
cleanup() {
  [ -z "$WORKTREE" ] || git worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
  [ -z "$WORKTREE" ] || rmdir "$(dirname "$WORKTREE")" 2>/dev/null || true
  [ -z "$HELPER" ] || git branch -D "$HELPER" >/dev/null 2>&1 || true
}

main() {
  case "${1:-}" in
    -h|--help) echo "Usage: publish-topic.sh [branch] [folder]"; return ;;
  esac
  [ $# -le 2 ] || die "expected at most a branch and a folder."

  cd "$(git rev-parse --show-toplevel)"
  # Git sets these when it runs an alias; they would confuse the worktree below.
  unset $(git rev-parse --local-env-vars)

  command -v gh >/dev/null || die "the GitHub CLI (gh) is not installed."

  local current branch folder repo root secrets old commit found open out url
  current=$(git branch --show-current)
  branch=${1:-$current}
  [ -n "$branch" ] || die "you are not on a branch, so pass a branch name."
  [ "$branch" != main ] || die "main is where topics go, so pass a topic branch."
  git show-ref --verify --quiet "refs/heads/$branch" || die "there is no local branch called '$branch'."

  folder=${2:-${branch#feature/}}
  [[ "$folder" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    die "'$folder' can't be used as a folder name. Pass one: publish-topic.sh $branch my-folder"

  repo=$(git remote get-url origin | sed -E 's#^(https://|ssh://git@|git@)[^/:]+[/:]##; s#\.git$##')
  git fetch -q origin main

  # A branch started from main already contains every folder, so copying it
  # would nest all of main inside the new folder.
  root=$(git rev-list --first-parent --max-parents=0 origin/main)
  ! git merge-base --is-ancestor "$root" "$branch" ||
    die "'$branch' was started from main, not with --orphan. Open a normal pull request for it."

  if [ "$branch" = "$current" ] && [ -n "$(git status --porcelain)" ]; then
    echo "Note: you have uncommitted changes. Only committed work is published."
  fi

  if git merge-base --is-ancestor "$branch" origin/main; then
    echo "Nothing to do: every commit on '$branch' is already on main."
    return
  fi

  # The whole history gets published, so a deleted .env still counts.
  secrets=$(git log --format= --name-only "origin/main..$branch" |
    grep -E '(^|/)\.env(\.[^/]*)?$' | grep -vE '\.env\.(example|sample|template)$' | sort -u || true)
  [ -z "$secrets" ] || die "'$branch' has committed a file that may hold API keys: $secrets
Remove it from the branch's history first, and replace any keys that were already pushed."

  # Only replace a folder whose contents came from this same branch.
  if old=$(git rev-parse --verify --quiet "origin/main:$folder"); then
    found=""
    for commit in $(git rev-list "$branch"); do
      if [ "$(git rev-parse "$commit^{tree}")" = "$old" ]; then found=1; break; fi
    done
    [ -n "$found" ] || die "'$folder' on main has content that didn't come from '$branch'. Pass a different folder name."
  fi

  open=$(gh pr list -R "$repo" --state open --limit 200 --json headRefName,url \
    --jq '.[] | "\(.headRefName) \(.url)"' |
    grep -E "^feature/publish-${folder//./\\.}-[0-9]{8}-[0-9]{6} " || true)
  [ -z "$open" ] || die "a pull request for '$folder' is already open. Merge or close it first: ${open#* }"

  trap cleanup EXIT
  WORKTREE=$(mktemp -d)/main
  HELPER="feature/publish-$folder-$(date +%Y%m%d-%H%M%S)"
  git worktree add -q --no-track -b "$HELPER" "$WORKTREE" origin/main

  (
    cd "$WORKTREE"
    out=$(git merge -s ours --no-commit --allow-unrelated-histories "$branch" 2>&1) || die "$out"
    git rm -rfq --ignore-unmatch -- "$folder"
    git read-tree --prefix="$folder/" -u "$branch"
    if [ -n "$old" ]; then git commit -q -m "Update $folder"; else git commit -q -m "Add $folder"; fi
    git push -q origin "$HELPER"
  )

  url=$(gh pr create -R "$repo" --base main --head "$HELPER" \
    --title "$([ -n "$old" ] && echo Update || echo Add) $folder" \
    --body "Copies the \`$branch\` branch into \`$folder/\`. Merge with a merge commit so the original commits are kept.") ||
    die "'$HELPER' was pushed, but the pull request couldn't be opened. Open it on GitHub."

  echo "Pull request: $url"
  echo "Merge it with: gh pr merge $url --merge"
}

main "$@"
