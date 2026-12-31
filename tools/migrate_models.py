#!/usr/bin/env python3
"""Supabase Storage のモデルを Backblaze B2 に写し、読み戻して同じか確かめる。元のファイルは消さない。
環境変数 SUSURU_EMAIL / SUSURU_PASSWORD でログインする。何度動かしてもよい (B2 にあるものは飛ばす。--verify なら読み比べる)。
  python3 tools/migrate_models.py [--limit=N] [--part=0/4] [--verify] [--list]   (--list は両方の一覧を比べるだけ)
Supabase の Cached Egress (月 5 GB) を使わないよう、CDN のキャッシュに当たらない読み方をし、当たったら止まる。
"""
import hashlib, json, os, pathlib, re, sys, time, urllib.error, urllib.parse, urllib.request

SRC = (pathlib.Path(__file__).parent.parent / "sim/net/supabase_client.gd").read_text()
URL = re.search(r'BUILTIN_URL := "(.*?)"', SRC)[1]
KEY = re.search(r'BUILTIN_KEY := "(.*?)"', SRC)[1]
token = KEY
cache = ""


def http(method, url, body=None, auth=True):
    global cache
    h = {"Content-Type": "application/octet-stream" if isinstance(body, bytes) else "application/json"}
    if auth:
        h |= {"apikey": KEY, "Authorization": "Bearer " + token}
    data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
    for i in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, data, h, method=method), timeout=600) as r:
                cache = r.headers.get("cf-cache-status", "")
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code < 500 or i == 3:
                sys.exit(f"{method} {url.split('?')[0].split('/')[2]}: {e.code} {e.read()[:300]}")
        except OSError as e:
            if i == 3:
                sys.exit(f"{method}: {e}")
        time.sleep(2 ** i)


def store(method, op, name=""):
    q = urllib.parse.urlencode({"op": op, "name": name})
    return json.loads(http(method, f"{URL}/functions/v1/model-store?{q}", b"" if method == "POST" else None))


def main():
    global token
    limit = next((int(a[8:]) for a in sys.argv if a.startswith("--limit=")), 10 ** 9)
    s = json.loads(http("POST", URL + "/auth/v1/token?grant_type=password",
        {"email": os.environ["SUSURU_EMAIL"], "password": os.environ["SUSURU_PASSWORD"]}))
    token, uid = s["access_token"], s["user"]["id"]
    old, page = {}, None
    while page is None or len(page) == 1000:
        page = json.loads(http("POST", URL + "/storage/v1/object/list/models", {"prefix": uid, "limit": 1000, "offset": len(old)}))
        old |= {o["name"]: o["metadata"]["size"] for o in page}
    new = {f["name"]: f["size"] for f in store("GET", "list")["files"]}
    todo = [n for n in old if new.get(n) != old[n]]
    print(f"Storage {len(old)} 個 {sum(old.values()) / 1e6:.0f} MB / B2 {len(new)} 個 {sum(new.values()) / 1e6:.0f} MB / まだ {len(todo)} 個", flush=True)
    if "--list" in sys.argv:
        return
    ok = 0
    names = old if "--verify" in sys.argv else todo
    # --part=i/n: 同時に n 本動かすときの i 番目の受け持ち
    i, n = next((map(int, a[7:].split("/")) for a in sys.argv if a.startswith("--part=")), (0, 1))
    names = [k for k in names if int(k[:8], 16) % n == i]
    # 目次 (.parts) は中身がそろってから
    for n in sorted(names, key=lambda n: (n.endswith(".parts"), n))[:limit]:
        # 毎回ちがう署名つき URL はキャッシュに当たらない (ふつうの読み方は 2 回目から HIT になる)
        sig = json.loads(http("POST", f"{URL}/storage/v1/object/sign/models/{uid}/{n}", {"expiresIn": 600 + time.time_ns() % 1000}))
        a = http("GET", URL + "/storage/v1" + sig["signedURL"], auth=False)
        hit = cache
        if n in todo:
            http("PUT", store("POST", "put", n)["url"], a, auth=False)
        b = http("GET", store("GET", "get", n)["url"], auth=False)
        if hashlib.sha256(a).digest() != hashlib.sha256(b).digest():
            sys.exit(f"{n}: B2 の中身が違います")
        ok += 1
        print(f"{ok} {n[:12]}… {len(a) / 1e6:.1f} MB 一致 (CDN: {hit or "-"})", flush=True)
        if hit == "HIT":
            sys.exit("CDN のキャッシュから届いた (Cached Egress に数えられる) ので止めます")
    print(f"{ok} / {len(names)} 個を確かめました")


main()
