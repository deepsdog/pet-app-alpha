#!/usr/bin/env python3
"""Read-only App Store Connect status for Kumpaw (no secrets printed)."""
import json, os, re, sys, time, urllib.request, urllib.parse
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def get(path, **q):
    url = "https://api.appstoreconnect.apple.com" + path + ("?" + urllib.parse.urlencode(q) if q else "")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + tok})
    try:
        return json.load(urllib.request.urlopen(req))
    except urllib.error.HTTPError as e:
        return {"error": e.code, "body": e.read().decode()[:300]}

out = []
apps = get("/v1/apps", **{"filter[bundleId]": "com.qodetech.kumpaw"})
if not apps.get("data"):
    print(json.dumps(apps)); sys.exit(1)
app = apps["data"][0]; aid = app["id"]
out.append(f"App: {app['attributes']['name']} (Apple ID {aid}), primary locale {app['attributes'].get('primaryLocale')}, contentRights {app['attributes'].get('contentRightsDeclaration')}")
infos = get(f"/v1/apps/{aid}/appInfos", include="primaryCategory,secondaryCategory")
for inf in infos.get("data", []):
    a = inf["attributes"]; r = inf.get("relationships", {})
    pc = (r.get("primaryCategory", {}).get("data") or {}).get("id")
    sc = (r.get("secondaryCategory", {}).get("data") or {}).get("id")
    out.append(f"AppInfo {inf['id']}: state {a.get('appStoreState') or a.get('state')}, ageRating {a.get('appStoreAgeRating')}, primaryCategory {pc}, secondaryCategory {sc}")
    locs = get(f"/v1/appInfos/{inf['id']}/appInfoLocalizations")
    for l in locs.get("data", []):
        la = l["attributes"]
        out.append(f"  [{la['locale']}] name={la.get('name')!r} subtitle={la.get('subtitle')!r} privacyPolicyUrl={la.get('privacyPolicyUrl')!r}")
vers = get(f"/v1/apps/{aid}/appStoreVersions")
for v in vers.get("data", []):
    va = v["attributes"]
    out.append(f"Version {va.get('versionString')} ({va.get('platform')}): state {va.get('appStoreState') or va.get('appVersionState')}, copyright {va.get('copyright')!r}")
    locs = get(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")
    for l in locs.get("data", []):
        la = l["attributes"]
        out.append(f"  [{la['locale']}] description={'yes' if la.get('description') else 'no'} keywords={'yes' if la.get('keywords') else 'no'} promo={'yes' if la.get('promotionalText') else 'no'} supportUrl={la.get('supportUrl')!r}")
        sets = get(f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets")
        for s in sets.get("data", []):
            n = len(get(f"/v1/appScreenshotSets/{s['id']}/appScreenshots").get("data", []))
            out.append(f"    screenshots {s['attributes']['screenshotDisplayType']}: {n}")
    b = get(f"/v1/appStoreVersions/{v['id']}/build")
    out.append(f"  build attached: {(b.get('data') or {}).get('attributes', {}).get('version')}")
    rd = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")
    if rd.get("data"):
        ra = rd["data"]["attributes"]
        out.append(f"  review: demoAccountRequired={ra.get('demoAccountRequired')} demoUser={'set' if ra.get('demoAccountName') else 'empty'} contact={'set' if ra.get('contactEmail') else 'empty'} notes={'set' if ra.get('notes') else 'empty'}")
    else:
        out.append("  review details: empty")
builds = get("/v1/builds", **{"filter[app]": aid, "sort": "-uploadedDate", "limit": "6", "include": "preReleaseVersion"})
pre = {i["id"]: i["attributes"].get("version") for i in builds.get("included", [])}
for b in builds.get("data", []):
    ba = b["attributes"]
    pv = pre.get((b["relationships"]["preReleaseVersion"].get("data") or {}).get("id"))
    out.append(f"Build {pv} ({ba['version']}): uploaded {ba.get('uploadedDate')}, processing {ba.get('processingState')}, expired {ba.get('expired')}")
age = get(f"/v1/appInfos/{infos['data'][0]['id']}/ageRatingDeclaration") if infos.get("data") else {}
if age.get("data"):
    filled = {k: v for k, v in age["data"]["attributes"].items() if v not in (None, False, "NONE")}
    out.append(f"Age rating answers set (non-default): {filled}")
text = "\n".join(out)
print(text)
with open(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/null"), "a") as f:
    f.write("```\n" + text + "\n```\n")
