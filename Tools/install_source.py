"""Build an AltStore-compatible installer source from a verified public amp IPA."""
import argparse
import base64
from datetime import datetime
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import zipfile

from verify_flarestore_patch import macho

REPO = "SRJW/amp"
BRANCH = "without-animated-art"
SOURCE_URL = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/source.json"
ICON_URL = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/Amp/Assets.xcassets/AppIcon.appiconset/AppIcon.png"


def inspect_ipa(path):
    path = Path(path)
    entitlements, privacy = set(), {}
    with zipfile.ZipFile(path) as archive:
        if archive.testzip() is not None:
            raise ValueError("Corrupt IPA")
        main = [name for name in archive.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(main) != 1:
            raise ValueError("Expected exactly one app")
        prefix = main[0].removesuffix("Info.plist")
        info = plistlib.loads(archive.read(main[0]))
        bundles = main + [name for name in archive.namelist()
                         if name.startswith(prefix + "PlugIns/") and name.endswith(".appex/Info.plist")]
        for name in bundles:
            bundle = plistlib.loads(archive.read(name))
            _, claims = macho(archive.read(name.removesuffix("Info.plist") + bundle["CFBundleExecutable"]))
            entitlements.update((claims or {}).keys())
            for key, value in bundle.items():
                if key.endswith("UsageDescription") and isinstance(value, str):
                    privacy.setdefault(key, value)
        entitlements -= {"application-identifier", "com.apple.developer.team-identifier"}
        notes = json.loads(archive.read(prefix + "ReleaseNotes.json"))
        translations = next((name for name in archive.namelist() if name.endswith("/translations.json")), None)
        spanish = json.loads(archive.read(translations)).get("es", {}) if translations else {}
        lines = []
        for key, heading in (("new", "Novedades"), ("fixes", "Correcciones")):
            if notes[key]:
                lines += [heading] + ["• " + spanish.get(entry["text"], entry["text"]) for entry in notes[key]] + [""]
    return dict(version=info["CFBundleShortVersionString"], buildVersion=info["CFBundleVersion"],
                bundleIdentifier=info["CFBundleIdentifier"], minOSVersion=info["MinimumOSVersion"],
                size=path.stat().st_size, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                appPermissions=dict(entitlements=sorted(entitlements), privacy=privacy),
                description="\n".join(lines).strip())


def version_key(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Expected a stable numeric version")
    return tuple(map(int, version.split(".")))


def generate(metadata, release, previous=None):
    version = metadata["version"]
    version_key(version)
    tag = "v" + version
    if metadata["bundleIdentifier"] != "com.amp" or release["tag_name"] != tag:
        raise ValueError("The release must match amp's actual IPA version and identity")
    if release["draft"] or release["prerelease"]:
        raise ValueError("Draft and preview releases must not be advertised as updates")
    datetime.fromisoformat(release["published_at"].replace("Z", "+00:00"))
    assets = [asset for asset in release["assets"] if asset["name"].endswith(".ipa")]
    expected_url = f"https://github.com/{REPO}/releases/download/{tag}/amp-{tag}.ipa"
    if len(assets) != 1 or assets[0]["browser_download_url"] != expected_url:
        raise ValueError("Expected the single official versioned IPA download")
    asset = assets[0]
    if asset["size"] != metadata["size"] or asset.get("state") != "uploaded":
        raise ValueError("The IPA does not match the published asset")
    if asset.get("digest") and asset["digest"] != "sha256:" + metadata["sha256"]:
        raise ValueError("The published IPA checksum does not match")
    entry = {key: metadata[key] for key in ("version", "buildVersion", "minOSVersion", "size", "sha256")}
    entry.update(date=release["published_at"], downloadURL=expected_url,
                 localizedDescription=metadata["description"])
    versions, news = [], []
    if previous:
        apps = previous["apps"]
        if len(apps) != 1 or apps[0]["bundleIdentifier"] != "com.amp":
            raise ValueError("Unexpected existing source identity")
        versions = apps[0]["versions"]
        if any(version_key(item["version"]) > version_key(version) for item in versions):
            raise ValueError("Refusing to downgrade the installer source")
        if any(item["version"] == version and item.get("sha256") != entry["sha256"] for item in versions):
            raise ValueError("A published version cannot silently change its binary")
        news = previous.get("news", [])
    versions = [entry] + [item for item in versions if item["version"] != version][:4]
    app = dict(name="amp", bundleIdentifier="com.amp", developerName="amp contributors",
               subtitle="Tu música. Tu espacio.",
               localizedDescription="Tu biblioteca musical local, con reproducción sin conexión, carátulas inmersivas, widgets y controles personalizables.",
               iconURL=ICON_URL, tintColor="9C684E", category="music", versions=versions,
               appPermissions=metadata["appPermissions"])
    # Legacy fields support installers that do not yet consume the versions array.
    app.update(version=version, versionDate=entry["date"], versionDescription=entry["localizedDescription"],
               downloadURL=entry["downloadURL"], size=entry["size"], minOSVersion=entry["minOSVersion"])
    item = dict(title="amp " + version, identifier="amp-" + tag, caption="Novedades y correcciones de amp.",
                date=entry["date"], tintColor="9C684E", url=f"https://github.com/{REPO}/releases/tag/{tag}",
                appID="com.amp", notify=True)
    return dict(name="amp", identifier="com.amp.source", subtitle="Actualizaciones de amp",
                description="Repositorio de instalación y actualizaciones de amp.", iconURL=ICON_URL,
                website=f"https://github.com/{REPO}", tintColor="9C684E", sourceURL=SOURCE_URL,
                apps=[app], news=[item] + [old for old in news if old["identifier"] != item["identifier"]][:4])


def existing_source():
    result = subprocess.run(["gh", "api", f"repos/{REPO}/contents/source.json?ref={BRANCH}"],
                            capture_output=True, text=True)
    if result.returncode:
        if "HTTP 404" in result.stderr:
            return None, None
        raise RuntimeError("Could not read the installer source: " + result.stderr)
    response = json.loads(result.stdout)
    return json.loads(base64.b64decode(response["content"])), response["sha"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--release", required=True)
    parser.add_argument("--output", default="source.json")
    parser.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    previous, sha = existing_source() if args.publish else (None, None)
    source = generate(inspect_ipa(args.ipa), json.loads(Path(args.release).read_text()), previous)
    content = json.dumps(source, ensure_ascii=False, indent=2) + "\n"
    Path(args.output).write_text(content)
    if args.publish:
        payload = dict(message="Update amp installer source to " + source["apps"][0]["version"] + " [skip ci]",
                       branch=BRANCH, content=base64.b64encode(content.encode()).decode())
        if sha:
            payload["sha"] = sha
        with tempfile.NamedTemporaryFile(mode="w", suffix=".json") as file:
            json.dump(payload, file); file.flush()
            subprocess.run(["gh", "api", "--method", "PUT", f"repos/{REPO}/contents/source.json",
                            "--input", file.name, "--silent"], check=True)
    print(SOURCE_URL)


if __name__ == "__main__":
    main()
