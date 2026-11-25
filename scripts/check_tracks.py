from google.oauth2 import service_account
from googleapiclient.discovery import build
import json

creds = service_account.Credentials.from_service_account_file(
    r"C:\Users\santhosh\Downloads\corout-uat-f02d3c1751f4.json",
    scopes=["https://www.googleapis.com/auth/androidpublisher"]
)
service = build("androidpublisher", "v3", credentials=creds)
pkg = "space.devmonks.coroute_app"
edit = service.edits().insert(body={}, packageName=pkg).execute()
edit_id = edit["id"]
tracks = service.edits().tracks().list(packageName=pkg, editId=edit_id).execute()
for t in tracks.get("tracks", []):
    print("Track:", t["track"])
    for r in t.get("releases", []):
        print("   Release: name=", r.get("name"), "status=", r.get("status"), "versionCodes=", r.get("versionCodes"))
