#!/usr/bin/env python3
"""Prepares App Store version 1.0.0 of Kumpaw (never submits): version number,
age rating 13+ (calculated), review notes and demo account. With DEMO=1 a new random demo
password is stored in App Store Connect; only its bcrypt hash is printed, to
create the account in the database."""
import json, os, re, secrets, sys, time, urllib.request, urllib.error
import jwt

DEMO_USER = "appreview@kumpaw.example"
raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})
failed = []

def call(method, path, payload=None, quiet=False):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path,
                                 data=json.dumps(payload).encode() if payload else None, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        return json.load(r) if r.status != 204 else {}
    except urllib.error.HTTPError as e:
        # Error text only for calls that carry no password.
        print("FAIL", method, path, e.code, "" if quiet else e.read().decode()[:1500])
        failed.append(path)

app = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]
ver = [v for v in call("GET", f"/v1/apps/{app['id']}/appStoreVersions")["data"] if v["attributes"]["platform"] == "IOS"][0]
if ver["attributes"]["versionString"] != "1.0.0":
    r = call("PATCH", f"/v1/appStoreVersions/{ver['id']}", {"data": {"type": "appStoreVersions", "id": ver["id"],
             "attributes": {"versionString": "1.0.0"}}})
    print("version:", r and r["data"]["attributes"]["versionString"])

info = call("GET", f"/v1/apps/{app['id']}/appInfos")["data"][0]
decl = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
r = call("PATCH", f"/v1/ageRatingDeclarations/{decl['id']}", {"data": {"type": "ageRatingDeclarations", "id": decl["id"],
         "attributes": {"socialMedia": True, "ageRatingOverrideV2": "NONE"}}})
if r:
    a = r["data"]["attributes"]
    print("age answers:", {k: v for k, v in a.items() if v not in (None, False, "NONE")})
    print("unanswered:", [k for k, v in a.items() if v is None])
    print("rating:", call("GET", f"/v1/appInfos/{info['id']}")["data"]["attributes"].get("appStoreAgeRating"))

t = call("GET", f"/v1/appInfos/{info['id']}/territoryAgeRatings?limit=200&include=territory")
for x in (t or {}).get("data", []):
    c = ((x.get("relationships", {}).get("territory", {}) or {}).get("data") or {}).get("id")
    if c in ("IDN", "USA"): print("territory", c, x["attributes"])
notes = re.findall(r"```\n(.*?)```", open("branding/app-store/LISTING.md").read(), re.S)[6].strip()
rd = call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreReviewDetail")["data"]
attrs = {"notes": notes, "demoAccountRequired": True}
if os.environ.get("DEMO") == "1":
    import bcrypt
    pw = secrets.token_urlsafe(18)
    print("::add-mask::" + pw)
    attrs.update(demoAccountName=DEMO_USER, demoAccountPassword=pw)
r = call("PATCH", f"/v1/appStoreReviewDetails/{rd['id']}", {"data": {"type": "appStoreReviewDetails", "id": rd["id"], "attributes": attrs}}, quiet=True)
if r:
    a = r["data"]["attributes"]
    print("review: notes", len(a.get("notes") or ""), "chars; demo user is the review account:", a.get("demoAccountName") == DEMO_USER)
    if "demoAccountPassword" in attrs:
        print("password readable back:", a.get("demoAccountPassword") == pw)
        print("bcrypt:", bcrypt.hashpw(pw.encode(), bcrypt.gensalt(12)).decode())
sys.exit(1 if failed else 0)
