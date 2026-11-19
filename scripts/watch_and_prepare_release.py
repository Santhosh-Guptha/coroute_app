"""
CoRoute Release Monitor & Automated Staging Pipeline
Checks coroute_app/_incoming for new sync zip archives, merges updates,
runs tests & analysis, builds production release binaries, and stages artifacts.
"""

import os
import sys
import json
import zipfile
import shutil
import subprocess
import hashlib
import glob
import re

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
APP_DIR = os.path.join(ROOT_DIR, "coroute_app")
INCOMING_DIR = os.path.join(APP_DIR, "_incoming")
TRACKER_FILE = os.path.join(INCOMING_DIR, ".processed_zips.json")

def load_processed():
    if os.path.exists(TRACKER_FILE):
        try:
            with open(TRACKER_FILE, "r", encoding="utf-8") as f:
                return set(json.load(f))
        except Exception:
            return set()
    return set()

def save_processed(processed_set):
    with open(TRACKER_FILE, "w", encoding="utf-8") as f:
        json.dump(sorted(list(processed_set)), f, indent=2)

def get_hash(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest()

def check_for_new_zips():
    processed = load_processed()
    all_zips = [f for f in os.listdir(INCOMING_DIR) if f.endswith(".zip")]
    new_zips = [f for f in all_zips if f not in processed]
    # Sort by file modification time
    new_zips.sort(key=lambda f: os.path.getmtime(os.path.join(INCOMING_DIR, f)))
    return new_zips

def run_cmd(cmd, cwd=None):
    print(f"[*] Running: {cmd} (cwd={cwd or ROOT_DIR})")
    res = subprocess.run(cmd, shell=True, cwd=cwd or ROOT_DIR, capture_output=True, text=True)
    if res.returncode != 0:
        print(f"[!] Command failed (code {res.returncode}):\n{res.stderr}\n{res.stdout}")
        return False, res.stdout, res.stderr
    return True, res.stdout, res.stderr

def prepare_release(new_zips):
    processed = load_processed()
    scratch_dir = os.path.join(APP_DIR, "scratch_incoming")
    os.makedirs(scratch_dir, exist_ok=True)

    print(f"[*] Found {len(new_zips)} new archive(s): {', '.join(new_zips)}")

    for z_name in new_zips:
        z_path = os.path.join(INCOMING_DIR, z_name)
        print(f"[*] Extracting {z_name}...")
        with zipfile.ZipFile(z_path, "r") as zf:
            zf.extractall(scratch_dir)

    print("[*] Merging extracted files into coroute_app...")
    for root, dirs, files in os.walk(scratch_dir):
        rel_path = os.path.relpath(root, scratch_dir)
        target_dir = os.path.join(APP_DIR, rel_path)
        os.makedirs(target_dir, exist_ok=True)
        for file in files:
            src_file = os.path.join(root, file)
            dst_file = os.path.join(target_dir, file)
            shutil.copy2(src_file, dst_file)

    shutil.rmtree(scratch_dir, ignore_errors=True)

    # Detect version from pubspec.yaml
    pubspec_path = os.path.join(APP_DIR, "pubspec.yaml")
    version_name = "3.57.1"
    version_code = "10038"
    if os.path.exists(pubspec_path):
        with open(pubspec_path, "r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("version:"):
                    match = re.search(r"version:\s*([0-9\.]+)\+?(\d+)?", line)
                    if match:
                        version_name = match.group(1)
                        if match.group(2):
                            version_code = match.group(2)
                    break

    print(f"[*] Detected application version: {version_name}+{version_code}")

    # Check gateway package-lock
    gw_pkg = os.path.join(APP_DIR, "gateway", "package.json")
    if os.path.exists(gw_pkg):
        print("[*] Updating gateway/package-lock.json...")
        run_cmd("npm install --package-lock-only", cwd=os.path.join(APP_DIR, "gateway"))

    # Run flutter analyze
    print("[*] Running flutter analyze...")
    ok, out, err = run_cmd("flutter analyze", cwd=APP_DIR)
    if not ok:
        print("[!] flutter analyze reported errors. Aborting auto-build.")
        return False, f"Analyzer error: {err or out}"

    # Run flutter tests
    print("[*] Running flutter tests...")
    ok, out, err = run_cmd("flutter test", cwd=APP_DIR)
    if not ok:
        print(f"[!] Warning: flutter test output:\n{err or out}")

    # Build production App Bundle
    print(f"[*] Building App Bundle (v{version_name}+{version_code})...")
    ok, out, err = run_cmd("flutter build appbundle --release --obfuscate --split-debug-info=build/symbols", cwd=APP_DIR)
    if not ok:
        return False, f"Bundle build failed: {err or out}"

    # Build split APKs
    print("[*] Building Split APKs...")
    run_cmd("flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols", cwd=APP_DIR)

    # Build universal APK
    print("[*] Building Universal APK...")
    run_cmd("flutter build apk --release --obfuscate --split-debug-info=build/symbols", cwd=APP_DIR)

    # Stage artifacts into coroute_app/release/v<version>
    rel_out_dir = os.path.join(APP_DIR, "release", f"v{version_name}")
    os.makedirs(rel_out_dir, exist_ok=True)

    aab_src = os.path.join(APP_DIR, "build", "app", "outputs", "bundle", "release", "app-release.aab")
    aab_dst = os.path.join(rel_out_dir, f"coroute-v{version_name}.aab")
    if os.path.exists(aab_src):
        shutil.copy2(aab_src, aab_dst)

    apk_outputs = os.path.join(APP_DIR, "build", "app", "outputs", "flutter-apk")
    arm64_dst = os.path.join(rel_out_dir, f"coroute-v{version_name}-arm64.apk")
    arm32_dst = os.path.join(rel_out_dir, f"coroute-v{version_name}-arm32.apk")
    x86_dst = os.path.join(rel_out_dir, f"coroute-v{version_name}-x86_64.apk")
    univ_dst = os.path.join(rel_out_dir, f"coroute-v{version_name}-universal.apk")

    if os.path.exists(os.path.join(apk_outputs, "app-arm64-v8a-release.apk")):
        shutil.copy2(os.path.join(apk_outputs, "app-arm64-v8a-release.apk"), arm64_dst)
    if os.path.exists(os.path.join(apk_outputs, "app-armeabi-v7a-release.apk")):
        shutil.copy2(os.path.join(apk_outputs, "app-armeabi-v7a-release.apk"), arm32_dst)
    if os.path.exists(os.path.join(apk_outputs, "app-x86_64-release.apk")):
        shutil.copy2(os.path.join(apk_outputs, "app-x86_64-release.apk"), x86_dst)
    if os.path.exists(os.path.join(apk_outputs, "app-release.apk")):
        shutil.copy2(os.path.join(apk_outputs, "app-release.apk"), univ_dst)

    # Compute checksums
    print("[*] Generating SHA256 checksums...")
    arm64_h = get_hash(arm64_dst) if os.path.exists(arm64_dst) else ""
    arm32_h = get_hash(arm32_dst) if os.path.exists(arm32_dst) else ""
    x86_h = get_hash(x86_dst) if os.path.exists(x86_dst) else ""
    univ_h = get_hash(univ_dst) if os.path.exists(univ_dst) else ""
    aab_h = get_hash(aab_dst) if os.path.exists(aab_dst) else ""

    sums_lines = [
        f"{arm64_h}  coroute.apk",
        f"{arm64_h}  coroute-arm64-v8a.apk",
        f"{arm64_h}  coroute-v{version_name}-arm64.apk",
        f"{arm64_h}  app-arm64-v8a-release.apk",
        f"{arm32_h}  coroute-32bit.apk",
        f"{arm32_h}  coroute-armeabi-v7a.apk",
        f"{arm32_h}  coroute-v{version_name}-arm32.apk",
        f"{arm32_h}  app-armeabi-v7a-release.apk",
        f"{x86_h}  coroute-x86_64.apk",
        f"{x86_h}  coroute-v{version_name}-x86_64.apk",
        f"{x86_h}  app-x86_64-release.apk",
        f"{univ_h}  coroute-v{version_name}-universal.apk",
        f"{univ_h}  app-release.apk",
        f"{aab_h}  coroute-v{version_name}.aab",
        f"{aab_h}  app-release.aab\n"
    ]
    sums_content = "\n".join(sums_lines)

    with open(os.path.join(rel_out_dir, "SHA256SUMS.txt"), "w") as f:
        f.write(sums_content)

    gw_public = os.path.join(APP_DIR, "gateway", "public")
    if os.path.exists(gw_public):
        with open(os.path.join(gw_public, "SHA256SUMS.txt"), "w") as f:
            f.write(sums_content)
        if os.path.exists(arm64_dst):
            shutil.copy2(arm64_dst, os.path.join(gw_public, f"coroute-v{version_name}-arm64.apk"))
            shutil.copy2(arm64_dst, os.path.join(gw_public, "coroute-arm64-v8a.apk"))
            shutil.copy2(arm64_dst, os.path.join(gw_public, "app-arm64-v8a-release.apk"))
            shutil.copy2(arm64_dst, os.path.join(gw_public, "coroute.apk"))
        if os.path.exists(arm32_dst):
            shutil.copy2(arm32_dst, os.path.join(gw_public, f"coroute-v{version_name}-arm32.apk"))
            shutil.copy2(arm32_dst, os.path.join(gw_public, "coroute-32bit.apk"))
            shutil.copy2(arm32_dst, os.path.join(gw_public, "coroute-armeabi-v7a.apk"))
            shutil.copy2(arm32_dst, os.path.join(gw_public, "app-armeabi-v7a-release.apk"))
        if os.path.exists(x86_dst):
            shutil.copy2(x86_dst, os.path.join(gw_public, f"coroute-v{version_name}-x86_64.apk"))
            shutil.copy2(x86_dst, os.path.join(gw_public, "coroute-x86_64.apk"))
            shutil.copy2(x86_dst, os.path.join(gw_public, "app-x86_64-release.apk"))
        if os.path.exists(univ_dst):
            shutil.copy2(univ_dst, os.path.join(gw_public, "app-release.apk"))

    # Update processed set
    for z in new_zips:
        processed.add(z)
    save_processed(processed)

    # Git commit
    run_cmd(f'git add . && git commit -m "feat(release): v{version_name}+{version_code} automated staging"')

    return True, {
        "version_name": version_name,
        "version_code": version_code,
        "aab_path": aab_dst,
        "universal_apk": univ_dst,
        "release_dir": rel_out_dir,
        "zips_processed": new_zips
    }

def main():
    check_only = "--check" in sys.argv
    new_zips = check_for_new_zips()

    if not new_zips:
        print("NO_NEW_ARCHIVES")
        sys.exit(0)

    print(f"NEW_ARCHIVES_DETECTED: {','.join(new_zips)}")
    if check_only:
        sys.exit(10)  # Exit code 10 means new archives found in check-only mode

    success, result = prepare_release(new_zips)
    if success:
        print(f"RELEASE_READY_FOR_CONFIRMATION: {json.dumps(result)}")
        sys.exit(0)
    else:
        print(f"RELEASE_PREPARATION_FAILED: {result}")
        sys.exit(1)

if __name__ == "__main__":
    main()
