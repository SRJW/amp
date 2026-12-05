#!/usr/bin/env bash
set -euo pipefail

ipa=${1:-dist/amp.ipa}
: "${GH_REPO:?Missing repository}"
: "${GH_TOKEN:?Missing workflow token}"
: "${IPA_BUILD_NUMBER:?Missing source build number}"
: "${IPA_SOURCE_SHA:?Missing source commit}"
[[ "$IPA_BUILD_NUMBER" =~ ^[0-9]+$ ]]
[[ "$IPA_SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]
test -s "$ipa"
# Normal deliveries must appear in GitHub's Latest release endpoint. Preview
# builds can still opt in explicitly; holding a candidate draft remains separate.
IPA_PRERELEASE=${IPA_PRERELEASE:-false}
[[ "$IPA_PRERELEASE" == 'true' || "$IPA_PRERELEASE" == 'false' ]]
export IPA_PRERELEASE
tag="v1.1.${IPA_BUILD_NUMBER}"
asset_name="amp-${tag}.ipa"
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT

retry_gh() {
  local attempt=1
  local out=""
  while [ "$attempt" -le 3 ]; do
    if out=$("$@" 2>&1); then
      printf '%s' "$out"
      return 0
    fi
    echo "publish_ipa: attempt $attempt failed for $*: $out" >&2
    attempt=$((attempt + 1))
    sleep 3
  done
  return 1
}

# Reused artifacts retain their original source-pinned notes, not the republish job's notes.
if ! git cat-file -e "$IPA_SOURCE_SHA^{commit}" 2>/dev/null; then
  git fetch --no-tags --depth=1 origin "$IPA_SOURCE_SHA"
fi

# A republish job uses the original build's version and SHA, not its own run number.
if gh api "repos/$GH_REPO/git/ref/tags/$tag" >/dev/null 2>&1; then
  test "$(retry_gh gh api "repos/$GH_REPO/commits/$tag" --jq '.sha')" = "$IPA_SOURCE_SHA"
else
  retry_gh gh api --method POST "repos/$GH_REPO/git/refs" -f ref="refs/tags/$tag" -f sha="$IPA_SOURCE_SHA" >/dev/null
fi

# Resolve this exact version, even when older drafts fill the first list page.
# gh may write a JSON error body to stdout on 404. Never interpret it as an ID.
if ! release_id=$(gh api "repos/$GH_REPO/releases/tags/$tag" --jq '.id' 2>/dev/null); then
  # GitHub can omit drafts from the single-tag endpoint. Search every list page
  # before creating a release, so retrying a held candidate cannot duplicate it.
  release_id=$(retry_gh gh api "repos/$GH_REPO/releases?per_page=100" --paginate \
    --jq ".[] | select(.tag_name == \"$tag\") | .id")
fi
if [ -z "$release_id" ]; then
  prev_tag=$(gh api "repos/$GH_REPO/releases/latest" --jq '.tag_name' 2>/dev/null || true)
  if [ -n "$prev_tag" ] && [ "$prev_tag" != "$tag" ]; then
    git fetch --no-tags --depth=30 origin "refs/tags/$prev_tag:refs/tags/$prev_tag" >/dev/null 2>&1 || true
  fi
  PREV_RELEASE_TAG="$prev_tag" python3 - "$temporary/release.json" <<'PY'
import json, os, re, subprocess, sys
number = os.environ['IPA_BUILD_NUMBER']
source = os.environ['IPA_SOURCE_SHA']
prev_tag = os.environ.get('PREV_RELEASE_TAG', '').strip()
body = 'amp v1.1.' + number + '\n'

new_items = []
fix_items = []
if prev_tag:
    try:
        log_out = subprocess.check_output(
            ['git', 'log', f'{prev_tag}..{source}', '--pretty=format:%s'],
            stderr=subprocess.DEVNULL, text=True
        )
        for line in log_out.splitlines():
            msg = line.strip()
            if not msg or '[skip ci]' in msg or msg.startswith('Update amp installer source') or msg.startswith('Add files via upload'):
                continue
            lower = msg.lower()
            if lower.startswith(('fix', 'remove', 'clean', 'revert', 'bypass')):
                fix_items.append(msg)
            else:
                new_items.append(msg)
    except subprocess.CalledProcessError:
        pass

if new_items or fix_items:
    if new_items:
        body += '\n**Novedades**\n\n' + '\n'.join('- ' + item for item in new_items) + '\n'
    if fix_items:
        body += '\n**Correcciones**\n\n' + '\n'.join('- ' + item for item in fix_items) + '\n'
else:
    try:
        payload = subprocess.check_output(['git', 'show', source + ':Amp/Resources/ReleaseNotes.json'],
                                          stderr=subprocess.DEVNULL, text=True)
    except subprocess.CalledProcessError:
        payload = None
    if payload is not None:
        notes = json.loads(payload)
        for key, title in [('new', 'Novedades'), ('fixes', 'Correcciones')]:
            entries = notes[key]
            if entries:
                body += '\n**' + title + '**\n\n' + '\n'.join('- ' + entry['text'] for entry in entries) + '\n'
body += ('\nRe-sign before installing, preserving the same authorized App Group for the app and widget. '
         'Signing requests do not grant provisioning permissions.\n\nSource: ' + source + '.')
if os.environ.get('NATIVE_CHECKS_RESULT') == 'success':
    body += '\nNative player interaction and rendered blend verification passed.'
else:
    body += '\nNative simulator validation is reported separately; this development IPA publication does not certify that those checks passed.'
with open(sys.argv[1], 'w') as output:
    # The tag was already created and checked above. Supplying an old commit
    # again can require workflow-write privileges when it changed CI files.
    json.dump(dict(tag_name='v1.1.' + number,
                   name='amp v1.1.' + number, body=body,
                   draft=True, prerelease=os.environ['IPA_PRERELEASE'] == 'true'), output)
PY
  release_id=$(retry_gh gh api --method POST "repos/$GH_REPO/releases" --input "$temporary/release.json" --jq '.id')
fi
[[ "$release_id" =~ ^[0-9]+$ ]]

gh api "repos/$GH_REPO/releases/$release_id/assets" > "$temporary/assets.json"
asset_id=$(ASSET_NAME="$asset_name" python3 - "$temporary/assets.json" <<'PY'
import json, os, sys
target = os.environ['ASSET_NAME']
assets = [a for a in json.load(open(sys.argv[1])) if a['name'] == target]
assert len(assets) <= 1
if assets:
    assert assets[0]['state'] == 'uploaded', 'Existing upload is incomplete; inspect it before replacing it'
    print(assets[0]['id'])
PY
)
if [ -z "$asset_id" ]; then
  curl --fail-with-body --silent --show-error --request POST \
    --header "Authorization: Bearer $GH_TOKEN" \
    --header 'Content-Type: application/octet-stream' \
    --data-binary "@$ipa" \
    "https://uploads.github.com/repos/$GH_REPO/releases/$release_id/assets?name=${asset_name}" > "$temporary/asset.json"
else
  gh api "repos/$GH_REPO/releases/assets/$asset_id" > "$temporary/asset.json"
fi
python3 - "$ipa" "$temporary/asset.json" <<'PY'
import hashlib, json, pathlib, sys
ipa = pathlib.Path(sys.argv[1])
asset = json.load(open(sys.argv[2]))
assert asset['state'] == 'uploaded' and asset['size'] == ipa.stat().st_size
if asset.get('digest'):
    assert asset['digest'] == 'sha256:' + hashlib.sha256(ipa.read_bytes()).hexdigest()
PY
if [ "${IPA_KEEP_DRAFT:-false}" = 'true' ]; then
  printf 'Candidate %s remains a draft pending verification.\n' "$tag" >> "$GITHUB_STEP_SUMMARY"
else
  latest=false
  if [ "$IPA_PRERELEASE" = 'false' ]; then latest=true; fi
  gh api --method PATCH "repos/$GH_REPO/releases/$release_id" \
    -F draft=false -F prerelease="$IPA_PRERELEASE" -f make_latest="$latest" >/dev/null
  printf '[Download %s directly](https://github.com/%s/releases/download/%s/%s)\n' \
    "$asset_name" "$GH_REPO" "$tag" "$asset_name" >> "$GITHUB_STEP_SUMMARY"
fi
