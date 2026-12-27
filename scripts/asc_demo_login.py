#!/usr/bin/env python3
"""Signs in to Kumpaw with the review account stored in App Store Connect, as
Apple's reviewer will. Prints no credentials or tokens."""
import json, os, re, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def req(url, headers, payload=None):
    r = urllib.request.Request(url, data=json.dumps(payload).encode() if payload is not None else None,
                               headers={**headers, "Content-Type": "application/json"})
    try:
        t = urllib.request.urlopen(r).read()
        return json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        raise SystemExit(f"FAIL {url.split('?')[0]} {e.code} {json.loads(e.read() or b'{}').get('msg')}")

A = {"Authorization": "Bearer " + tok}
api = "https://api.appstoreconnect.apple.com/v1"
app = req(api + "/apps?filter[bundleId]=com.qodetech.kumpaw", A)["data"][0]["id"]
ver = [v for v in req(f"{api}/apps/{app}/appStoreVersions", A)["data"] if v["attributes"]["platform"] == "IOS"][0]["id"]
d = req(f"{api}/appStoreVersions/{ver}/appStoreReviewDetail", A)["data"]["attributes"]
cfg = json.load(open("config/connected.json"))
url, key = cfg["SUPABASE_URL"], cfg["SUPABASE_KEY"]
s = req(url + "/auth/v1/token?grant_type=password", {"apikey": key}, {"email": d["demoAccountName"], "password": d["demoAccountPassword"]})
print("login ok:", bool(s.get("access_token")))
H = {"apikey": key, "Authorization": "Bearer " + s["access_token"]}
print("consent screen first:", req(url + "/rest/v1/rpc/policy_consent_needed", H, {}))
print("own pets:", [p["name"] for p in req(url + f"/rest/v1/pets?select=name&owner_id=eq.{s['user']['id']}", H)])
print("friends:", [(c.get("status"), c.get("display_name") or c.get("name")) for c in req(url + "/rest/v1/rpc/my_connections", H, {})])
print("chat messages:", len(req(url + "/rest/v1/messages?select=id", H)))
