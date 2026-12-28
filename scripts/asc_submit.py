#!/usr/bin/env python3
"""Sets manual release and submits version 1.0.0 (build 2003) to App Review.
Approved by the owner on 2026-12-28. Without SUBMIT=1 it only sets manual release."""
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
v = [x for x in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if x["attributes"]["platform"] == "IOS"][0]
vid = v["id"]
assert v["attributes"]["versionString"] == "1.0.0" and v["attributes"]["appStoreState"] == "PREPARE_FOR_SUBMISSION", v["attributes"]
assert call("GET", f"/v1/appStoreVersions/{vid}/build")["data"]["attributes"]["version"] == "2003"
if v["attributes"]["releaseType"] != "MANUAL":
    call("PATCH", f"/v1/appStoreVersions/{vid}", {"data": {"type": "appStoreVersions", "id": vid, "attributes": {"releaseType": "MANUAL"}}})
rt = call("GET", f"/v1/appStoreVersions/{vid}")["data"]["attributes"]["releaseType"]
print("release type:", rt)
assert rt == "MANUAL"
if os.environ.get("SUBMIT") == "1":
    old = [x for x in call("GET", f"/v1/reviewSubmissions?filter[app]={aid}&filter[platform]=IOS")["data"] if x["attributes"]["state"] != "COMPLETE"]
    print("open submissions:", [x["attributes"]["state"] for x in old])
    assert not [x for x in old if x["attributes"]["state"] != "READY_FOR_REVIEW"], "already submitted"
    sub = old[0] if old else call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
        "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
    if not call("GET", f"/v1/reviewSubmissions/{sub['id']}/items")["data"]:
        call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    r = call("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {"type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})
    print("submission:", {k: r["data"]["attributes"].get(k) for k in ("state", "submittedDate")})
a = call("GET", f"/v1/appStoreVersions/{vid}")["data"]["attributes"]
print("version:", a["versionString"], a["appStoreState"], a["releaseType"])
