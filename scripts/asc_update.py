#!/usr/bin/env python3
"""Prepares version 1.0.1 (build and What's New). Does not submit."""
import json, os, re, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def call(method, path, payload=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(payload).encode() if payload else None,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        t = r.read()
        return json.loads(t) if t else {}
    except urllib.error.HTTPError as e:
        errs = json.loads(e.read() or b"{}").get("errors", [])
        raise SystemExit(f"FAIL {method} {path.split('?')[0]} {e.code} {[(x.get('code'), x.get('detail'), json.dumps((x.get('meta') or {}).get('associatedErrors'))[:1500]) for x in errs]}")

aid = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]["id"]
VER, MINBUILD = "1.0.1", 2004
NEW = {
 "id": "Yang baru di Kumpaw 1.0.1:\n\n• Saran teman dan tambah teman langsung dari Jelajah\n• Link profil pribadi untuk dibagikan\n• Tab Pengumuman: pet hilang dan kabar komunitas, lengkap dengan chat pengumuman\n• Komunitas: foto, video, kalender acara, dan polling\n• Daftar notifikasi di dalam aplikasi\n• Unggah foto tanpa harus mendaftarkan hewan, dan hapus unggahan langsung dari feed\n• Perbaikan tampilan",
 "en-US": "What's new in Kumpaw 1.0.1:\n\n• Friend suggestions, and add friends straight from Explore\n• A personal profile link to share\n• Announcements tab: lost pets and community news, with chat on lost-pet announcements\n• Communities: photos, videos, event calendar and polls\n• Notification list inside the app\n• Post photos without registering a pet, and delete your post straight from the feed\n• Layout fixes",
}
vs = [x for x in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if x["attributes"]["platform"] == "IOS"]
v = next((x for x in vs if x["attributes"]["versionString"] == VER), None)
if v is None:
    v = call("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions", "attributes": {"platform": "IOS", "versionString": VER, "releaseType": "AFTER_APPROVAL"},
             "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
vid = v["id"]
b = next(x for x in call("GET", f"/v1/builds?filter[app]={aid}&filter[preReleaseVersion.version]={VER}&sort=-uploadedDate&limit=5")["data"]
         if x["attributes"]["processingState"] == "VALID" and int(x["attributes"]["version"]) >= MINBUILD)
call("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
for l in call("GET", f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations")["data"]:
    t = NEW[l["attributes"]["locale"]]
    call("PATCH", f"/v1/appStoreVersionLocalizations/{l['id']}", {"data": {"type": "appStoreVersionLocalizations", "id": l["id"], "attributes": {"whatsNew": t}}})
a = call("GET", f"/v1/appStoreVersions/{vid}")["data"]["attributes"]
print("version:", a["versionString"], a["appStoreState"], a["releaseType"], "build", b["attributes"]["version"])
