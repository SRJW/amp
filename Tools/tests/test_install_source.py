import copy
import importlib.util
from pathlib import Path
import sys
import unittest

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
spec = importlib.util.spec_from_file_location("install_source", TOOLS / "install_source.py")
source = importlib.util.module_from_spec(spec)
spec.loader.exec_module(source)


class InstallerSourceTests(unittest.TestCase):
    def setUp(self):
        self.metadata = dict(version="1.1.291", buildVersion="291", bundleIdentifier="com.amp",
                             minOSVersion="17.0", size=13288448, sha256="a" * 64,
                             appPermissions=dict(entitlements=["com.apple.security.application-groups"],
                                                 privacy={"NSLocalNetworkUsageDescription": "Local transfer"}),
                             description="Novedades\n• Color sólido\n\nCorrecciones\n• Búsqueda")
        self.release = dict(tag_name="v1.1.291", draft=False, prerelease=False,
                            published_at="2026-12-02T12:00:00Z", assets=[dict(
                                name="amp-v1.1.291.ipa", state="uploaded", size=13288448,
                                digest="sha256:" + "a" * 64,
                                browser_download_url="https://github.com/SRJW/amp/releases/download/v1.1.291/amp-v1.1.291.ipa")])

    def test_modern_and_legacy_installers_receive_matching_actual_versions(self):
        feed = source.generate(self.metadata, self.release)
        app = feed["apps"][0]
        version = app["versions"][0]
        self.assertEqual(app["bundleIdentifier"], "com.amp")
        for key in ("version", "downloadURL", "size", "minOSVersion"):
            self.assertEqual(app[key], version[key])
        self.assertEqual(version["buildVersion"], "291")
        self.assertEqual(app["appPermissions"], self.metadata["appPermissions"])
        self.assertTrue(feed["news"][0]["notify"])
        self.assertEqual(feed["news"][0]["appID"], app["bundleIdentifier"])

    def test_drafts_and_previews_are_never_offered_as_updates(self):
        for flag in ("draft", "prerelease"):
            with self.subTest(flag=flag), self.assertRaisesRegex(ValueError, "Draft and preview"):
                source.generate(self.metadata, {**self.release, flag: True})

    def test_mismatched_assets_are_rejected(self):
        for change in ({"size": 1}, {"digest": "sha256:" + "0" * 64},
                       {"browser_download_url": "https://example.org/amp.ipa"}):
            release = copy.deepcopy(self.release)
            release["assets"][0].update(change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                source.generate(self.metadata, release)

    def test_wrong_identity_or_version_is_rejected(self):
        for change in ({"bundleIdentifier": "other.app"}, {"version": "1.1.290"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                source.generate({**self.metadata, **change}, self.release)

    def test_refresh_is_idempotent_and_does_not_duplicate_news(self):
        first = source.generate(self.metadata, self.release)
        refreshed = source.generate(self.metadata, self.release, first)
        self.assertEqual(refreshed, first)

    def test_older_release_cannot_replace_a_newer_update(self):
        previous = source.generate(self.metadata, self.release)
        previous["apps"][0]["versions"][0]["version"] = "1.1.292"
        with self.assertRaisesRegex(ValueError, "downgrade"):
            source.generate(self.metadata, self.release, previous)

    def test_same_version_cannot_silently_change_binary(self):
        previous = source.generate(self.metadata, self.release)
        previous["apps"][0]["versions"][0]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "silently change"):
            source.generate(self.metadata, self.release, previous)


if __name__ == "__main__":
    unittest.main()
