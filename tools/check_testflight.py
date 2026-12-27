#!/usr/bin/env python3
"""Check a signed Swapper archive locally, before asking Xcode to distribute it."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import re
import subprocess


def require(condition, message):
    if not condition:
        raise SystemExit(f"TestFlight blocked: {message}")


def plist(path):
    require(path.is_file(), f"missing {path.name} in {path.parent.name}")
    return plistlib.loads(path.read_bytes())


def signed_bundle(bundle, identifier, team):
    info = plist(bundle / "Info.plist")
    require(info.get("CFBundleIdentifier") == identifier, f"unexpected bundle ID for {bundle.name}")
    entitlements = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)], stderr=subprocess.DEVNULL))
    profile = plistlib.loads(subprocess.check_output(
        ["security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")]))
    app_id = entitlements.get("application-identifier")
    require(team in profile["TeamIdentifier"] and team == entitlements.get("com.apple.developer.team-identifier"),
            f"wrong signing team for {bundle.name}")
    require(app_id in [f"{prefix}.{identifier}" for prefix in profile["ApplicationIdentifierPrefix"]],
            f"unexpected signed app ID for {bundle.name}")
    require(profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc),
            f"expired provisioning profile for {bundle.name}")
    require("aps-environment" not in entitlements, "review push data disclosures before enabling APNs")
    if identifier == "com.swapper.ios":
        require(info.get("WalletAccessGroup") == app_id, "wrong WalletConnect keychain access group")
    return info, profile.get("LocalProvision", False)


def check(archive):
    props = plist(archive / "Info.plist").get("ApplicationProperties", {})
    team = props.get("Team")
    require(team, "archive is not team-signed")
    app = archive / "Products/Applications/Swapper.app"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    info, personal = signed_bundle(app, "com.swapper.ios", team)
    widget, widget_personal = signed_bundle(app / "PlugIns/SwapperLive.appex", "com.swapper.ios.live", team)
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        require(info.get(key) and info[key] == widget.get(key) == props.get(key),
                f"archive, app and widget must have matching {key}")
    print(f"Swapper {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}): app and widget signed by {team}")

    require(not info.get("PerpsLiveHost"), "Live Perps must stay locked for this beta")
    require(not info.get("PushServiceURL"), "this beta uses local alerts only")
    require(re.fullmatch(r"[a-fA-F0-9]{32}", info.get("WalletConnectProjectID", "")), "missing Reown project ID")
    for key in ("PrivyAppID", "PrivyClientID"):
        value = info.get(key, "")
        require(re.fullmatch(r"[A-Za-z0-9_-]{8,128}", value) and not value.startswith("your_")
                and "secret" not in value.lower(), f"check public {key}")
    require(info["PrivyAppID"] != info["PrivyClientID"], "Privy needs a distinct mobile client")

    manifest = plist(app / "PrivacyInfo.xcprivacy")
    require(any(entry["NSPrivacyAccessedAPIType"] == "NSPrivacyAccessedAPICategoryUserDefaults"
                and "CA92.1" in entry["NSPrivacyAccessedAPITypeReasons"]
                for entry in manifest["NSPrivacyAccessedAPITypes"]), "missing UserDefaults reason")
    privy = plist(app / "PrivySDK_PrivySDK.bundle/PrivacyInfo.xcprivacy")
    require(any(entry["NSPrivacyCollectedDataType"] == "NSPrivacyCollectedDataTypeEmailAddress"
                for entry in privy["NSPrivacyCollectedDataTypes"]), "missing Privy email disclosure")
    executable = (app / info["CFBundleExecutable"]).read_bytes().lower()
    require(b"starscream" not in executable, "unexpected Starscream dependency")
    require(not any(marker in executable for marker in
                    (b"set up privy on this iphone", b"swapper_copy_fixture", b"swapper_perp_fixture")),
            "development controls present; rebuild Release without SWAPPER_DEVELOPMENT_FLAGS")
    print("Local checks passed: public wallet IDs, privacy manifests, local alerts and locked Live Perps.", flush=True)
    # Xcode can re-sign a paid team's development archive at export. Personal Teams cannot distribute.
    require(not (personal or widget_personal),
            "Personal Team provisioning. Re-archive both targets with an Apple Developer Program team.")
    print("Ready for Xcode validation. App Store Connect has not been contacted.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="path to Swapper.xcarchive")
    check(parser.parse_args().archive)
