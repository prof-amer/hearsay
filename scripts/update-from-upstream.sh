#!/usr/bin/env bash
# Brings TypeWhisper's changes into this fork: merge, rebrand, build, install, push.
#
#   scripts/update-from-upstream.sh            newest stable release
#   scripts/update-from-upstream.sh --main     everything on upstream's main branch
#   scripts/update-from-upstream.sh --check    only say whether there is something new
#   scripts/update-from-upstream.sh --no-build merge and commit, without building or pushing
#   scripts/update-from-upstream.sh --reviewed COMMIT  only if the update is exactly this commit
#
# The merge is committed and pushed only after the app was built, so a broken update
# never reaches the fork's main branch.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

upstream_url="${UPSTREAM_URL:-https://github.com/TypeWhisper/typewhisper-mac.git}"
catalog="TypeWhisper/Resources/Localizable.xcstrings"
icons="TypeWhisper/Resources/Assets.xcassets/AppIcon.appiconset"
use_main=false
check_only=false
build=true
reviewed=""

log() { printf '[hearsay-update] %s\n' "$*"; }
fail() { printf '[hearsay-update] error: %s\n' "$*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --main) use_main=true ;;
    --check) check_only=true ;;
    --no-build) build=false ;;
    --reviewed)
      reviewed="${2:-}"
      [[ "$reviewed" =~ ^[0-9a-f]{40}$ ]] || fail "--reviewed needs a full 40-character commit ID"
      shift
      ;;
    -h|--help) sed -n '2,11p' "scripts/$(basename "${BASH_SOURCE[0]}")" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option $1" ;;
  esac
  shift
done

if $use_main; then
  git fetch --quiet --no-tags "$upstream_url" main
  label="upstream main"
else
  # Stable releases only: v1.9.1, not v1.9.1-rc1 or v1.9.1-daily.20261222.
  label="$(git ls-remote --tags --refs "$upstream_url" 'v*' \
    | sed -n 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' \
    | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1)"
  [[ -n "$label" ]] || fail "no stable release found"
  git fetch --quiet --no-tags "$upstream_url" "refs/tags/$label"
fi
target="$(git rev-parse 'FETCH_HEAD^{commit}')"
# A tag can be moved and a newer release can appear after a review.
if [[ -n "$reviewed" && "$target" != "$reviewed" ]]; then
  fail "$label is now $target, not the reviewed $reviewed; nothing was changed"
fi

if git merge-base --is-ancestor "$target" HEAD; then
  log "already up to date with $label"
  exit 0
fi
log "$(git rev-list --count --no-merges "HEAD..$target") new changes in $label:"
git log --no-merges --format='  %s' -n 25 "HEAD..$target"
if $check_only; then exit 0; fi

[[ "$(git branch --show-current)" == main ]] || fail "switch to main first: git switch main"
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || fail "commit or discard your local changes first"
git fetch --quiet --no-tags origin main
git merge --quiet --ff-only FETCH_HEAD || fail "main and origin/main have diverged"

log "merging $label"
git merge --no-ff --no-commit "$target" >/dev/null 2>&1 || true
git rev-parse --quiet --verify MERGE_HEAD >/dev/null || fail "the merge did not start; run: git merge $target"

# The fork changes the catalog only through the branding script, and owns the icon.
git checkout "$target" -- "$catalog"
git checkout HEAD -- "$icons"

conflicts="$(git diff --name-only --diff-filter=U)"
if [[ -n "$conflicts" ]]; then
  log "these files were changed on both sides and need a decision:"
  printf '%s\n' "$conflicts" | sed 's/^/  /'
  log "resolve and 'git add' them, then run: scripts/apply_fork_branding.py && scripts/build-dev-local.sh && git commit -a"
  log "or undo the update with: git merge --abort"
  exit 1
fi

python3 scripts/apply_fork_branding.py
git add "$catalog"

# A merge can apply cleanly and still bring back what the fork turned off.
undo="undo the update with: git merge --abort"
grep -A3 'enum SpeakerWorkspacePremiumAccess' TypeWhisper/Services/SpeakerTranscriptCoordinator.swift \
  | grep -q '^        true$' || fail "speaker detection is locked again after the merge; $undo"
if grep -rq 'startingUpdater: true' TypeWhisper --include='*.swift'; then
  fail "in-app updates are on again after the merge; $undo"
fi

if $build; then
  log "building"
  bash scripts/seed_onnxruntime_artifacts.sh
  bash scripts/build-dev-local.sh || fail "the build failed, nothing was committed; $undo"
fi

git commit --quiet -m "(chore) Merge $label from TypeWhisper"
if $build; then
  git push --quiet origin main
  log "updated to $label, installed and pushed; start it with: open -b com.typewhisper.mac.dev"
else
  log "merged $label locally; build it with scripts/build-dev-local.sh, then git push"
fi
