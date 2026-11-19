"""
CoRoute Google Play Console Publisher
Automates uploading and publishing Android App Bundles (.aab) to Google Play tracks:
- internal
- alpha
- closed-group

Requirements:
  pip install google-api-python-client google-auth httplib2

Usage:
  python scripts/publish_play_console.py --key path/to/service_account.json
"""

import argparse
import sys
import os

def main():
    parser = argparse.ArgumentParser(description="Upload and publish AAB to Google Play tracks.")
    parser.add_argument("--key", default="play-service-account.json", help="Path to Google Play API service account JSON")
    parser.add_argument("--package", default="space.devmonks.coroute_app", help="Application package name")
    parser.add_argument("--aab", default=os.path.join(os.path.dirname(__file__), "..", "coroute_app", "release", "v3.57.0", "coroute-v3.57.0.aab"), help="Path to .aab file")
    parser.add_argument("--mapping", default=os.path.join(os.path.dirname(__file__), "..", "coroute_app", "build", "app", "outputs", "mapping", "release", "mapping.txt"), help="Path to mapping.txt")
    parser.add_argument("--version-name", default="3.57.0", help="Release version name")
    parser.add_argument("--release-notes", default="CoRoute v3.57.0: Planned trips with invites, RSVP and reminders; Profiles everywhere; Push catalogue and quiet hours; enhanced HUD and safety telemetry.", help="Release notes text")
    parser.add_argument("--tracks", nargs="+", default=["internal", "alpha", "Groups"], help="Tracks to publish to")
    args = parser.parse_args()

    if not os.path.exists(args.key):
        print(f"[!] Google Play Service Account key not found at: {args.key}")
        sys.exit(1)

    if not os.path.exists(args.aab):
        print(f"[!] Release AAB not found at: {args.aab}")
        sys.exit(1)

    try:
        from google.oauth2 import service_account
        from googleapiclient.discovery import build
        from googleapiclient.http import MediaFileUpload
    except ImportError:
        print("[!] Missing dependencies. Run: pip install google-api-python-client google-auth")
        sys.exit(1)

    print(f"[*] Authenticating with service account...")
    credentials = service_account.Credentials.from_service_account_file(
        args.key,
        scopes=["https://www.googleapis.com/auth/androidpublisher"]
    )
    service = build("androidpublisher", "v3", credentials=credentials)

    print(f"[*] Creating release edit for {args.package}...")
    edit_req = service.edits().insert(body={}, packageName=args.package)
    edit = edit_req.execute()
    edit_id = edit["id"]
    print(f"[+] Edit session initialized: ID {edit_id}")

    # Inspect existing tracks in the app
    try:
        existing_tracks = service.edits().tracks().list(packageName=args.package, editId=edit_id).execute()
        track_names = [t["track"] for t in existing_tracks.get("tracks", [])]
        print(f"[*] Available tracks in Play Console: {', '.join(track_names)}")
    except Exception as e:
        print(f"[!] Warning fetching tracks: {e}")
        track_names = []

    # Upload the App Bundle
    print(f"[*] Uploading AAB ({os.path.getsize(args.aab) / (1024*1024):.1f} MB): {args.aab}...")
    media = MediaFileUpload(args.aab, mimetype="application/octet-stream", resumable=True, chunksize=1024*1024*5)
    request = service.edits().bundles().upload(
        packageName=args.package,
        editId=edit_id,
        media_body=media
    )
    
    response = None
    while response is None:
        status, response = request.next_chunk()
        if status:
            print(f"    Uploaded {int(status.progress() * 100)}%...")
    
    version_code = response["versionCode"]
    print(f"[+] Bundle uploaded successfully! Version Code: {version_code}")

    # Upload Proguard Mapping file if available
    if os.path.exists(args.mapping):
        print(f"[*] Uploading deobfuscation mapping ({args.mapping})...")
        try:
            mapping_media = MediaFileUpload(args.mapping, mimetype="application/octet-stream")
            service.edits().deobfuscationfiles().upload(
                packageName=args.package,
                editId=edit_id,
                apkVersionCode=version_code,
                deobfuscationFileType="proguard",
                media_body=mapping_media
            ).execute()
            print("[+] De-obfuscation mapping uploaded successfully!")
        except Exception as e:
            print(f"[!] Warning uploading mapping file: {e}")

    # Determine tracks to assign to
    expanded_tracks = []
    for item in args.tracks:
        for part in item.split(","):
            part = part.strip()
            if part:
                expanded_tracks.append(part)

    target_tracks = []
    # Normalize requested tracks against available tracks in Play Console
    for req in expanded_tracks:
        matched = False
        for avail in track_names:
            if req.lower() == avail.lower() or (req.lower() in ("closed-group", "closed_group", "closedgroup") and "group" in avail.lower()):
                if avail not in target_tracks:
                    target_tracks.append(avail)
                matched = True
                break
        if not matched and req not in target_tracks:
            target_tracks.append(req)

    print(f"[*] Target release tracks: {', '.join(target_tracks)}")

    # Assign release to each track
    assigned_tracks = []
    for track in target_tracks:
        print(f"[*] Assigning version {version_code} to track '{track}'...")
        release_body = {
            "releases": [{
                "name": f"{args.version_name} ({version_code})",
                "versionCodes": [str(version_code)],
                "status": "completed",
                "releaseNotes": [{
                    "language": "en-US",
                    "text": args.release_notes
                }]
            }]
        }
        try:
            service.edits().tracks().update(
                packageName=args.package,
                editId=edit_id,
                track=track,
                body=release_body
            ).execute()
            print(f"[+] Track '{track}' assigned successfully.")
            assigned_tracks.append(track)
        except Exception as e:
            print(f"[!] Failed to update track '{track}': {e}")

    # Commit and publish
    if assigned_tracks:
        print(f"[*] Committing and publishing release edit {edit_id}...")
        commit_req = service.edits().commit(packageName=args.package, editId=edit_id).execute()
        print(f"[+] Successfully published to tracks: {', '.join(assigned_tracks)} on Google Play Console!")
    else:
        print(f"[!] No tracks were assigned. Release not committed.")

if __name__ == "__main__":
    main()
