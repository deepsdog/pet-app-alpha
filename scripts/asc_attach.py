#!/usr/bin/env python3
"""Waits for the newest 1.0.0 build and selects it on App Store version 1.0.0.
Never submits for review."""
import json, os, re, sys, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"

def call(method, path, payload=None):
    tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
                     pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(payload).encode() if payload else None,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        return json.load(r) if r.status != 204 else {}
    except urllib.error.HTTPError as e:
        raise SystemExit(f"FAIL {method} {path} {e.code} {e.read().decode()[:1500]}")

aid = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]["id"]
ver = [v for v in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if v["attributes"]["platform"] == "IOS"][0]
MIN = 2003  # 2002 lacks the location text (ITMS-90683)
for _ in range(40):
    bs = call("GET", f"/v1/builds?filter[app]={aid}&filter[preReleaseVersion.version]=1.0.0&sort=-uploadedDate&limit=1")["data"]
    bs = [b for b in bs if int(b["attributes"]["version"]) >= MIN]
    st = bs[0]["attributes"]["processingState"] if bs else "not uploaded yet"
    print("build:", bs[0]["attributes"]["version"] if bs else "-", st, flush=True)
    if st != "PROCESSING" and bs: break
    time.sleep(30)
else:
    sys.exit("no processed 1.0.0 build")
if st != "VALID": sys.exit("build is " + st)
call("PATCH", f"/v1/appStoreVersions/{ver['id']}/relationships/build", {"data": {"type": "builds", "id": bs[0]["id"]}})
b = call("GET", f"/v1/appStoreVersions/{ver['id']}/build")["data"]["attributes"]
print("selected on version", ver["attributes"]["versionString"], ":", b["version"], "expired", b["expired"], "| state", ver["attributes"].get("appStoreState"))
