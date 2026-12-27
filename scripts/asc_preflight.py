#!/usr/bin/env python3
"""Read-only check of what App Review needs on version 1.0.0. Prints no
credentials or contact details, and never submits."""
import json, os, re, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def get(url, headers=None):
    if url.startswith("/"): url, headers = "https://api.appstoreconnect.apple.com" + url, {"Authorization": "Bearer " + tok}
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, headers=headers or {"User-Agent": "Mozilla/5.0"}), timeout=30)
        t = r.read().decode("utf-8", "replace")
        try: return json.loads(t)
        except ValueError: return {"text": t}
    except urllib.error.HTTPError as e:
        return {"error": e.code, "body": e.read().decode()[:300]}

aid = get("/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]["id"]
v = [x for x in get(f"/v1/apps/{aid}/appStoreVersions")["data"] if x["attributes"]["platform"] == "IOS"][0]
print("version:", {k: v["attributes"].get(k) for k in ("versionString", "appStoreState", "releaseType", "earliestReleaseDate", "copyright")})
b = get(f"/v1/appStoreVersions/{v['id']}/build")["data"]["attributes"]
print("build:", {k: b.get(k) for k in ("version", "processingState", "expired", "usesNonExemptEncryption", "minOsVersion")})
p = get(f"/v1/apps/{aid}/appPriceSchedule?include=manualPrices,baseTerritory")
print("price schedule:", p.get("error") or [i["type"] for i in p.get("included", [])])
d = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")["data"]["attributes"]
print("review detail filled:", {k: bool(x) for k, x in d.items()})
print("review contact is goodsamaritanscompany:", (d.get("contactEmail") or "").startswith("goodsamaritanscompany@"))
s = get(f"/v1/reviewSubmissions?filter[app]={aid}")
print("review submissions:", s.get("error") or [x["attributes"].get("state") for x in s["data"]])
for l in get(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]:
    a = l["attributes"]; print(a["locale"], {k: len(a.get(k) or "") for k in ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl")})
for u in ("version.json", "support.html", "support-en.html", "legal/privacy.html", "legal/en/privacy.html", "legal/delete-account.html"):
    t = get("https://kumpaw.pages.dev/" + u)
    txt = t.get("text") or json.dumps(t)
    print(u, t.get("error") or (re.findall(r"<title>(.*?)</title>", txt) or txt[:120]), re.findall(r"Vers(?:i|ion) [0-9.]+[0-9]", txt)[:1], "contacts:", sorted(set(re.findall(r"mailto:([^\"?]+)", txt))))
cfg = json.load(open("config/connected.json"))
e = get(cfg["SUPABASE_URL"] + "/auth/v1/settings", {"apikey": cfg["SUPABASE_KEY"]})
print("sign-in providers on:", [k for k, x in e.get("external", {}).items() if x is True], "signup disabled:", e.get("disable_signup"), "autoconfirm:", e.get("mailer_autoconfirm"))
print("beta groups:", [(g["attributes"]["name"], "internal" if g["attributes"].get("isInternalGroup") else "external", len(get(f"/v1/betaGroups/{g['id']}/betaTesters?limit=200").get("data", []))) for g in get(f"/v1/apps/{aid}/betaGroups").get("data", [])])
bid = get(f"/v1/appStoreVersions/{v['id']}/build")["data"]["id"]
print("2003 beta state:", get(f"/v1/builds/{bid}/buildBetaDetail")["data"]["attributes"])
