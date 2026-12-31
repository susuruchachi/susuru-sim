// Susuru Sim: モデルのファイルを Backblaze B2 に置くための受付 (Supabase Edge Function、名前は model-store)。
// B2 の鍵は Supabase の Secrets (B2_KEY_ID / B2_APP_KEY) だけに置き、アプリには渡さない。
// アプリに渡すのは「このファイルを 1 時間だけ読める / 送れる」URL だけ。消す機能は持たない。
// 使えるのは OWNERS の人だけ (ほかのアカウントは 403 = アプリは今までどおり Supabase Storage を使う)。
//   GET  ?op=list            -> {files: [{name, size}]}
//   GET  ?op=get&name=...    -> {url}
//   POST ?op=put&name=...    -> {url}
// 設定のしかたは supabase/README.md

// 使ってよいユーザー ID の SHA-256 (公開のリポジトリなので ID そのものは書かない)
const OWNERS = ["0ecd00f78a0851dba6816b22b1fe0c97593c24acbc2e92aee715cac41e39d8f2"];
const NAME = /^[0-9a-f]{64}\.[a-z0-9]{1,8}(\.zst(\.p\d{1,3}|\.parts)?)?$/;
const EXPIRES = 3600;
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
// Web 版のブラウザから B2 へ直接送り受けするための許可
const BUCKET_CORS = [{
  corsRuleName: "susuru-app",
  allowedOrigins: ["*"],
  allowedOperations: ["s3_get", "s3_head", "s3_put"],
  allowedHeaders: ["*"],
  exposeHeaders: ["etag"],
  maxAgeSeconds: 3600,
}];

class Fail extends Error {
  status;
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const enc = new TextEncoder();
const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const sha256 = async (s) => hex(await crypto.subtle.digest("SHA-256", enc.encode(s)));
async function hmac(key, s) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(s)));
}
const uri = (s) => encodeURIComponent(s).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());

/** AWS 署名 V4 の期限つき URL (B2 の S3 互換 API で使える) */
export async function presign(method, origin, region, path, keyId, secret, expires, now = new Date()) {
  const t = now.toISOString().replace(/[-:]|\.\d+/g, "");
  const scope = `${t.slice(0, 8)}/${region}/s3/aws4_request`;
  const q = [["X-Amz-Algorithm", "AWS4-HMAC-SHA256"], ["X-Amz-Credential", `${keyId}/${scope}`], ["X-Amz-Date", t],
    ["X-Amz-Expires", String(expires)], ["X-Amz-SignedHeaders", "host"]].map(([k, v]) => `${k}=${uri(v)}`).join("&");
  const p = path.split("/").map(uri).join("/");
  const canon = [method, p, q, `host:${new URL(origin).host}`, "", "host", "UNSIGNED-PAYLOAD"].join("\n");
  let k = enc.encode("AWS4" + secret);
  for (const s of [t.slice(0, 8), region, "s3", "aws4_request"]) k = await hmac(k, s);
  const sig = hex(await hmac(k, ["AWS4-HMAC-SHA256", t, scope, await sha256(canon)].join("\n")));
  return `${origin}${p}?${q}&X-Amz-Signature=${sig}`;
}

let b2 = null; // {api, token, s3, account, bucket, bucketId, keyId, key, until}

async function call(base, token, name, body) {
  const r = await fetch(`${base}/b2api/v3/${name}`, {
    method: "POST", headers: { Authorization: token }, body: JSON.stringify(body),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Fail(502, `B2 ${name}: ${j.code ?? r.status} ${j.message ?? ""}`);
  return j;
}

async function connect() {
  if (b2 && b2.until > Date.now()) return b2;
  const keyId = (Deno.env.get("B2_KEY_ID") ?? "").trim();
  const key = (Deno.env.get("B2_APP_KEY") ?? "").trim();
  if (!keyId || !key) throw new Fail(404, "B2_KEY_ID / B2_APP_KEY が Secrets にありません");
  const root = Deno.env.get("B2_API") ?? "https://api.backblazeb2.com";
  const r = await fetch(`${root}/b2api/v3/b2_authorize_account`, { headers: { Authorization: "Basic " + btoa(`${keyId}:${key}`) } });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Fail(502, `B2 の鍵が通りません: ${j.code ?? r.status}`);
  const s = j.apiInfo.storageApi;
  const c = { api: s.apiUrl, token: j.authorizationToken, s3: s.s3ApiUrl, account: j.accountId, keyId, key,
    bucket: s.bucketName, bucketId: s.bucketId, until: Date.now() + 6 * 3600e3 };
  // バケットを決めた鍵ならそれを、そうでなければ専用の非公開バケットを使う (無ければ作る)
  if (!c.bucket) c.bucket = "susuru-models-" + (await sha256("susuru" + c.account)).slice(0, 16);
  let b = (await call(c.api, c.token, "b2_list_buckets", { accountId: c.account, bucketName: c.bucket })).buckets[0];
  if (!b) {
    b = await call(c.api, c.token, "b2_create_bucket", { accountId: c.account, bucketName: c.bucket, bucketType: "allPrivate",
      // 同じ名前で送り直したときの古い方を残さない (容量を二重に使わない)
      lifecycleRules: [{ fileNamePrefix: "", daysFromHidingToDeleting: 1, daysFromUploadingToHiding: null }] });
  }
  if (!(b.corsRules ?? []).length) {
    // 権限が無くても Web 版以外は使えるので、失敗しても続ける
    await call(c.api, c.token, "b2_update_bucket", { accountId: c.account, bucketId: b.bucketId, corsRules: BUCKET_CORS })
      .catch((e) => console.warn(e.message));
  }
  if (b.bucketType !== "allPrivate") throw new Fail(502, "バケットが非公開になっていません");
  c.bucketId = b.bucketId;
  return b2 = c;
}

async function owner(req) {
  const auth = req.headers.get("Authorization") ?? "";
  const r = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: { Authorization: auth, apikey: req.headers.get("apikey") ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "" },
  });
  const id = r.ok ? (await r.json()).id : null;
  if (!id) throw new Fail(401, "ログインが必要です");
  if (!OWNERS.includes(await sha256(id))) throw new Fail(403, "このアカウントでは使えません");
  return id;
}

export async function handle(req) {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const q = new URL(req.url).searchParams;
    const op = q.get("op");
    const uid = await owner(req);
    if (op === "list") {
      const c = await connect();
      const files = [];
      let start = null;
      do {
        const r = await call(c.api, c.token, "b2_list_file_names",
          { bucketId: c.bucketId, prefix: uid + "/", maxFileCount: 1000, startFileName: start });
        for (const f of r.files) files.push({ name: f.fileName.slice(uid.length + 1), size: f.contentLength });
        start = r.nextFileName;
      } while (start);
      return Response.json({ files }, { headers: CORS });
    }
    if (!(op === "get" && req.method === "GET") && !(op === "put" && req.method === "POST")) throw new Fail(400, "op が違います");
    const name = q.get("name") ?? "";
    if (!NAME.test(name)) throw new Fail(400, "名前が違います");
    const c = await connect();
    const region = new URL(c.s3).hostname.split(".")[1];
    const url = await presign(op === "put" ? "PUT" : "GET", c.s3, region, `/${c.bucket}/${uid}/${name}`, c.keyId, c.key, EXPIRES);
    return Response.json({ url }, { headers: CORS });
  } catch (e) {
    if (!(e instanceof Fail)) console.error(e);
    else if (e.status >= 500) b2 = null;
    return Response.json({ message: e instanceof Fail ? e.message : "内部のエラー" }, { status: e.status ?? 500, headers: CORS });
  }
}

Deno.serve(handle);
