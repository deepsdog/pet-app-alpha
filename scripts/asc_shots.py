#!/usr/bin/env python3
"""Uploads Kumpaw's App Store screenshots (branding/app-store/screenshots/<lang>/*.png,
1290x2796) to the iPhone 6.9" set of version 1.0, for id and en-US. Replaces
screenshots already in those sets. No submission."""
import glob, hashlib, json, os, re, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def call(method, path, payload=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path,
                                 data=json.dumps(payload).encode() if payload else None, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        return json.load(r) if r.status != 204 else {}
    except urllib.error.HTTPError as e:
        raise SystemExit(f"FAIL {method} {path} {e.code} {e.read().decode()[:1500]}")

DISPLAY = "APP_IPHONE_67"
LANGS = {"id": "id", "en-US": "en"}
app = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]
ver = [v for v in call("GET", f"/v1/apps/{app['id']}/appStoreVersions")["data"] if v["attributes"]["platform"] == "IOS"][0]
locs = {l["attributes"]["locale"]: l["id"] for l in call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreVersionLocalizations")["data"]}
for loc, folder in LANGS.items():
    lid = locs[loc]
    sets = call("GET", f"/v1/appStoreVersionLocalizations/{lid}/appScreenshotSets")["data"]
    s = next((x for x in sets if x["attributes"]["screenshotDisplayType"] == DISPLAY), None)
    if s is None:
        s = call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                 "attributes": {"screenshotDisplayType": DISPLAY},
                 "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": lid}}}}})["data"]
    for old in call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots")["data"]:
        call("DELETE", f"/v1/appScreenshots/{old['id']}")
    for f in sorted(glob.glob(f"branding/app-store/screenshots/{folder}/*.png")):
        data = open(f, "rb").read()
        shot = call("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots",
                    "attributes": {"fileName": os.path.basename(f), "fileSize": len(data)},
                    "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": s["id"]}}}}})["data"]
        for op in shot["attributes"]["uploadOperations"]:
            chunk = data[op["offset"]:op["offset"] + op["length"]]
            req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            urllib.request.urlopen(req).read()
        call("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {"type": "appScreenshots", "id": shot["id"],
             "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
        print("uploaded", loc, os.path.basename(f))
    time.sleep(20)
    for x in call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots")["data"]:
        st = x["attributes"].get("assetDeliveryState") or {}
        print(" ", loc, x["attributes"]["fileName"], st.get("state"), st.get("errors") or "")
