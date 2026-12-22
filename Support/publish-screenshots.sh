#!/bin/bash
set -euo pipefail
gh auth setup-git
remote="https://github.com/$GITHUB_REPOSITORY.git"
pictures="$RUNNER_TEMP/screenshots"
if git ls-remote --exit-code --heads "$remote" screenshots >/dev/null; then
  git clone --single-branch --branch screenshots --depth 1 "$remote" "$pictures"
else
  git init -b screenshots "$pictures"
  git -C "$pictures" remote add origin "$remote"
fi
cd "$pictures"
cp "$RUNNER_TEMP/previews/"{Editor,Combine,Result}.png .
git add -- Editor.png Combine.png Result.png
if ! git diff --cached --quiet; then
  git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit -m "Show Snip Snap Send $VERSION with sample tabs [skip ci]"
  git push origin HEAD:refs/heads/screenshots
fi
