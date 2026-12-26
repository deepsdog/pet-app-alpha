#!/usr/bin/env python3
"""Sets Kumpaw to Free, available in Indonesia only (Pak D 2026-12-26). No submission."""
import json, os, re, time, urllib.request, urllib.error
import jwt

raw = os.environ["P8"].replace("\r", "")
m = re.search(r"-----BEGIN PRIVATE KEY-----(.*?)-----END PRIVATE KEY-----", raw, re.S)
body = re.sub(r"[^A-Za-z0-9+/=]", "", m.group(1) if m else raw)
pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(body[i:i+64] for i in range(0, len(body), 64)) + "\n-----END PRIVATE KEY-----\n"
tok = jwt.encode({"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 1200, "aud": "appstoreconnect-v1"},
                 pem, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def call(method, path, payload=None, ok404=False):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path,
                                 data=json.dumps(payload).encode() if payload else None, method=method,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    try:
        r = urllib.request.urlopen(req)
        return json.load(r) if r.status != 204 else {}
    except urllib.error.HTTPError as e:
        msg = e.read().decode()[:1500]
        if ok404 and e.code == 404:
            return None
        print(f"FAIL {method} {path} {e.code} {msg}")
        return None

aid = call("GET", "/v1/apps?filter[bundleId]=com.qodetech.kumpaw")["data"][0]["id"]
# 1. Price: free, base territory Indonesia.
pts = call("GET", f"/v1/apps/{aid}/appPricePoints?filter[territory]=IDN&limit=200")["data"]
free = next(p for p in pts if float(p["attributes"]["customerPrice"]) == 0)
r = call("POST", "/v1/appPriceSchedules", {
    "data": {"type": "appPriceSchedules", "relationships": {
        "app": {"data": {"type": "apps", "id": aid}},
        "baseTerritory": {"data": {"type": "territories", "id": "IDN"}},
        "manualPrices": {"data": [{"type": "appPrices", "id": "${p0}"}]}}},
    "included": [{"type": "appPrices", "id": "${p0}", "attributes": {"startDate": None},
                  "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free["id"]}}}}]})
print("price free:", "ok" if r is not None else "failed")
# 2. Availability: Indonesia only, not in new territories.
r = call("POST", "/v2/appAvailabilities", {
    "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": False},
             "relationships": {"app": {"data": {"type": "apps", "id": aid}},
                               "territoryAvailabilities": {"data": [{"type": "territoryAvailabilities", "id": "${idn}"}]}}},
    "included": [{"type": "territoryAvailabilities", "id": "${idn}", "attributes": {"available": True},
                  "relationships": {"territory": {"data": {"type": "territories", "id": "IDN"}}}}]})
if r is not None:
    print("availability: ok (Indonesia only)")
else:
    av = call("GET", f"/v1/apps/{aid}/appAvailabilityV2")
    if av:
        tid = av["data"]["id"]
        tas = call("GET", f"/v2/appAvailabilities/{tid}/territoryAvailabilities?limit=200&include=territory")["data"]
        on = []
        for t in tas:
            terr = t["relationships"]["territory"]["data"]["id"]
            want = terr == "IDN"
            if t["attributes"].get("available") != want:
                call("PATCH", f"/v1/territoryAvailabilities/{t['id']}",
                     {"data": {"type": "territoryAvailabilities", "id": t["id"], "attributes": {"available": want}}})
            if want: on.append(terr)
        print("availability patched; available:", on)
av = call("GET", f"/v1/apps/{aid}/appAvailabilityV2")
if av:
    tas = call("GET", f"/v2/appAvailabilities/{av['data']['id']}/territoryAvailabilities?limit=200&include=territory")["data"]
    print("now available in:", [t["relationships"]["territory"]["data"]["id"] for t in tas if t["attributes"].get("available")],
          "newTerritories:", av["data"]["attributes"].get("availableInNewTerritories"))
