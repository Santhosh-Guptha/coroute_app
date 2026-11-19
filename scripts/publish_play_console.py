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
    parser.add_argument("--aab", default=os.path.join(os.path.dirname(__file__), "..", "coroute_app", "release", "v3.56.0", "coroute-v3.56.0.aab"), help="Path to .aab file")
    parser.add_argument("--tracks", nargs="+", default=["internal", "alpha"], help="Tracks to publish to")
    args = parser.parse_args()

    if not os.path.exists(args.key):
        print(f"[!] Google Play Service Account key not found at: {args.key}")
        print("To enable full CLI publishing:")
        print("1. Go to Google Play Console -> Developer account -> API access.")
        print("2. Link or create a Google Cloud Service Account with 'Release to testing tracks' permissions.")
        print("3. Download the JSON key file and pass it via --key <path>.")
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

    print(f"[*] Uploading AAB: {args.aab}...")
    media = MediaFileUpload(args.aab, mimetype="application/octet-stream", resumable=True)
    bundle_upload = service.edits().bundles().upload(
        packageName=args.package,
        editId=edit_id,
        media_body=media
    ).execute()
    version_code = bundle_upload["versionCode"]
    print(f"[+] Bundle uploaded successfully! Version Code: {version_code}")

    for track in args.tracks:
        print(f"[*] Assigning version {version_code} to track '{track}'...")
        service.edits().tracks().update(
            packageName=args.package,
            editId=edit_id,
            track=track,
            body={
                "releases": [{
                    "name": f"3.56.0 ({version_code})",
                    "versionCodes": [str(version_code)],
                    "status": "completed",
                    "releaseNotes": [{
                        "language": "en-US",
                        "text": "CoRoute v3.56.0: Hardened v3.64 intelligence, secure sessions, updated SOS & live telemetry."
                    }]
                }]
            }
        ).execute()
        print(f"[+] Track '{track}' assigned.")

    print(f"[*] Committing and publishing release edit {edit_id}...")
    commit_req = service.edits().commit(packageName=args.package, editId=edit_id).execute()
    print(f"[+] Successfully published to all requested tracks on Google Play Console!")

if __name__ == "__main__":
    main()
