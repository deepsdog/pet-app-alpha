#!/usr/bin/env python3
"""Sets Kumpaw's App Store age rating answers (no submission): no mature
content; user-generated content and chat yes; no ads, web access, parental
controls or age assurance. Prints the declaration before and after."""
import json, os, re, sys, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def call(method, path, payload=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path,
                                 data=json.dumps(payload).encode() if payload else None, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        return json.load(urllib.request.urlopen(req))
    except urllib.error.HTTPError as e:
        print("FAIL", method, path, e.code, e.read().decode()[:1500])
        return None

ENUM_NONE = ["alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
             "medicalOrTreatmentInformation", "profanityOrCrudeHumor", "sexualContentGraphicAndNudity",
             "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes",
             "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic"]
BOOL = {"gambling": False, "unrestrictedWebAccess": False, "lootBox": False, "healthOrWellnessTopics": False,
        "messagingAndChat": True, "userGeneratedContent": True, "advertising": False,
        "parentalControls": False, "ageAssurance": False, "seventeenPlus": False}

app = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]
info = call("GET", f"/v1/apps/{app['id']}/appInfos")["data"][0]
decl = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]
before = decl["attributes"]
print("before:", json.dumps(before, sort_keys=True))
attrs = {}
for k in before:
    if k in ENUM_NONE: attrs[k] = "NONE"
    elif k in BOOL: attrs[k] = BOOL[k]
unknown = sorted(set(before) - set(attrs))
print("not set (unknown keys):", unknown)
r = call("PATCH", f"/v1/ageRatingDeclarations/{decl['id']}",
         {"data": {"type": "ageRatingDeclarations", "id": decl["id"], "attributes": attrs}})
if r:
    print("after:", json.dumps(r["data"]["attributes"], sort_keys=True))
    info2 = call("GET", f"/v1/appInfos/{info['id']}")
    if info2:
        a = info2["data"]["attributes"]
        print("rating:", {k: v for k, v in a.items() if "ge" in k.lower() or "rating" in k.lower()})
else:
    sys.exit(1)
