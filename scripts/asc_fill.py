#!/usr/bin/env python3
"""Fills Kumpaw's App Store Connect text fields from branding/app-store/LISTING.md
(name, subtitle, categories, content rights, privacy/support URLs, description,
keywords, promotional text, copyright, en-US localization). Screenshots, App
Privacy, age rating and review contact are left for the person."""
import json, os, re, sys, time, urllib.request, urllib.parse
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})
log = []

def call(method, path, payload=None, **q):
    url = "https://api.appstoreconnect.apple.com" + path + ("?" + urllib.parse.urlencode(q) if q else "")
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        return json.load(r) if r.status != 204 else {}
    except urllib.error.HTTPError as e:
        msg = e.read().decode()
        try:
            msg = "; ".join(x.get("detail", "") for x in json.loads(msg).get("errors", []))
        except Exception:
            msg = msg[:300]
        log.append(f"FAIL {method} {path}: {e.code} {msg}")
        return None

md = open("branding/app-store/LISTING.md").read()
blocks = re.findall(r"```\n(.*?)```", md, re.S)
promo_id, promo_en, kw_id, kw_en, desc_id, desc_en = [b.strip() for b in blocks[:6]]
L = {
    "id": dict(name="Kumpaw: Komunitas Anabul", subtitle="Pet hilang, peta & komunitas",
               privacy="https://kumpaw.pages.dev/legal/privacy.html", support="https://kumpaw.pages.dev/support.html",
               desc=desc_id, kw=kw_id, promo=promo_id),
    "en-US": dict(name="Kumpaw: Pet Owner Community", subtitle="Lost pets, maps & communities",
                  privacy="https://kumpaw.pages.dev/legal/en/privacy.html", support="https://kumpaw.pages.dev/support-en.html",
                  desc=desc_en, kw=kw_en, promo=promo_en),
}
app = call("GET", "/v1/apps", **{"filter[bundleId]": "com.qodetech.kumpaw"})["data"][0]
aid = app["id"]
if call("PATCH", f"/v1/apps/{aid}", {"data": {"type": "apps", "id": aid,
        "attributes": {"contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"}}}) is not None:
    log.append("ok content rights")
info = call("GET", f"/v1/apps/{aid}/appInfos")["data"][0]
if call("PATCH", f"/v1/appInfos/{info['id']}", {"data": {"type": "appInfos", "id": info["id"], "relationships": {
        "primaryCategory": {"data": {"type": "appCategories", "id": "SOCIAL_NETWORKING"}},
        "secondaryCategory": {"data": {"type": "appCategories", "id": "LIFESTYLE"}}}}}) is not None:
    log.append("ok categories")
locs = {l["attributes"]["locale"]: l for l in call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]}
for loc, v in L.items():
    attrs = {"name": v["name"], "subtitle": v["subtitle"], "privacyPolicyUrl": v["privacy"]}
    if loc in locs:
        r = call("PATCH", f"/v1/appInfoLocalizations/{locs[loc]['id']}", {"data": {"type": "appInfoLocalizations", "id": locs[loc]["id"], "attributes": attrs}})
    else:
        r = call("POST", "/v1/appInfoLocalizations", {"data": {"type": "appInfoLocalizations", "attributes": {"locale": loc, **attrs},
                 "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}})
    if r is not None: log.append(f"ok app info {loc}")
ver = [v for v in call("GET", f"/v1/apps/{aid}/appStoreVersions")["data"] if v["attributes"]["platform"] == "IOS"][0]
if call("PATCH", f"/v1/appStoreVersions/{ver['id']}", {"data": {"type": "appStoreVersions", "id": ver["id"],
        "attributes": {"copyright": "2026 PT Qode Tech Indonesia"}}}) is not None:
    log.append("ok copyright")
vlocs = {l["attributes"]["locale"]: l for l in call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreVersionLocalizations")["data"]}
for loc, v in L.items():
    attrs = {"description": v["desc"], "keywords": v["kw"], "promotionalText": v["promo"],
             "supportUrl": v["support"], "marketingUrl": "https://kumpaw.pages.dev"}
    if loc in vlocs:
        r = call("PATCH", f"/v1/appStoreVersionLocalizations/{vlocs[loc]['id']}", {"data": {"type": "appStoreVersionLocalizations", "id": vlocs[loc]["id"], "attributes": attrs}})
    else:
        r = call("POST", "/v1/appStoreVersionLocalizations", {"data": {"type": "appStoreVersionLocalizations", "attributes": {"locale": loc, **attrs},
                 "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver["id"]}}}}})
    if r is not None: log.append(f"ok version texts {loc}")
text = "\n".join(log)
print(text)
with open(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/null"), "a") as f:
    f.write("```\n" + text + "\n```\n")
