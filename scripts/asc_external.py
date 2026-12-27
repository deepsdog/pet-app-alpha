#!/usr/bin/env python3
"""Prepares external TestFlight testing of Kumpaw: group "Kumpaw Tester" with a
public link, beta texts, beta review contact and demo account (copied from the
App Store review details). Sends the build to Beta App Review only with
SUBMIT=1. Prints no credentials or contact details."""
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
ver = [v for v in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if v["attributes"]["platform"] == "IOS"][0]
build = call("GET", f"/v1/appStoreVersions/{ver['id']}/build")["data"]
assert build["attributes"]["version"] == "2003", "Pak D approved build 2003 only"
FEEDBACK = "goodsamaritanscompany@gmail.com"
TEXT = {
    "id": dict(desc="Kumpaw adalah aplikasi komunitas pemilik hewan peliharaan di Indonesia: berbagi foto dan video anabul, ngobrol dengan teman, bergabung ke komunitas, mengumumkan hewan hilang, dan berbagi lokasi live ke teman. Untuk usia 13 tahun ke atas; di bawah 18 tahun dengan izin orang tua atau wali.",
               new="Mohon coba: 1) daftar dan masuk, 2) tambah profil hewan, 3) unggah foto hewan, 4) cari teman lewat email lalu ngobrol, 5) gabung komunitas. Laporkan masalah lewat tangkapan layar di TestFlight.",
               privacy="https://kumpaw.pages.dev/legal/privacy.html"),
    "en-US": dict(desc="Kumpaw is a community app for pet owners in Indonesia: share photos and videos of your pets, chat with friends, join communities, announce lost pets and share your live location with friends. For ages 13 and over; under 18 with the consent of a parent or guardian.",
                  new="Please try: 1) sign up and sign in, 2) add a pet profile, 3) post a pet photo, 4) find a friend by email and chat, 5) join a community. Report problems with a screenshot in TestFlight.",
                  privacy="https://kumpaw.pages.dev/legal/en/privacy.html"),
}

def upsert(kind, existing, rel, attrs):
    for loc, a in attrs.items():
        old = next((x for x in existing if x["attributes"]["locale"] == loc), None)
        if old:
            call("PATCH", f"/v1/{kind}/{old['id']}", {"data": {"type": kind, "id": old["id"], "attributes": a}})
        else:
            call("POST", f"/v1/{kind}", {"data": {"type": kind, "attributes": {"locale": loc, **a}, "relationships": rel}})
        print("ok", kind, loc)

upsert("betaAppLocalizations", call("GET", f"/v1/apps/{aid}/betaAppLocalizations")["data"],
       {"app": {"data": {"type": "apps", "id": aid}}},
       {l: {"description": t["desc"], "feedbackEmail": FEEDBACK, "privacyPolicyUrl": t["privacy"], "marketingUrl": "https://kumpaw.pages.dev"} for l, t in TEXT.items()})
upsert("betaBuildLocalizations", call("GET", f"/v1/builds/{build['id']}/betaBuildLocalizations")["data"],
       {"build": {"data": {"type": "builds", "id": build["id"]}}}, {l: {"whatsNew": t["new"]} for l, t in TEXT.items()})
rd = call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreReviewDetail")["data"]["attributes"]
bd = call("GET", f"/v1/apps/{aid}/betaAppReviewDetail")["data"]
keys = ("contactFirstName", "contactLastName", "contactPhone", "contactEmail", "demoAccountName", "demoAccountPassword", "demoAccountRequired", "notes")
call("PATCH", f"/v1/betaAppReviewDetails/{bd['id']}", {"data": {"type": "betaAppReviewDetails", "id": bd["id"], "attributes": {k: rd[k] for k in keys}}})
print("ok beta review contact and demo account")
g = next((x for x in call("GET", f"/v1/apps/{aid}/betaGroups")["data"] if x["attributes"]["name"] == "Kumpaw Tester"), None)
if g is None:
    g = call("POST", "/v1/betaGroups", {"data": {"type": "betaGroups",
             "attributes": {"name": "Kumpaw Tester", "publicLinkEnabled": True, "publicLinkLimitEnabled": True, "publicLinkLimit": 100, "feedbackEnabled": True},
             "relationships": {"app": {"data": {"type": "apps", "id": aid}}}}})["data"]
a = g["attributes"]
print("group:", {k: a.get(k) for k in ("name", "isInternalGroup", "publicLinkEnabled", "publicLink", "publicLinkLimit")})
if os.environ.get("SUBMIT") == "1":
    call("POST", f"/v1/betaGroups/{g['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]})
    r = call("POST", "/v1/betaAppReviewSubmissions", {"data": {"type": "betaAppReviewSubmissions", "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
    print("beta review:", r["data"]["attributes"])
print("build", build["attributes"]["version"], call("GET", f"/v1/builds/{build['id']}/buildBetaDetail")["data"]["attributes"])
