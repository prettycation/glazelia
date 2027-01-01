#!/usr/bin/env bash
set -euo pipefail

# The publishing runner only copies data from the immutable, tested artifact.
src="$RUNNER_TEMP/candidate"
lock=.github/lyrics-libraries/sources.json
vendor=widgets/Shared/vendor
cp "$src/sources.json" "$lock"
cp "$src/"{qrc.mjs,krc.mjs,pako.mjs,NOTICE.md} "$vendor/"
git add -- "$lock" "$vendor/"{qrc.mjs,krc.mjs,pako.mjs,NOTICE.md}
git diff --cached --check
fingerprint=$(git hash-object "$lock")
branch="chore/lyrics-libraries-${fingerprint:0:16}"
pulls="repos/$GITHUB_REPOSITORY/pulls"

open=$(gh api --paginate "$pulls?state=open&per_page=100" --jq '
  .[] | select(.head.repo.full_name == .base.repo.full_name and
               (.head.ref | startswith("chore/lyrics-libraries-"))) | .html_url')
if [[ -n "$open" ]]; then
  echo "An update is already under review at $open"
  exit 0
fi
previous=$(gh api "$pulls?state=all&head=$GITHUB_REPOSITORY_OWNER:$branch" --jq '.[0].html_url // empty')
if [[ -n "$previous" ]]; then
  echo "This set of versions was already proposed at $previous"
  exit 0
fi

current=$(git ls-remote origin "refs/heads/$BASE" | cut -f1)
if [[ "$current" != "$GITHUB_SHA" ]]; then
  echo "Default branch moved. Rerun on the latest commit."
  exit 1
fi
title='chore(lyrics): update bundled lyric libraries'
existing=$(git ls-remote origin "refs/heads/$branch")
if [[ -n "$existing" ]]; then
  # Recover after a failed PR creation, while preserving any maintainer edits.
  git fetch origin "refs/heads/$branch"
  if ! tree=$(git merge-tree --write-tree "$GITHUB_SHA" FETCH_HEAD) || [[ "$tree" != "$(git write-tree)" ]]; then
    echo "Existing branch differs from the tested candidate. Review it manually."
    exit 1
  fi
else
  git config user.name 'github-actions[bot]'
  git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
  git commit -m "$title"
  git push origin "HEAD:refs/heads/$branch"
fi

gh pr create --repo "$GITHUB_REPOSITORY" --base "$BASE" --head "$branch" --title "$title" --body \
"Updates the dependencies recorded in \`.github/lyrics-libraries/sources.json\` and their bundled files.

The [update run]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID) checked the source archives and license notices. The staged libraries passed the Qt loopback and Node lyric tests.

Please review the upstream changes and Qt adaptations, then approve the Windows compatibility checks if prompted. Confirm the QRC and KRC probes pass before merging."
