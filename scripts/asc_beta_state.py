#!/usr/bin/env python3
"""Read-only: TestFlight and review state of Kumpaw builds."""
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
        raise SystemExit(f"FAIL {method} {path.split('?')[0]} {e.code} {[(x.get('code'), x.get('title')) for x in errs]}")

aid = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]["id"]
for b in call("GET", f"/v1/builds?filter[app]={aid}&sort=-uploadedDate&limit=2")["data"]:
    r = call("GET", f"/v1/betaAppReviewSubmissions?filter[build]={b['id']}")["data"]
    d = call("GET", f"/v1/builds/{b['id']}/buildBetaDetail")["data"]["attributes"]
    print("build", b["attributes"]["version"], "beta review:", [x["attributes"] for x in r], d["internalBuildState"], d["externalBuildState"])
for g in call("GET", f"/v1/apps/{aid}/betaGroups")["data"]:
    print({k: g["attributes"].get(k) for k in ("publicLinkEnabled", "publicLink", "publicLinkLimit")},
          "builds", [b["attributes"]["version"] for b in call("GET", f"/v1/betaGroups/{g['id']}/builds")["data"]])
    print(g["attributes"]["name"], [t["attributes"].get("state") for t in call("GET", f"/v1/betaGroups/{g['id']}/betaTesters?limit=200")["data"]])
for v in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"]:
    print("version", v["attributes"]["versionString"], v["attributes"]["appStoreState"])
