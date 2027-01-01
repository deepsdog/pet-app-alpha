#!/usr/bin/env python3
"""Makes the approved 1.0.0 public. Only with RELEASE=1, and only after the owner said yes."""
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
v = next(x for x in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if x["attributes"]["platform"] == "IOS" and x["attributes"]["versionString"] == "1.0.0")
print("before:", v["attributes"]["appStoreState"])
if os.environ.get("RELEASE") == "1":
    assert v["attributes"]["appStoreState"] == "PENDING_DEVELOPER_RELEASE"
    call("POST", "/v1/appStoreVersionReleaseRequests", {"data": {"type": "appStoreVersionReleaseRequests",
         "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
    time.sleep(10)
    print("after:", call("GET", f"/v1/appStoreVersions/{v['id']}")["data"]["attributes"]["appStoreState"])
