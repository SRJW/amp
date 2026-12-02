"""Exercise release visibility and integrity without publishing to GitHub."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "publish_ipa.sh"
FAKE_GH = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
args = sys.argv[1:]
with open(os.environ['CALLS'], 'a') as log:
    log.write(json.dumps(args) + '\n')
route = next(a for a in args if a.startswith('repos/'))
method = args[args.index('--method') + 1] if '--method' in args else 'GET'
if '/git/ref/tags/' in route:
    print('{}')
elif '/commits/' in route:
    print(os.environ['IPA_SOURCE_SHA'])
elif '/releases/tags/' in route:
    if os.environ.get('EXISTING') != 'true':
        print(json.dumps(dict(message='Not Found', status='404')))
        sys.exit(1)
    print('123')
elif '/releases?per_page=100' in route:
    print('123' if os.environ.get('EXISTING_DRAFT') == 'true' else '')
elif route.endswith('/releases') and method == 'POST':
    data = json.loads(pathlib.Path(args[args.index('--input') + 1]).read_text())
    pathlib.Path(os.environ['CREATED']).write_text(json.dumps(data))
    print('123')
elif route.endswith('/assets'):
    if os.environ.get('EXISTING') == 'true':
        print(json.dumps([dict(id=456, name='amp-v1.1.999.ipa', state='uploaded')]))
    else: print('[]')
elif '/releases/assets/' in route:
    print(os.environ['ASSET'])
elif method == 'PATCH':
    print('{}')
else:
    raise SystemExit('Unexpected request: ' + repr(args))
'''
FAKE_GIT = '\x23!/usr/bin/env python3\nimport json\nprint(json.dumps({"new": [], "fixes": [{"symbol": "checkmark", "text": "Only this version changes."}]}))\n'
FAKE_CURL = '''#!/usr/bin/env python3
import os
print(os.environ['ASSET'])
'''


class PublishIPATests(unittest.TestCase):
    def run_publication(self, **overrides):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, source in (("gh", FAKE_GH), ("curl", FAKE_CURL), ("git", FAKE_GIT)):
                tool = root / name
                tool.write_text(source)
                tool.chmod(0o755)
            ipa = root / "amp.ipa"
            ipa.write_bytes(b"verified-device-build")
            asset = dict(state="uploaded", size=ipa.stat().st_size,
                         digest="sha256:" + hashlib.sha256(ipa.read_bytes()).hexdigest())
            env = {**os.environ, "PATH": str(root) + os.pathsep + os.environ["PATH"],
                   "GH_REPO": "SRJW/amp", "GH_TOKEN": "test-token", "IPA_BUILD_NUMBER": "999",
                   "IPA_SOURCE_SHA": "a" * 40, "GITHUB_STEP_SUMMARY": str(root / "summary"),
                   "CALLS": str(root / "calls"), "CREATED": str(root / "created"),
                   "ASSET": json.dumps(asset), "IPA_KEEP_DRAFT": "false", "IPA_PRERELEASE": "false",
                   **overrides}
            result = subprocess.run(["bash", str(SCRIPT), str(ipa)], env=env,
                                    capture_output=True, text=True, timeout=20)
            calls = [json.loads(line) for line in (root / "calls").read_text().splitlines()]
            created = json.loads((root / "created").read_text()) if (root / "created").exists() else None
            summary = (root / "summary").read_text() if (root / "summary").exists() else ""
            return result, calls, created, summary

    def test_normal_delivery_is_stable_and_latest_after_verified_upload(self):
        result, calls, created, summary = self.run_publication()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(created["draft"])
        self.assertNotIn("target_commitish", created, "The release must use the previously verified tag")
        self.assertFalse(created["prerelease"])
        self.assertIn("Only this version changes.", created["body"])
        self.assertIn("draft=false", calls[-1])
        self.assertIn("prerelease=false", calls[-1])
        self.assertIn("make_latest=true", calls[-1])
        self.assertIn("releases/download/v1.1.999/", summary)

    def test_candidate_does_not_become_public_or_offer_a_broken_download(self):
        result, calls, _, summary = self.run_publication(IPA_KEEP_DRAFT="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any("PATCH" in call for call in calls))
        self.assertIn("remains a draft", summary)
        self.assertNotIn("releases/download/", summary)

    def test_explicit_preview_does_not_replace_latest_stable(self):
        result, calls, created, _ = self.run_publication(IPA_PRERELEASE="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(created["prerelease"])
        self.assertIn("make_latest=false", calls[-1])
        self.assertIn("prerelease=true", calls[-1])

    def test_existing_version_is_resolved_directly_and_promoted(self):
        result, calls, created, _ = self.run_publication(EXISTING="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNone(created)
        self.assertTrue(any("repos/SRJW/amp/releases/tags/v1.1.999" in call for call in calls))
        self.assertFalse(any("per_page" in argument for call in calls for argument in call))
        self.assertIn("prerelease=false", calls[-1])

    def test_draft_hidden_by_tag_lookup_is_reused_from_paginated_list(self):
        result, calls, created, _ = self.run_publication(EXISTING_DRAFT="true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNone(created)
        self.assertTrue(any("--paginate" in call for call in calls))

    def test_bad_asset_digest_blocks_publication(self):
        result, calls, _, summary = self.run_publication(
            ASSET=json.dumps(dict(state="uploaded", size=21, digest="sha256:" + "0" * 64)))
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any("PATCH" in call for call in calls))
        self.assertNotIn("releases/download/", summary)


if __name__ == "__main__":
    unittest.main()
