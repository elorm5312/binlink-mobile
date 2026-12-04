"""Upload store screenshots made by store-screenshots.yml.

  store_upload.py play  <play-key.json> <dir-with-android-pngs>
  store_upload.py apple <dir-with-ios-pngs>          (ASC_* env vars)

Files named eco_0*.png go to BinLink Eco, col_0*.png to BinLink Collector, in name
order. Existing phone screenshots are replaced. Play: committed as a listing change
(shows in Publishing overview, nothing is sent for review). Apple: added to the
2.1.30 version that is being prepared.
"""
import glob, hashlib, json, os, sys, time, urllib.error, urllib.request
import jwt

APPS = {"eco": ("com.binlink.eco", "6821787840"), "col": ("com.binlink.collector", "6821788698")}


def req(method, url, token, body=None, ctype="application/json", raw=None):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    headers = {"Authorization": "Bearer " + token} if token else {}
    if data is not None:
        headers["Content-Type"] = ctype
    r = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        out = urllib.request.urlopen(r).read()
        return 200, (json.loads(out) if out and out[:1] in b"{[" else {})
    except urllib.error.HTTPError as e:
        txt = e.read()
        try:
            return e.code, json.loads(txt)
        except Exception:
            return e.code, {"raw": txt[:300].decode(errors="replace")}


def shots(folder, prefix):
    out, seen = [], set()
    for f in sorted(glob.glob(os.path.join(folder, prefix + "_0*.png"))):
        h = hashlib.md5(open(f, "rb").read()).hexdigest()
        if h not in seen:  # a skipped step can leave two identical images
            seen.add(h)
            out.append(f)
    return out


def play(keyfile, folder):
    sa = json.load(open(keyfile))
    now = int(time.time())
    a = jwt.encode({"iss": sa["client_email"], "scope": "https://www.googleapis.com/auth/androidpublisher",
                    "aud": "https://oauth2.googleapis.com/token", "iat": now, "exp": now + 3000},
                   sa["private_key"], algorithm="RS256")
    tok = json.load(urllib.request.urlopen(urllib.request.Request(
        "https://oauth2.googleapis.com/token",
        data=("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + a).encode())))["access_token"]
    B = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/"
    U = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/"
    ok = True
    for prefix, (pkg, _) in APPS.items():
        files = shots(folder, prefix)[:8]
        print("==", pkg, len(files), "screenshots")
        if len(files) < 2:
            print("  skip: Play needs at least 2"); ok = False; continue
        s, e = req("POST", B + pkg + "/edits", tok, {})
        if s != 200:
            print("  edit failed", s, e); ok = False; continue
        eid = e["id"]
        s, ls = req("GET", B + pkg + "/edits/" + eid + "/listings", tok)
        langs = [l["language"] for l in ls.get("listings", [])] or ["en-US"]
        for lang in langs:
            req("DELETE", B + pkg + "/edits/" + eid + "/listings/" + lang + "/phoneScreenshots", tok)
            for f in files:
                s, r = req("POST", U + pkg + "/edits/" + eid + "/listings/" + lang + "/phoneScreenshots?uploadType=media",
                           tok, ctype="image/png", raw=open(f, "rb").read())
                print("  %s %s %s" % (lang, os.path.basename(f), "ok" if s == 200 else "FAILED %s %s" % (s, r)))
                ok &= s == 200
        s, c = req("POST", B + pkg + "/edits/" + eid + ":commit", tok)
        print("  commit", s, "" if s == 200 else c)
        ok &= s == 200
    return ok


def apple(folder):
    now = int(time.time())
    tok = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                     os.environ["ASC_PRIVATE_KEY"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
    A = "https://api.appstoreconnect.apple.com/v1/"
    ok = True
    for prefix, (_, app_id) in APPS.items():
        files = shots(folder, prefix)[:10]
        print("== app", app_id, len(files), "screenshots")
        if not files:
            print("  skip: none"); ok = False; continue
        s, vs = req("GET", A + "apps/%s/appStoreVersions?filter[appStoreState]=PREPARE_FOR_SUBMISSION" % app_id, tok)
        if not vs.get("data"):
            print("  no version in Prepare for Submission", s, vs); ok = False; continue
        vid = vs["data"][0]["id"]
        s, locs = req("GET", A + "appStoreVersions/%s/appStoreVersionLocalizations" % vid, tok)
        for loc in locs["data"]:
            s, sets = req("GET", A + "appStoreVersionLocalizations/%s/appScreenshotSets" % loc["id"], tok)
            sset = next((x for x in sets.get("data", []) if x["attributes"]["screenshotDisplayType"] == "APP_IPHONE_67"), None)
            if not sset:
                s, r = req("POST", A + "appScreenshotSets", tok, {"data": {"type": "appScreenshotSets",
                           "attributes": {"screenshotDisplayType": "APP_IPHONE_67"},
                           "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})
                if s >= 300:
                    print("  set create failed", s, r); ok = False; continue
                sset = r["data"]
            s, old = req("GET", A + "appScreenshotSets/%s/appScreenshots" % sset["id"], tok)
            for o in old.get("data", []):
                req("DELETE", A + "appScreenshots/" + o["id"], tok)
            for f in files:
                data = open(f, "rb").read()
                s, r = req("POST", A + "appScreenshots", tok, {"data": {"type": "appScreenshots",
                           "attributes": {"fileName": os.path.basename(f), "fileSize": len(data)},
                           "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": sset["id"]}}}}})
                if s >= 300:
                    print("  %s reserve FAILED %s %s" % (os.path.basename(f), s, r)); ok = False; continue
                sid = r["data"]["id"]
                for op in r["data"]["attributes"]["uploadOperations"]:
                    part = data[op["offset"]:op["offset"] + op["length"]]
                    rq = urllib.request.Request(op["url"], data=part, method=op["method"],
                                                headers={h["name"]: h["value"] for h in op["requestHeaders"]})
                    urllib.request.urlopen(rq).read()
                s, r = req("PATCH", A + "appScreenshots/" + sid, tok, {"data": {"type": "appScreenshots", "id": sid,
                           "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
                print("  %s %s %s" % (loc["attributes"]["locale"], os.path.basename(f), "ok" if s < 300 else "FAILED %s %s" % (s, r)))
                ok &= s < 300
    return ok


if __name__ == "__main__":
    good = play(sys.argv[2], sys.argv[3]) if sys.argv[1] == "play" else apple(sys.argv[2])
    sys.exit(0 if good else 1)
