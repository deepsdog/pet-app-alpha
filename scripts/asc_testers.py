#!/usr/bin/env python3
"""Creates the internal TestFlight group "Kumpaw Internal" (all builds) with
only the account holder as tester. No names or addresses are printed; nothing is
submitted for review."""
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
gs = call("GET", f"/v1/apps/{aid}/betaGroups")["data"]
g = next((x for x in gs if x["attributes"]["name"] == "Kumpaw Internal"), None)
if g is None:
    g = call("POST", "/v1/betaGroups", {"data": {"type": "betaGroups",
             "attributes": {"name": "Kumpaw Internal", "isInternalGroup": True, "hasAccessToAllBuilds": True},
             "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
print("group:", g["attributes"]["name"], "internal", g["attributes"]["isInternalGroup"])
us = call("GET", "/v1/users?limit=200")["data"]
own = [u["attributes"] for u in us if "ACCOUNT_HOLDER" in (u["attributes"].get("roles") or [])]
print("account users:", len(us), "account holders:", len(own))
o = own[0]
if not call("GET", f"/v1/betaGroups/{g['id']}/betaTesters")["data"]:
    call("POST", "/v1/betaTesters", {"data": {"type": "betaTesters",
         "attributes": {"email": o["username"], "firstName": o.get("firstName"), "lastName": o.get("lastName")},
         "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": g["id"]}]}}}})
print("testers:", [t["attributes"].get("state") for t in call("GET", f"/v1/betaGroups/{g['id']}/betaTesters")["data"]])
