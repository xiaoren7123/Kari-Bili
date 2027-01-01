/**
 * 咔哩喵哩自建 API（Cloudflare Worker 免费版即可运行）
 *
 * 部署方式（控制台）：
 * 1. 登录 https://dash.cloudflare.com/ → Workers & Pages → Create → Start with Hello World
 * 2. 点 Edit code，把本文件全部内容粘贴进去，Deploy
 * 3. 得到一个 https://xxx.workers.dev 地址，把它填到客户端 CodeExt.swift 里的 baseURL
 *
 * 可选（推荐）：
 * 在 Cloudflare 控制台创建一个 KV 命名空间，并在 Worker 的 Settings → Bindings 中绑定为
 * 变量名 KARIBILI_KV。绑定后反馈、崩溃反馈、启动统计、APNs Token 会写入 KV；也可以直接
 * 在 KV 里添加下列键来热更新内容（不需要改代码重新部署）：
 *   config:notice         首页公告
 *   config:noticeDetail   公告详情（留空时 App 会回退显示首页公告）
 *   config:latestVersion  最新版本号，例如 1.0.0
 *   config:latestBuild    最新构建号，例如 1351
 *   config:releaseNote    更新说明
 *   config:suggestions    推荐视频 BV 列表，用 | 分隔，例如 BV1xx|BV1yy
 * 没有绑定 KV 时接口仍会正常返回，反馈/统计/APNs 只会打印到 Worker 日志。
 */

const CONFIG = {
  notice: "欢迎使用咔哩喵哩自建服务",
  noticeDetail: "",
  latestVersion: "1.0.0",
  latestBuild: "1351",
  releaseNote: "当前已是最新版本。",
  suggestions: "BV1GJ411x7h7",
  ipaUrl: "",
  manifestUrl: ""
};

const MAX_BODY_BYTES = 256 * 1024;
const FEEDBACK_TTL_SECONDS = 180 * 24 * 60 * 60;

// 皮肤资源：优先读 R2 绑定 KARIBILI_ASSETS，未命中时回退到公开的 B 站装扮存档仓库。
const SKIN_PATH_PREFIX = "/karibili/res/skin/";
const SKIN_GITHUB_BASE = "https://raw.githubusercontent.com/KimmyXYC/bilibili-skin/main/";
const SKIN_ALIASES = {
  "2233魔法学院/魔法学院.zip": "2233魔法学院/魔法学院_package.zip",
  "2021拜年祭/2021拜年祭_package.zip": "2021拜年祭-镜像/2021拜年祭-镜像_package.zip"
};

function textHeaders() {
  return {
    "content-type": "text/plain; charset=utf-8",
    "cache-control": "no-store"
  };
}

function jsonHeaders() {
  return {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store"
  };
}

// 原 Darock API 的文本接口返回的是 JSON 字符串字面量（带引号），
// App 里的 apiFixed() 会把它还原成普通字符串。
function quoted(text, status = 200) {
  return new Response(JSON.stringify(String(text ?? "")), {
    status,
    headers: textHeaders()
  });
}

function rawText(text, status = 200) {
  return new Response(String(text), {
    status,
    headers: textHeaders()
  });
}

function jsonError(reason, status) {
  return new Response(JSON.stringify({ error: true, reason }), {
    status,
    headers: jsonHeaders()
  });
}

async function getConfig(env, key) {
  const kv = env && env.KARIBILI_KV;
  if (kv) {
    try {
      const value = await kv.get(`config:${key}`);
      if (value !== null) return value;
    } catch (err) {
      console.error("读取 KV 配置失败", key, err);
    }
  }
  return CONFIG[key] ?? "";
}

function decodeBase64Path(value) {
  if (!value) return "";
  let normalized = value;
  try {
    normalized = decodeURIComponent(value);
  } catch (_) {
    // 保留原值
  }
  normalized = normalized.replace(/-/g, "+").replace(/_/g, "/");
  const remainder = normalized.length % 4;
  if (remainder) normalized += "=".repeat(4 - remainder);
  try {
    const binary = atob(normalized);
    const bytes = Uint8Array.from(binary, c => c.charCodeAt(0));
    return new TextDecoder().decode(bytes);
  } catch (_) {
    return value;
  }
}

function makeFeedbackId() {
  const date = new Date().toISOString().slice(0, 10).replace(/-/g, "");
  const random = Array.from(crypto.getRandomValues(new Uint8Array(3)))
    .map(b => b.toString(16).padStart(2, "0"))
    .join("")
    .toUpperCase();
  return `FB-${date}-${random}`;
}

async function readCrashContent(request, rawParam, contentType) {
  if (request.method === "POST" && contentType.includes("multipart/form-data")) {
    const form = await request.formData();
    const file = form.get("file");
    if (file && typeof file === "object" && "text" in file) {
      return await file.text();
    }
    const fields = [];
    for (const [key, value] of form.entries()) {
      if (typeof value === "string") fields.push(`${key}: ${value}`);
    }
    return fields.join("\n");
  }
  if (request.method === "POST") {
    const body = await request.text();
    if (body) return body;
  }
  return decodeBase64Path(rawParam);
}

async function handleFeedback(request, env, rawPath, isCrash) {
  const prefix = isCrash ? "/bili/crashfeedback/" : "/bili/feedback/";
  const rawParam = rawPath.startsWith(prefix) ? rawPath.slice(prefix.length) : "";
  const declaredLength = Number(request.headers.get("content-length") || 0);
  if (declaredLength > MAX_BODY_BYTES) {
    return jsonError("Payload too large", 413);
  }

  if (request.method !== "GET" && request.method !== "POST") {
    return jsonError("Method Not Allowed", 405);
  }

  const contentType = (request.headers.get("content-type") || "").toLowerCase();
  const decodedPath = decodeBase64Path(rawParam);
  let content = "";
  if (isCrash) {
    content = await readCrashContent(request, rawParam, contentType);
  } else if (request.method === "POST") {
    content = await request.text();
    if (!content) content = decodedPath;
  } else {
    content = decodedPath;
  }

  if (!content || !content.trim()) {
    return jsonError("Empty feedback", 400);
  }
  if (content.length > MAX_BODY_BYTES) {
    return jsonError("Payload too large", 413);
  }

  const id = makeFeedbackId();
  const record = {
    id,
    type: isCrash ? "crash" : "feedback",
    receivedAt: new Date().toISOString(),
    subject: isCrash ? decodedPath : undefined,
    content,
    userAgent: request.headers.get("user-agent") || "",
    country: request.cf && request.cf.country ? request.cf.country : ""
  };

  const kv = env && env.KARIBILI_KV;
  if (kv) {
    try {
      await kv.put(`${isCrash ? "crash" : "feedback"}:${id}`, JSON.stringify(record), {
        expirationTtl: FEEDBACK_TTL_SECONDS
      });
    } catch (err) {
      console.error("写入 KV 反馈失败", id, err);
      return jsonError("Failed to save feedback", 500);
    }
  } else {
    console.log("未绑定 KARIBILI_KV，反馈仅记录到日志", JSON.stringify(record));
  }

  // 客户端会把这里返回的文本直接当作反馈编号显示，所以不要加 JSON 引号。
  return rawText(id);
}

async function handleStartupStat(env, metric) {
  const kv = env && env.KARIBILI_KV;
  if (kv) {
    try {
      const key = `stats:${metric}`;
      const oldValue = await kv.get(key);
      const next = (parseInt(oldValue || "0", 10) || 0) + 1;
      await kv.put(key, String(next));
    } catch (err) {
      console.error("写入统计失败", metric, err);
    }
  } else {
    console.log("启动统计", metric, new Date().toISOString());
  }
  return quoted("Success");
}

async function handleApnsToken(env, app, type, token, request) {
  if (!/^[0-9a-fA-F]{64}$/.test(token)) {
    return jsonError("Invalid hexadecimal APNs token", 400);
  }
  const kv = env && env.KARIBILI_KV;
  const record = {
    app,
    type,
    token,
    registeredAt: new Date().toISOString(),
    userAgent: request.headers.get("user-agent") || ""
  };
  if (kv) {
    try {
      await kv.put(`apns:${app}:${token}`, JSON.stringify(record));
    } catch (err) {
      console.error("写入 APNs Token 失败", err);
    }
  } else {
    console.log("未绑定 KARIBILI_KV，APNs Token 仅记录到日志", JSON.stringify(record));
  }
  return quoted("Success");
}

function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g, ch => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;"
  }[ch]));
}

function sanitizeHttpsUrl(value) {
  const trimmed = String(value || "").trim();
  return /^https:\/\//i.test(trimmed) ? trimmed : "";
}

function decodePathSegments(raw) {
  return raw.split("/").map(segment => {
    try {
      return decodeURIComponent(segment);
    } catch (_) {
      return segment;
    }
  }).join("/");
}

function encodePathSegments(path) {
  return path.split("/").map(segment => encodeURIComponent(segment)).join("/");
}

function geetestHtml() {
  return `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<title>安全验证</title>
<style>
  html, body { margin: 0; padding: 0; background: #111; color: #fff; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; }
  body { padding: 12px 8px; box-sizing: border-box; }
  #tip { font-size: 15px; text-align: center; margin: 12px 0; }
  #captcha { display: flex; justify-content: center; }
  #go { display: none; width: 100%; margin-top: 14px; padding: 10px 12px; border: 0; border-radius: 8px; background: #fb7299; color: #fff; font-size: 15px; font-weight: 600; }
</style>
</head>
<body>
<div id="tip">正在加载验证…</div>
<div id="captcha"></div>
<button id="go" type="button">完成验证</button>
<script src="https://static.geetest.com/static/tools/gt.js"></script>
<script>
(function () {
  var params = new URLSearchParams(window.location.search);
  var gt = params.get("gt") || "";
  var challenge = params.get("challenge") || "";
  var scheme = params.get("scheme") || "drkbili";
  if (!/^[a-z][a-z0-9+.-]*$/i.test(scheme)) scheme = "drkbili";
  var tip = document.getElementById("tip");
  var go = document.getElementById("go");
  if (!gt || !challenge) { tip.textContent = "缺少验证参数，请返回重试"; return; }
  if (typeof initGeetest !== "function") { tip.textContent = "验证组件加载失败，请检查网络后重试"; return; }
  function finish(captchaObj) {
    var result = captchaObj.getValidate();
    if (!result) { tip.style.display = "block"; tip.textContent = "请先完成验证"; return; }
    window.location.href = scheme + "://logincap?" + result.geetest_validate + "&" + result.geetest_seccode;
  }
  var width = Math.max(260, Math.min((window.innerWidth || 320) - 16, 320));
  initGeetest({
    gt: gt,
    challenge: challenge,
    offline: false,
    new_captcha: true,
    product: "float",
    width: width + "px",
    https: true
  }, function (captchaObj) {
    captchaObj.appendTo("#captcha");
    captchaObj.onReady(function () { tip.style.display = "none"; go.style.display = "block"; });
    captchaObj.onSuccess(function () { finish(captchaObj); });
    captchaObj.onError(function () { tip.style.display = "block"; tip.textContent = "验证失败，请刷新重试"; });
    go.addEventListener("click", function () { finish(captchaObj); });
  });
})();
</script>
</body>
</html>`;
}

async function handleGeetestPage() {
  return new Response(geetestHtml(), {
    status: 200,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      "referrer-policy": "no-referrer"
    }
  });
}

async function handleInstallPage(env) {
  const [version, build, note, ipaUrlRaw, manifestUrlRaw] = await Promise.all([
    getConfig(env, "latestVersion"),
    getConfig(env, "latestBuild"),
    getConfig(env, "releaseNote"),
    getConfig(env, "ipaUrl"),
    getConfig(env, "manifestUrl")
  ]);
  const ipaUrl = sanitizeHttpsUrl(ipaUrlRaw);
  const manifestUrl = sanitizeHttpsUrl(manifestUrlRaw);
  const versionText = `${escapeHtml(version.trim() || CONFIG.latestVersion)} (${escapeHtml(build.trim() || CONFIG.latestBuild)})`;
  const noteHtml = escapeHtml(note).replace(/\n/g, "<br>");

  let actions = "";
  if (manifestUrl) {
    const manifest = encodeURIComponent(manifestUrl);
    actions += `<a class="btn primary" href="itms-services://?action=download-manifest&amp;url=${manifest}">在线安装</a>`;
  }
  if (ipaUrl) {
    actions += `<a class="btn${manifestUrl ? "" : " primary"}" href="${escapeHtml(ipaUrl)}">下载安装包</a>`;
  }
  if (!actions) {
    actions = `<p class="hint">站长还没有配置安装包地址。请在 Cloudflare 的 KV 中添加 <code>config:ipaUrl</code>（IPA 下载直链）或 <code>config:manifestUrl</code>（OTA 安装清单地址）。</p>`;
  }

  const html = `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<title>安装咔哩喵哩</title>
<style>
  html, body { margin: 0; padding: 0; background: #111; color: #fff; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; }
  body { padding: 16px 12px; box-sizing: border-box; }
  h1 { font-size: 20px; margin: 0 0 6px; }
  .ver { color: #fb7299; font-size: 14px; margin: 0 0 12px; }
  .note { font-size: 13px; line-height: 1.5; color: #ddd; margin: 0 0 14px; }
  .btn { display: block; box-sizing: border-box; width: 100%; margin-top: 10px; padding: 11px 12px; border-radius: 9px; background: #2c2c2e; color: #fff; text-align: center; text-decoration: none; font-size: 15px; font-weight: 600; }
  .btn.primary { background: #fb7299; }
  .btn.secondary { background: #2c2c2e; color: #ddd; font-weight: 500; }
  .hint { font-size: 13px; line-height: 1.5; color: #bbb; }
  code { color: #fb7299; }
</style>
</head>
<body>
<h1>咔哩喵哩</h1>
<p class="ver">v${versionText}</p>
<p class="note">${noteHtml}</p>
${actions}
<a class="btn secondary" href="mlhd://close">返回咔哩喵哩</a>
</body>
</html>`;

  return new Response(html, {
    status: 200,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      "referrer-policy": "no-referrer"
    }
  });
}

async function handleSkinRequest(request, env, ctx, rawRelPath) {
  const relPath = decodePathSegments(rawRelPath);
  if (!relPath || relPath.split("/").some(segment => !segment || segment === "." || segment === "..")) {
    return jsonError("Invalid skin path", 400);
  }

  // 1. 优先读自建 R2 存储（可选绑定 KARIBILI_ASSETS）。
  const bucket = env && env.KARIBILI_ASSETS;
  if (bucket) {
    try {
      const object = await bucket.get(`${SKIN_PATH_PREFIX.slice(1)}${relPath}`);
      if (object) {
        const headers = {
          "content-type": (object.httpMetadata && object.httpMetadata.contentType) || "application/zip",
          "cache-control": "public, max-age=86400"
        };
        if (object.httpEtag) headers.etag = object.httpEtag;
        return new Response(object.body, { status: 200, headers });
      }
    } catch (err) {
      console.error("读取 R2 皮肤失败", relPath, err);
    }
  }

  // 2. 回退到公开的 B 站装扮存档仓库，并利用 Cloudflare 边缘缓存。
  const cache = (typeof caches !== "undefined" && caches && caches.default) ? caches.default : null;
  const cacheKey = new Request(`https://karibili-skin-cache.example/${encodePathSegments(relPath)}`, { method: "GET" });
  if (cache) {
    try {
      const hit = await cache.match(cacheKey);
      if (hit) return hit;
    } catch (err) {
      console.error("读取皮肤缓存失败", relPath, err);
    }
  }

  const candidates = [];
  if (SKIN_ALIASES[relPath]) candidates.push(SKIN_ALIASES[relPath]);
  candidates.push(relPath);

  for (const candidate of candidates) {
    const upstreamUrl = SKIN_GITHUB_BASE + encodePathSegments(candidate);
    let upstream;
    try {
      upstream = await fetch(upstreamUrl, {
        headers: { "User-Agent": "KariBili-Skin-Proxy" },
        redirect: "follow"
      });
    } catch (err) {
      console.error("拉取皮肤失败", candidate, err);
      continue;
    }
    if (!upstream.ok) continue;

    const headers = {
      "content-type": upstream.headers.get("content-type") || "application/zip",
      "cache-control": "public, max-age=86400",
      "x-skin-source": "github-archive"
    };
    const response = new Response(upstream.body, { status: 200, headers });
    if (cache) {
      try {
        const put = cache.put(cacheKey, response.clone());
        if (ctx && typeof ctx.waitUntil === "function") ctx.waitUntil(put);
        else await put;
      } catch (err) {
        console.error("写入皮肤缓存失败", relPath, err);
      }
    }
    return response;
  }

  return jsonError("Skin not found in archive", 404);
}

const ADMIN_SESSION_TTL_SECONDS = 7 * 24 * 60 * 60;
const ADMIN_STATUSES = ["pending", "in_progress", "resolved", "wontfix"];
const CONFIG_KEYS = ["notice", "noticeDetail", "latestVersion", "latestBuild", "releaseNote", "suggestions", "ipaUrl", "manifestUrl"];

// 管理台页面源码保存在 cloudflare-worker/admin.html，构建时内嵌到这里，
// 这样在 Cloudflare 控制台只需要粘贴 worker.js 一个文件即可部署。
const ADMIN_HTML = "<!DOCTYPE html>\n<html lang=\"zh-CN\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\">\n<title>咔哩喵哩 · 管理台</title>\n<style>\n  :root {\n    --bg: #0f0e13;\n    --panel: #19171f;\n    --panel-2: #211e2a;\n    --line: #302b3b;\n    --text: #f5f2f8;\n    --muted: #9b94a8;\n    --pink: #fb7299;\n    --pink-soft: rgba(251, 114, 153, .14);\n    --green: #4ade80;\n    --orange: #fbbf24;\n    --red: #f87171;\n    --blue: #60a5fa;\n    --radius: 16px;\n  }\n  * { box-sizing: border-box; }\n  html, body { margin: 0; padding: 0; min-height: 100%; }\n  body {\n    background: radial-gradient(1000px 520px at 15% -10%, rgba(251,114,153,.16), transparent 60%), var(--bg);\n    color: var(--text);\n    font-family: -apple-system, BlinkMacSystemFont, \"SF Pro Text\", \"PingFang SC\", \"Microsoft YaHei\", sans-serif;\n    -webkit-font-smoothing: antialiased;\n  }\n  button, input, textarea, select { font: inherit; }\n  button { cursor: pointer; }\n  [hidden] { display: none !important; }\n  .muted { color: var(--muted); }\n  .small { font-size: 12px; }\n  .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }\n\n  /* 登录 */\n  .login-wrap {\n    min-height: 100vh;\n    display: flex;\n    align-items: center;\n    justify-content: center;\n    padding: 24px 16px;\n  }\n  .login-card {\n    width: 100%;\n    max-width: 380px;\n    background: linear-gradient(180deg, rgba(33,30,42,.96), rgba(25,23,31,.96));\n    border: 1px solid var(--line);\n    border-radius: 22px;\n    padding: 28px 24px 24px;\n    box-shadow: 0 24px 80px rgba(0,0,0,.45);\n  }\n  .brand-mark {\n    width: 46px; height: 46px; border-radius: 14px;\n    display: inline-flex; align-items: center; justify-content: center;\n    background: linear-gradient(135deg, var(--pink), #ff9db8);\n    color: #fff; font-weight: 800; font-size: 20px;\n    box-shadow: 0 8px 24px rgba(251,114,153,.35);\n  }\n  .login-card h1 { font-size: 21px; margin: 16px 0 4px; }\n  .login-card p { margin: 0 0 20px; color: var(--muted); font-size: 13px; line-height: 1.5; }\n\n  .field { margin-bottom: 14px; }\n  .field > label {\n    display: block;\n    font-size: 12px;\n    color: var(--muted);\n    margin-bottom: 6px;\n    letter-spacing: .02em;\n  }\n  .input, .select, .textarea {\n    width: 100%;\n    background: #121018;\n    border: 1px solid var(--line);\n    color: var(--text);\n    border-radius: 11px;\n    padding: 11px 12px;\n    outline: none;\n    transition: border-color .15s, box-shadow .15s;\n  }\n  .input:focus, .select:focus, .textarea:focus {\n    border-color: var(--pink);\n    box-shadow: 0 0 0 3px rgba(251,114,153,.14);\n  }\n  .textarea { min-height: 96px; resize: vertical; line-height: 1.55; }\n  .input::placeholder, .textarea::placeholder { color: #696276; }\n  .select { appearance: none; padding-right: 32px; background-image: linear-gradient(45deg, transparent 50%, var(--muted) 50%), linear-gradient(135deg, var(--muted) 50%, transparent 50%); background-position: calc(100% - 17px) 50%, calc(100% - 12px) 50%; background-size: 5px 5px, 5px 5px; background-repeat: no-repeat; }\n  .row { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }\n  @media (max-width: 640px) { .row { grid-template-columns: 1fr; } }\n\n  .btn {\n    border: 1px solid var(--line);\n    background: var(--panel-2);\n    color: var(--text);\n    border-radius: 10px;\n    padding: 9px 14px;\n    font-size: 13px;\n    font-weight: 600;\n    transition: filter .15s, transform .05s, background .15s;\n  }\n  .btn:hover { filter: brightness(1.12); }\n  .btn:active { transform: scale(.98); }\n  .btn:disabled { opacity: .55; cursor: not-allowed; }\n  .btn.primary {\n    background: linear-gradient(135deg, var(--pink), #ff94b4);\n    border-color: transparent;\n    color: #fff;\n    box-shadow: 0 8px 20px rgba(251,114,153,.22);\n  }\n  .btn.danger { color: var(--red); border-color: rgba(248,113,113,.35); background: rgba(248,113,113,.08); }\n  .btn.ghost { background: transparent; }\n  .btn.block { width: 100%; padding: 12px 14px; font-size: 14px; }\n  .btn-group { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; }\n\n  .notice-box {\n    border-radius: 11px;\n    padding: 10px 12px;\n    font-size: 12px;\n    line-height: 1.55;\n    border: 1px solid var(--line);\n    background: rgba(255,255,255,.03);\n    color: var(--muted);\n  }\n  .notice-box.error { color: #fecaca; border-color: rgba(248,113,113,.35); background: rgba(248,113,113,.08); }\n  .notice-box.ok { color: #bbf7d0; border-color: rgba(74,222,128,.3); background: rgba(74,222,128,.08); }\n  .notice-box code, .help code { color: var(--pink); background: rgba(251,114,153,.1); padding: 1px 5px; border-radius: 5px; }\n\n  /* 主界面 */\n  .shell { min-height: 100vh; display: flex; flex-direction: column; }\n  .topbar {\n    position: sticky; top: 0; z-index: 20;\n    background: rgba(15,14,19,.82);\n    backdrop-filter: blur(18px);\n    -webkit-backdrop-filter: blur(18px);\n    border-bottom: 1px solid rgba(48,43,59,.75);\n  }\n  .topbar-inner {\n    max-width: 1120px; margin: 0 auto; padding: 12px 18px;\n    display: flex; align-items: center; gap: 14px; flex-wrap: wrap;\n  }\n  .brand { display: flex; align-items: center; gap: 10px; font-weight: 700; font-size: 15px; white-space: nowrap; }\n  .brand .brand-mark { width: 30px; height: 30px; border-radius: 9px; font-size: 14px; box-shadow: none; }\n  .tabs { display: flex; gap: 4px; overflow-x: auto; flex: 1; min-width: 0; scrollbar-width: none; }\n  .tabs::-webkit-scrollbar { display: none; }\n  .tab-btn {\n    border: 0; background: transparent; color: var(--muted);\n    padding: 8px 12px; border-radius: 9px; font-size: 13px; white-space: nowrap; font-weight: 600;\n  }\n  .tab-btn:hover { color: var(--text); background: rgba(255,255,255,.05); }\n  .tab-btn.active { color: #fff; background: var(--pink-soft); color: #ffb3c6; }\n  .logout-btn { flex-shrink: 0; }\n  @media (max-width: 640px) {\n    .topbar-inner { gap: 8px 10px; padding: 10px 14px; }\n    .tabs { order: 3; flex-basis: 100%; gap: 2px; }\n    .tab-btn { padding: 8px 8px; font-size: 12.5px; }\n    .logout-btn { margin-left: auto; }\n  }\n\n  .main { width: 100%; max-width: 1120px; margin: 0 auto; padding: 22px 18px 64px; }\n  .page-head { margin: 0 0 18px; }\n  .page-head h2 { margin: 0 0 5px; font-size: 22px; letter-spacing: -.01em; }\n  .page-head p { margin: 0; color: var(--muted); font-size: 13px; line-height: 1.6; }\n  .grid { display: grid; grid-template-columns: minmax(0, 1.35fr) minmax(0, .9fr); gap: 16px; align-items: start; }\n  @media (max-width: 820px) { .grid { grid-template-columns: 1fr; } }\n\n  .card {\n    background: linear-gradient(180deg, rgba(33,30,42,.82), rgba(25,23,31,.86));\n    border: 1px solid var(--line);\n    border-radius: var(--radius);\n    padding: 18px;\n  }\n  .card + .card { margin-top: 16px; }\n  .card h3 { margin: 0 0 4px; font-size: 15px; }\n  .card .card-sub { margin: 0 0 16px; color: var(--muted); font-size: 12px; line-height: 1.55; }\n  .preview-box {\n    background: #111017;\n    border: 1px solid var(--line);\n    border-radius: 12px;\n    padding: 14px;\n    font-size: 13px;\n    line-height: 1.65;\n    white-space: pre-wrap;\n    word-break: break-word;\n  }\n  .kv-line { display: flex; gap: 10px; justify-content: space-between; align-items: flex-start; padding: 9px 0; border-bottom: 1px dashed rgba(255,255,255,.08); font-size: 12px; }\n  .kv-line:last-child { border-bottom: 0; padding-bottom: 0; }\n  .kv-line .k { color: var(--muted); flex-shrink: 0; }\n  .kv-line .v { text-align: right; word-break: break-all; }\n  .pill {\n    display: inline-flex; align-items: center; gap: 5px;\n    padding: 3px 8px; border-radius: 999px; font-size: 11px; font-weight: 600;\n    border: 1px solid var(--line); color: var(--muted); background: rgba(255,255,255,.03);\n    white-space: nowrap;\n  }\n  .pill.pink { color: #ffb3c6; border-color: rgba(251,114,153,.35); background: rgba(251,114,153,.1); }\n  .pill.green { color: #bbf7d0; border-color: rgba(74,222,128,.3); background: rgba(74,222,128,.08); }\n  .pill.orange { color: #fde68a; border-color: rgba(251,191,36,.3); background: rgba(251,191,36,.08); }\n  .pill.red { color: #fecaca; border-color: rgba(248,113,113,.3); background: rgba(248,113,113,.08); }\n  .pill.blue { color: #bfdbfe; border-color: rgba(96,165,250,.3); background: rgba(96,165,250,.08); }\n  .chips { display: flex; flex-wrap: wrap; gap: 7px; margin-top: 10px; }\n  .link { color: #ffb3c6; text-decoration: none; }\n  .link:hover { text-decoration: underline; }\n  .help { font-size: 12px; color: var(--muted); line-height: 1.65; }\n\n  /* 概览 */\n  .stat-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; margin-bottom: 16px; }\n  @media (max-width: 760px) { .stat-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); } }\n  .stat-card { background: var(--panel); border: 1px solid var(--line); border-radius: 14px; padding: 14px; }\n  .stat-card .label { font-size: 12px; color: var(--muted); margin-bottom: 7px; }\n  .stat-card .value { font-size: 24px; font-weight: 750; letter-spacing: -.02em; }\n  .stat-card .value.pink { color: #ff9fbd; }\n  .stat-card .sub { font-size: 11px; color: var(--muted); margin-top: 4px; }\n  .url-list { display: grid; gap: 8px; margin-top: 12px; }\n  .url-item { display: flex; justify-content: space-between; gap: 12px; align-items: center; padding: 10px 12px; background: #111017; border: 1px solid var(--line); border-radius: 10px; font-size: 12px; }\n  .url-item a { word-break: break-all; }\n\n  /* 反馈 */\n  .toolbar { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin-bottom: 14px; }\n  .seg { display: inline-flex; padding: 3px; background: #120f17; border: 1px solid var(--line); border-radius: 11px; gap: 2px; }\n  .seg button { border: 0; background: transparent; color: var(--muted); padding: 6px 12px; border-radius: 8px; font-size: 12px; font-weight: 600; }\n  .seg button.active { background: var(--pink-soft); color: #ffb3c6; }\n  .fb-list { display: grid; gap: 10px; }\n  .fb-card {\n    width: 100%; text-align: left; display: block;\n    background: linear-gradient(180deg, rgba(33,30,42,.82), rgba(25,23,31,.86));\n    border: 1px solid var(--line); border-radius: 14px; padding: 14px 15px; color: var(--text);\n    transition: border-color .15s, transform .08s;\n  }\n  .fb-card:hover { border-color: rgba(251,114,153,.5); }\n  .fb-card:active { transform: scale(.995); }\n  .fb-top { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin-bottom: 8px; }\n  .fb-id { font-size: 12px; color: var(--muted); }\n  .fb-content { font-size: 13px; line-height: 1.55; white-space: pre-wrap; word-break: break-word; display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }\n  .fb-meta { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 9px; font-size: 11px; color: var(--muted); }\n  .empty { text-align: center; padding: 34px 16px; color: var(--muted); font-size: 13px; }\n\n  /* 模态框 */\n  .modal-backdrop {\n    position: fixed; inset: 0; z-index: 50; background: rgba(5,4,8,.72);\n    backdrop-filter: blur(6px); -webkit-backdrop-filter: blur(6px);\n    display: flex; align-items: flex-end; justify-content: center; padding: 16px;\n  }\n  @media (min-width: 700px) { .modal-backdrop { align-items: center; } }\n  .modal {\n    width: 100%; max-width: 620px; max-height: 88vh; overflow-y: auto;\n    background: #1b1822; border: 1px solid var(--line); border-radius: 18px;\n    padding: 18px; box-shadow: 0 24px 80px rgba(0,0,0,.5);\n  }\n  .modal-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 12px; margin-bottom: 12px; }\n  .modal-head h3 { margin: 0; font-size: 16px; }\n  .modal-body { display: grid; gap: 12px; }\n  .modal-foot { display: flex; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-top: 16px; }\n\n  .toast {\n    position: fixed; left: 50%; bottom: 26px; transform: translate(-50%, 16px);\n    z-index: 80; background: #2a2633; color: #fff; border: 1px solid var(--line);\n    border-radius: 999px; padding: 10px 16px; font-size: 13px; font-weight: 600;\n    opacity: 0; pointer-events: none; transition: opacity .2s, transform .2s;\n    max-width: calc(100vw - 32px); text-align: center; box-shadow: 0 12px 32px rgba(0,0,0,.4);\n  }\n  .toast.show { opacity: 1; transform: translate(-50%, 0); }\n  .toast.error { border-color: rgba(248,113,113,.5); color: #fecaca; }\n</style>\n</head>\n<body>\n\n<div id=\"loginView\" class=\"login-wrap\">\n  <div class=\"login-card\">\n    <div class=\"brand-mark\">喵</div>\n    <h1>咔哩喵哩管理台</h1>\n    <p>管理版本更新、公告、反馈和推荐视频。只有输入管理员密码后才能查看和修改。</p>\n    <div class=\"field\">\n      <label for=\"loginPassword\">管理员密码</label>\n      <input id=\"loginPassword\" class=\"input\" type=\"password\" autocomplete=\"current-password\" placeholder=\"在 Worker 中设置的 ADMIN_PASSWORD\">\n    </div>\n    <button id=\"loginBtn\" class=\"btn primary block\" type=\"button\">登录管理台</button>\n    <div id=\"loginMsg\" class=\"notice-box error\" style=\"display:none; margin-top:14px;\"></div>\n    <p class=\"help\" style=\"margin-top:16px;\">首次使用：在 Cloudflare Worker 的「设置 → 变量和密钥」添加密钥 <code>ADMIN_PASSWORD</code>，保存后刷新本页。</p>\n  </div>\n</div>\n\n<div id=\"app\" class=\"shell\" hidden>\n  <header class=\"topbar\">\n    <div class=\"topbar-inner\">\n      <div class=\"brand\"><span class=\"brand-mark\">喵</span><span>咔哩喵哩管理台</span></div>\n      <nav class=\"tabs\" id=\"tabs\">\n        <button class=\"tab-btn active\" data-tab=\"version\" type=\"button\">版本发布</button>\n        <button class=\"tab-btn\" data-tab=\"notice\" type=\"button\">公告管理</button>\n        <button class=\"tab-btn\" data-tab=\"feedback\" type=\"button\">反馈处理</button>\n        <button class=\"tab-btn\" data-tab=\"recommend\" type=\"button\">推荐视频</button>\n        <button class=\"tab-btn\" data-tab=\"overview\" type=\"button\">运行概览</button>\n      </nav>\n      <button id=\"logoutBtn\" class=\"btn ghost logout-btn\" type=\"button\">退出</button>\n    </div>\n  </header>\n\n  <main class=\"main\">\n    <!-- 版本发布 -->\n    <section id=\"tab-version\">\n      <div class=\"page-head\">\n        <h2>版本发布</h2>\n        <p>保存后立即写入 KV，App 下次检查 <code>/bili/newver</code> 就会看到新版本。主界面顶部提示要求版本号高于客户端版本（例如 1.0.1）；只改构建号会在「设置 → 更新检查」里提示。</p>\n      </div>\n      <div class=\"grid\">\n        <div class=\"card\">\n          <h3>发布新版本</h3>\n          <p class=\"card-sub\">填写版本号和构建号后点「保存并发布版本」。</p>\n          <div class=\"row\">\n            <div class=\"field\">\n              <label for=\"verVersion\">版本号（latestVersion）</label>\n              <input id=\"verVersion\" class=\"input\" placeholder=\"例如 1.0.1\">\n            </div>\n            <div class=\"field\">\n              <label for=\"verBuild\">构建号（latestBuild）</label>\n              <input id=\"verBuild\" class=\"input\" inputmode=\"numeric\" placeholder=\"例如 2094\">\n            </div>\n          </div>\n          <div class=\"field\">\n            <label for=\"verNote\">更新说明（releaseNote）</label>\n            <textarea id=\"verNote\" class=\"textarea\" placeholder=\"这次更新了什么？\"></textarea>\n          </div>\n          <div class=\"field\">\n            <label for=\"verIpa\">IPA 下载直链（可选）</label>\n            <input id=\"verIpa\" class=\"input\" placeholder=\"https://.../KariBili.ipa\">\n          </div>\n          <div class=\"field\">\n            <label for=\"verManifest\">OTA 安装清单地址（可选）</label>\n            <input id=\"verManifest\" class=\"input\" placeholder=\"https://.../manifest.plist\">\n          </div>\n          <div class=\"btn-group\">\n            <button id=\"saveVersionBtn\" class=\"btn primary\" type=\"button\">保存并发布版本</button>\n            <button id=\"reloadVersionBtn\" class=\"btn ghost\" type=\"button\">重新读取</button>\n          </div>\n        </div>\n        <div>\n          <div class=\"card\">\n            <h3>当前线上配置</h3>\n            <p class=\"card-sub\">这是 App 现在会拿到的内容。</p>\n            <div class=\"kv-line\"><span class=\"k\">版本</span><span id=\"previewNewver\" class=\"v mono\">—</span></div>\n            <div class=\"kv-line\"><span class=\"k\">更新说明</span><span id=\"previewNote\" class=\"v\">—</span></div>\n            <div class=\"kv-line\"><span class=\"k\">安装包</span><span id=\"previewInstall\" class=\"v\">—</span></div>\n            <div class=\"url-list\">\n              <div class=\"url-item\"><span>更新检查接口</span><a class=\"link mono\" href=\"/bili/newver\" target=\"_blank\" rel=\"noopener\">/bili/newver</a></div>\n              <div class=\"url-item\"><span>安装页面</span><a class=\"link mono\" href=\"/karibili/install.html\" target=\"_blank\" rel=\"noopener\">/karibili/install.html</a></div>\n            </div>\n          </div>\n          <div class=\"card\">\n            <h3>发布提示</h3>\n            <div class=\"help\">\n              <p style=\"margin:0 0 8px;\">• 版本号格式：<code>x.y.z</code>（如 <code>1.0.1</code>）。</p>\n              <p style=\"margin:0 0 8px;\">• 构建号只允许数字，对应 App 的 Build 号。</p>\n              <p style=\"margin:0;\">• 下载地址和清单地址必须使用 <code>https://</code>，留空表示不显示对应按钮。</p>\n            </div>\n          </div>\n        </div>\n      </div>\n    </section>\n\n    <!-- 公告管理 -->\n    <section id=\"tab-notice\" hidden>\n      <div class=\"page-head\">\n        <h2>公告管理</h2>\n        <p>首页公告显示在关于页 / 部分页面的顶部；公告详情点进去后展示，留空时 App 会自动显示首页公告。</p>\n      </div>\n      <div class=\"grid\">\n        <div class=\"card\">\n          <h3>编辑公告</h3>\n          <p class=\"card-sub\">保存后 App 请求 <code>/bili/notice</code> 和 <code>/bili/notice/detail</code> 会立刻拿到新内容。</p>\n          <div class=\"field\">\n            <label for=\"noticeText\">首页公告（notice）</label>\n            <textarea id=\"noticeText\" class=\"textarea\" style=\"min-height:72px\" placeholder=\"例如：欢迎使用咔哩喵哩，遇到问题请反馈\"></textarea>\n          </div>\n          <div class=\"field\">\n            <label for=\"noticeDetail\">公告详情（noticeDetail，可留空）</label>\n            <textarea id=\"noticeDetail\" class=\"textarea\" style=\"min-height:170px\" placeholder=\"公告详情内容，支持换行\"></textarea>\n          </div>\n          <div class=\"btn-group\">\n            <button id=\"saveNoticeBtn\" class=\"btn primary\" type=\"button\">保存公告</button>\n            <button id=\"reloadNoticeBtn\" class=\"btn ghost\" type=\"button\">重新读取</button>\n          </div>\n        </div>\n        <div>\n          <div class=\"card\">\n            <h3>App 内效果预览</h3>\n            <p class=\"card-sub\">模拟 App 中显示的公告文字。</p>\n            <div class=\"field\" style=\"margin-bottom:0\">\n              <label>首页 / 关于页</label>\n              <div id=\"noticePreview\" class=\"preview-box\">—</div>\n            </div>\n            <div class=\"field\" style=\"margin:14px 0 0\">\n              <label>公告详情</label>\n              <div id=\"noticeDetailPreview\" class=\"preview-box\">—</div>\n            </div>\n          </div>\n          <div class=\"card\">\n            <h3>当前接口</h3>\n            <div class=\"url-list\">\n              <div class=\"url-item\"><span>首页公告</span><a class=\"link mono\" href=\"/bili/notice\" target=\"_blank\" rel=\"noopener\">/bili/notice</a></div>\n              <div class=\"url-item\"><span>公告详情</span><a class=\"link mono\" href=\"/bili/notice/detail\" target=\"_blank\" rel=\"noopener\">/bili/notice/detail</a></div>\n            </div>\n          </div>\n        </div>\n      </div>\n    </section>\n\n    <!-- 反馈处理 -->\n    <section id=\"tab-feedback\" hidden>\n      <div class=\"page-head\">\n        <h2>反馈处理</h2>\n        <p>查看用户提交的反馈和崩溃日志，标记处理状态、记录处理备注，也可以删除不需要的记录。</p>\n      </div>\n      <div class=\"toolbar\">\n        <div class=\"seg\" id=\"feedbackTypeSeg\">\n          <button data-type=\"feedback\" class=\"active\" type=\"button\">普通反馈</button>\n          <button data-type=\"crash\" type=\"button\">崩溃反馈</button>\n        </div>\n        <select id=\"feedbackStatusFilter\" class=\"select\" style=\"width:auto; min-width:130px;\" aria-label=\"按状态筛选\">\n          <option value=\"all\">全部状态</option>\n          <option value=\"pending\">未处理</option>\n          <option value=\"in_progress\">处理中</option>\n          <option value=\"resolved\">已解决</option>\n          <option value=\"wontfix\">不处理</option>\n        </select>\n        <button id=\"refreshFeedbackBtn\" class=\"btn ghost\" type=\"button\">刷新</button>\n      </div>\n      <div id=\"feedbackList\" class=\"fb-list\"></div>\n      <div id=\"feedbackMoreWrap\" style=\"text-align:center; margin-top:16px;\" hidden>\n        <button id=\"feedbackMoreBtn\" class=\"btn\" type=\"button\">加载更多</button>\n      </div>\n    </section>\n\n    <!-- 推荐视频 -->\n    <section id=\"tab-recommend\" hidden>\n      <div class=\"page-head\">\n        <h2>推荐视频</h2>\n        <p>设置首页推荐区展示的 B 站视频 BV 号。多个视频用竖线 <code>|</code> 或换行分隔。</p>\n      </div>\n      <div class=\"grid\">\n        <div class=\"card\">\n          <h3>编辑推荐列表</h3>\n          <p class=\"card-sub\">保存后写入 <code>config:suggestions</code>，接口路径 <code>/bili/sgsfrmdrk</code>。</p>\n          <div class=\"field\">\n            <label for=\"suggestionsInput\">BV 号列表</label>\n            <textarea id=\"suggestionsInput\" class=\"textarea\" style=\"min-height:150px\" placeholder=\"BV1GJ411x7h7&#10;BV1xx411c7mD\"></textarea>\n          </div>\n          <div class=\"btn-group\">\n            <button id=\"saveRecommendBtn\" class=\"btn primary\" type=\"button\">保存推荐列表</button>\n            <button id=\"reloadRecommendBtn\" class=\"btn ghost\" type=\"button\">重新读取</button>\n          </div>\n        </div>\n        <div class=\"card\">\n          <h3>当前推荐</h3>\n          <p class=\"card-sub\">App 会把每个 BV 号解析成视频卡片。</p>\n          <div id=\"suggestionsPreview\" class=\"chips\"></div>\n        </div>\n      </div>\n    </section>\n\n    <!-- 运行概览 -->\n    <section id=\"tab-overview\" hidden>\n      <div class=\"page-head\">\n        <h2>运行概览</h2>\n        <p>查看 KV 绑定状态、启动统计、反馈数量和公开接口入口。</p>\n      </div>\n      <div id=\"overviewContent\">\n        <div class=\"empty\">正在加载…</div>\n      </div>\n    </section>\n  </main>\n</div>\n\n<!-- 反馈详情 -->\n<div id=\"feedbackModal\" class=\"modal-backdrop\" hidden>\n  <div class=\"modal\" role=\"dialog\" aria-modal=\"true\" aria-labelledby=\"fbModalTitle\">\n    <div class=\"modal-head\">\n      <div>\n        <h3 id=\"fbModalTitle\">反馈详情</h3>\n        <div id=\"fbModalSub\" class=\"small muted\" style=\"margin-top:4px;\"></div>\n      </div>\n      <button id=\"fbModalClose\" class=\"btn ghost\" type=\"button\">关闭</button>\n    </div>\n    <div class=\"modal-body\">\n      <div id=\"fbModalContent\" class=\"preview-box\" style=\"max-height:260px; overflow:auto;\"></div>\n      <div class=\"row\">\n        <div class=\"field\" style=\"margin:0\">\n          <label for=\"fbStatusSelect\">处理状态</label>\n          <select id=\"fbStatusSelect\" class=\"select\">\n            <option value=\"pending\">未处理</option>\n            <option value=\"in_progress\">处理中</option>\n            <option value=\"resolved\">已解决</option>\n            <option value=\"wontfix\">不处理</option>\n          </select>\n        </div>\n        <div class=\"field\" style=\"margin:0\">\n          <label>提交信息</label>\n          <div id=\"fbModalMeta\" class=\"small muted\" style=\"line-height:1.7; word-break:break-all;\"></div>\n        </div>\n      </div>\n      <div class=\"field\" style=\"margin:0\">\n        <label for=\"fbAdminNote\">处理备注（仅管理台可见）</label>\n        <textarea id=\"fbAdminNote\" class=\"textarea\" placeholder=\"记录处理结果、原因或后续计划…\"></textarea>\n      </div>\n    </div>\n    <div class=\"modal-foot\">\n      <button id=\"fbDeleteBtn\" class=\"btn danger\" type=\"button\">删除反馈</button>\n      <div class=\"btn-group\">\n        <button id=\"fbCancelBtn\" class=\"btn ghost\" type=\"button\">取消</button>\n        <button id=\"fbSaveBtn\" class=\"btn primary\" type=\"button\">保存处理结果</button>\n      </div>\n    </div>\n  </div>\n</div>\n\n<div id=\"toast\" class=\"toast\" role=\"status\" aria-live=\"polite\"></div>\n\n<script>\n(function () {\n  \"use strict\";\n\n  var tokenKey = \"karibili_admin_token\";\n  var token = \"\";\n  try { token = localStorage.getItem(tokenKey) || \"\"; } catch (e) { token = \"\"; }\n\n  var state = {\n    config: null,\n    overview: null,\n    activeTab: \"version\",\n    feedbackType: \"feedback\",\n    feedbackStatus: \"all\",\n    feedbackItems: [],\n    feedbackCursor: null,\n    feedbackLoading: false,\n    currentFeedback: null,\n    suggestions: []\n  };\n  var statusLabels = {\n    pending: \"未处理\",\n    in_progress: \"处理中\",\n    resolved: \"已解决\",\n    wontfix: \"不处理\"\n  };\n  var statusClass = {\n    pending: \"orange\",\n    in_progress: \"blue\",\n    resolved: \"green\",\n    wontfix: \"\"\n  };\n\n  function byId(id) { return document.getElementById(id); }\n  function esc(value) {\n    return String(value == null ? \"\" : value).replace(/[&<>\"']/g, function (ch) {\n      return { \"&\": \"&amp;\", \"<\": \"&lt;\", \">\": \"&gt;\", '\"': \"&quot;\", \"'\": \"&#39;\" }[ch];\n    });\n  }\n  function inputValue(id) {\n    var el = byId(id);\n    return el ? el.value : \"\";\n  }\n  function setValue(id, value) {\n    var el = byId(id);\n    if (el) el.value = value == null ? \"\" : String(value);\n  }\n  function toast(message, isError) {\n    var el = byId(\"toast\");\n    el.textContent = message;\n    el.className = \"toast show\" + (isError ? \" error\" : \"\");\n    clearTimeout(toast._timer);\n    toast._timer = setTimeout(function () { el.className = \"toast\" + (isError ? \" error\" : \"\"); }, 2800);\n  }\n  function formatTime(value) {\n    if (!value) return \"未知时间\";\n    var date = new Date(value);\n    if (isNaN(date.getTime())) return String(value);\n    return date.toLocaleString(\"zh-CN\", { hour12: false });\n  }\n\n  async function request(path, options) {\n    options = options || {};\n    var headers = { \"Content-Type\": \"application/json\" };\n    if (options.headers) {\n      Object.keys(options.headers).forEach(function (k) { headers[k] = options.headers[k]; });\n    }\n    if (token) headers.Authorization = \"Bearer \" + token;\n    var response = await fetch(path, {\n      method: options.method || \"GET\",\n      headers: headers,\n      body: options.body\n    });\n    var text = await response.text();\n    var data = null;\n    try { data = text ? JSON.parse(text) : null; } catch (e) { data = { raw: text }; }\n    if (response.status === 401) {\n      clearSession();\n      showLogin((data && data.reason) ? data.reason : \"登录已失效，请重新输入管理员密码\");\n      throw new Error(\"登录已失效\");\n    }\n    if (!response.ok) {\n      var message = (data && (data.message || data.reason)) || (\"请求失败（\" + response.status + \"）\");\n      var err = new Error(message);\n      err.status = response.status;\n      err.data = data;\n      throw err;\n    }\n    return data;\n  }\n\n  function clearSession() {\n    token = \"\";\n    try { localStorage.removeItem(tokenKey); } catch (e) {}\n  }\n\n  function showLogin(message) {\n    byId(\"app\").hidden = true;\n    byId(\"loginView\").hidden = false;\n    var msgEl = byId(\"loginMsg\");\n    if (message) {\n      msgEl.textContent = message;\n      msgEl.style.display = \"block\";\n    } else {\n      msgEl.style.display = \"none\";\n    }\n  }\n\n  function showApp() {\n    byId(\"loginView\").hidden = true;\n    byId(\"app\").hidden = false;\n  }\n\n  async function login() {\n    var password = inputValue(\"loginPassword\");\n    var msgEl = byId(\"loginMsg\");\n    if (!password) {\n      msgEl.textContent = \"请输入管理员密码\";\n      msgEl.style.display = \"block\";\n      return;\n    }\n    var btn = byId(\"loginBtn\");\n    btn.disabled = true;\n    btn.textContent = \"正在登录…\";\n    try {\n      var response = await fetch(\"/admin/api/login\", {\n        method: \"POST\",\n        headers: { \"Content-Type\": \"application/json\" },\n        body: JSON.stringify({ password: password })\n      });\n      var data = await response.json().catch(function () { return {}; });\n      if (!response.ok) {\n        if (data.setupRequired) {\n          throw new Error(\"还没有设置管理员密码：请在 Cloudflare Worker 的「设置 → 变量和密钥」添加 ADMIN_PASSWORD，然后重试\");\n        }\n        throw new Error(data.reason || data.message || \"登录失败\");\n      }\n      token = data.token;\n      try { localStorage.setItem(tokenKey, token); } catch (e) {}\n      setValue(\"loginPassword\", \"\");\n      msgEl.style.display = \"none\";\n      showApp();\n      await loadAll();\n      toast(\"已登录管理台\");\n    } catch (err) {\n      msgEl.textContent = err.message || \"登录失败\";\n      msgEl.style.display = \"block\";\n    } finally {\n      btn.disabled = false;\n      btn.textContent = \"登录管理台\";\n    }\n  }\n\n  async function loadAll() {\n    try {\n      var data = await request(\"/admin/api/overview\");\n      state.overview = data;\n      state.config = data.config || {};\n      applyConfigToForms();\n      renderOverview();\n    } catch (err) {\n      if (err.message !== \"登录已失效\") toast(err.message || \"加载失败\", true);\n    }\n  }\n\n  function applyConfigToForms() {\n    var c = state.config || {};\n    setValue(\"verVersion\", c.latestVersion);\n    setValue(\"verBuild\", c.latestBuild);\n    setValue(\"verNote\", c.releaseNote);\n    setValue(\"verIpa\", c.ipaUrl);\n    setValue(\"verManifest\", c.manifestUrl);\n    setValue(\"noticeText\", c.notice);\n    setValue(\"noticeDetail\", c.noticeDetail);\n    var suggestionText = String(c.suggestions || \"\").split(\"|\").filter(Boolean).join(\"\\n\");\n    setValue(\"suggestionsInput\", suggestionText);\n    renderVersionPreview();\n    renderNoticePreview();\n    renderSuggestionsPreview();\n  }\n\n  function renderVersionPreview() {\n    var c = state.config || {};\n    var version = String(c.latestVersion || \"\").trim();\n    var build = String(c.latestBuild || \"\").trim();\n    byId(\"previewNewver\").textContent = (version && build) ? (version + \" | \" + build) : \"—\";\n    var note = String(c.releaseNote || \"\").trim();\n    byId(\"previewNote\").textContent = note || \"—\";\n    var install = [];\n    if (String(c.ipaUrl || \"\").trim()) install.push(\"IPA 下载\");\n    if (String(c.manifestUrl || \"\").trim()) install.push(\"OTA 在线安装\");\n    byId(\"previewInstall\").textContent = install.length ? install.join(\" + \") : \"未配置\";\n  }\n\n  function renderNoticePreview() {\n    var c = state.config || {};\n    var notice = String(c.notice || \"\").trim();\n    var detail = String(c.noticeDetail || \"\").trim();\n    byId(\"noticePreview\").textContent = notice || \"未设置公告\";\n    byId(\"noticeDetailPreview\").textContent = detail || (notice ? \"（留空时显示首页公告）\" : \"未设置公告详情\");\n  }\n\n  function renderSuggestionsPreview() {\n    var c = state.config || {};\n    var list = String(c.suggestions || \"\").split(\"|\").map(function (x) { return x.trim(); }).filter(Boolean);\n    var wrap = byId(\"suggestionsPreview\");\n    if (!list.length) {\n      wrap.innerHTML = '<span class=\"muted small\">暂无推荐视频</span>';\n      return;\n    }\n    wrap.innerHTML = list.map(function (bv) {\n      return '<a class=\"pill pink mono\" href=\"https://www.bilibili.com/video/' + encodeURIComponent(bv) + '\" target=\"_blank\" rel=\"noopener\">' + esc(bv) + '</a>';\n    }).join(\"\");\n  }\n\n  function renderOverview() {\n    var o = state.overview || {};\n    var c = state.config || {};\n    var stats = o.stats || {};\n    var feedback = o.feedback || {};\n    var normal = feedback.feedback || { total: 0, pending: 0 };\n    var crash = feedback.crash || { total: 0, pending: 0 };\n    var apns = o.apns || { total: 0, apps: {} };\n    var appsText = Object.keys(apns.apps || {}).map(function (k) { return k + \"：\" + apns.apps[k]; }).join(\"，\") || \"暂无\";\n    var kvBadge = o.kvBound ? '<span class=\"pill green\">已绑定</span>' : '<span class=\"pill red\">未绑定</span>';\n    var html = \"\";\n    html += '<div class=\"stat-grid\">';\n    html += '<div class=\"stat-card\"><div class=\"label\">当前版本</div><div class=\"value pink\">' + esc(c.latestVersion || \"—\") + '</div><div class=\"sub\">Build ' + esc(c.latestBuild || \"—\") + '</div></div>';\n    html += '<div class=\"stat-card\"><div class=\"label\">反馈总数</div><div class=\"value\">' + esc(normal.total + crash.total) + '</div><div class=\"sub\">普通 ' + esc(normal.total) + ' · 崩溃 ' + esc(crash.total) + '</div></div>';\n    html += '<div class=\"stat-card\"><div class=\"label\">待处理反馈</div><div class=\"value\">' + esc(normal.pending + crash.pending) + '</div><div class=\"sub\">普通 ' + esc(normal.pending) + ' · 崩溃 ' + esc(crash.pending) + '</div></div>';\n    html += '<div class=\"stat-card\"><div class=\"label\">KV 存储</div><div class=\"value\" style=\"font-size:17px; margin-top:4px;\">' + kvBadge + '</div><div class=\"sub\">反馈、公告、版本都存这里</div></div>';\n    html += '</div>';\n    html += '<div class=\"card\"><h3>启动统计</h3><p class=\"card-sub\">App 启动时上报的次数。</p>';\n    var statKeys = Object.keys(stats).sort();\n    if (!statKeys.length) {\n      html += '<div class=\"muted small\">暂无启动统计</div>';\n    } else {\n      statKeys.forEach(function (key) {\n        html += '<div class=\"kv-line\"><span class=\"k\">' + esc(key) + '</span><span class=\"v mono\">' + esc(stats[key]) + '</span></div>';\n      });\n    }\n    html += '</div>';\n    html += '<div class=\"card\"><h3>APNs Token</h3><p class=\"card-sub\">已登记的设备推送 Token 数量（目前只登记，未配置 Apple 推送密钥）。</p>';\n    html += '<div class=\"kv-line\"><span class=\"k\">总数</span><span class=\"v mono\">' + esc(apns.total) + '</span></div>';\n    html += '<div class=\"kv-line\"><span class=\"k\">分布</span><span class=\"v\">' + esc(appsText) + '</span></div>';\n    html += '</div>';\n    html += '<div class=\"card\"><h3>公开接口</h3><p class=\"card-sub\">可以直接发给 App 或安装在浏览器里打开的页面。</p><div class=\"url-list\">';\n    var links = [\n      [\"健康检查（返回 OK）\", \"/health\"],\n      [\"首页公告\", \"/bili/notice\"],\n      [\"公告详情\", \"/bili/notice/detail\"],\n      [\"版本检查\", \"/bili/newver\"],\n      [\"更新说明\", \"/bili/newver/note\"],\n      [\"推荐视频\", \"/bili/sgsfrmdrk\"],\n      [\"安装页面\", \"/karibili/install.html\"],\n      [\"登录极验页\", \"/geetest\"]\n    ];\n    links.forEach(function (pair) {\n      html += '<div class=\"url-item\"><span>' + esc(pair[0]) + '</span><a class=\"link mono\" href=\"' + esc(pair[1]) + '\" target=\"_blank\" rel=\"noopener\">' + esc(pair[1]) + '</a></div>';\n    });\n    html += '</div></div>';\n    byId(\"overviewContent\").innerHTML = html;\n  }\n\n  async function saveConfigField(fields, successMessage) {\n    try {\n      var data = await request(\"/admin/api/config\", { method: \"POST\", body: JSON.stringify(fields) });\n      state.config = data.config || state.config;\n      applyConfigToForms();\n      if (state.overview) state.overview.config = state.config;\n      renderOverview();\n      toast(successMessage);\n    } catch (err) {\n      if (err.message !== \"登录已失效\") toast(err.message || \"保存失败\", true);\n    }\n  }\n\n  function saveVersion() {\n    saveConfigField({\n      latestVersion: inputValue(\"verVersion\"),\n      latestBuild: inputValue(\"verBuild\"),\n      releaseNote: inputValue(\"verNote\"),\n      ipaUrl: inputValue(\"verIpa\"),\n      manifestUrl: inputValue(\"verManifest\")\n    }, \"版本已保存并发布\");\n  }\n\n  function saveNotice() {\n    saveConfigField({\n      notice: inputValue(\"noticeText\"),\n      noticeDetail: inputValue(\"noticeDetail\")\n    }, \"公告已保存\");\n  }\n\n  function saveRecommend() {\n    var raw = inputValue(\"suggestionsInput\");\n    var normalized = raw.split(/[\\s|,，]+/).map(function (x) { return x.trim(); }).filter(Boolean).join(\"|\");\n    saveConfigField({ suggestions: normalized }, \"推荐列表已保存\");\n  }\n\n  async function loadFeedback(reset) {\n    if (reset) {\n      state.feedbackItems = [];\n      state.feedbackCursor = null;\n    }\n    if (state.feedbackLoading) return;\n    state.feedbackLoading = true;\n    renderFeedbackList();\n    try {\n      var params = new URLSearchParams();\n      params.set(\"type\", state.feedbackType);\n      params.set(\"status\", state.feedbackStatus);\n      if (state.feedbackCursor) params.set(\"cursor\", state.feedbackCursor);\n      var data = await request(\"/admin/api/feedback?\" + params.toString());\n      if (reset) state.feedbackItems = data.items || [];\n      else state.feedbackItems = state.feedbackItems.concat(data.items || []);\n      state.feedbackCursor = data.cursor || null;\n    } catch (err) {\n      if (err.message !== \"登录已失效\") toast(err.message || \"加载反馈失败\", true);\n    } finally {\n      state.feedbackLoading = false;\n      renderFeedbackList();\n    }\n  }\n\n  function renderFeedbackList() {\n    var list = byId(\"feedbackList\");\n    if (state.feedbackLoading && state.feedbackItems.length === 0) {\n      list.innerHTML = '<div class=\"empty\">正在加载反馈…</div>';\n      byId(\"feedbackMoreWrap\").hidden = true;\n      return;\n    }\n    if (!state.feedbackItems.length) {\n      list.innerHTML = '<div class=\"empty\">还没有符合条件的反馈</div>';\n      byId(\"feedbackMoreWrap\").hidden = true;\n      return;\n    }\n    var html = \"\";\n    state.feedbackItems.forEach(function (item) {\n      var status = item.status || \"pending\";\n      var content = String(item.content || \"\");\n      var preview = content.length > 160 ? content.slice(0, 160) + \"…\" : content;\n      html += '<button type=\"button\" class=\"fb-card\" data-key=\"' + esc(item.key) + '\">';\n      html += '<div class=\"fb-top\"><span class=\"pill ' + (statusClass[status] || \"\") + '\">' + esc(statusLabels[status] || status) + '</span>';\n      html += '<span class=\"fb-id mono\">' + esc(item.id || \"\") + '</span>';\n      if (item.adminNote) html += '<span class=\"pill\">有备注</span>';\n      html += '</div>';\n      if (item.subject) html += '<div class=\"small\" style=\"margin-bottom:5px; color:#ffb3c6;\">' + esc(item.subject) + '</div>';\n      html += '<div class=\"fb-content\">' + esc(preview || \"（无内容）\") + '</div>';\n      html += '<div class=\"fb-meta\"><span>' + esc(formatTime(item.receivedAt)) + '</span>';\n      if (item.country) html += '<span>' + esc(item.country) + '</span>';\n      if (item.userAgent) html += '<span>' + esc(String(item.userAgent).slice(0, 36)) + '</span>';\n      html += '</div></button>';\n    });\n    list.innerHTML = html;\n    var more = byId(\"feedbackMoreWrap\");\n    more.hidden = !state.feedbackCursor;\n    var moreBtn = byId(\"feedbackMoreBtn\");\n    if (moreBtn) {\n      moreBtn.disabled = state.feedbackLoading;\n      moreBtn.textContent = state.feedbackLoading ? \"正在加载…\" : \"加载更多\";\n    }\n  }\n\n  function openFeedback(key) {\n    var item = state.feedbackItems.find(function (x) { return x.key === key; });\n    if (!item) return;\n    state.currentFeedback = item;\n    byId(\"fbModalTitle\").textContent = (item.type === \"crash\" ? \"崩溃反馈\" : \"反馈\") + \"详情\";\n    byId(\"fbModalSub\").textContent = (item.id || \"\") + \" · \" + formatTime(item.receivedAt);\n    byId(\"fbModalContent\").textContent = item.subject ? (\"【\" + item.subject + \"】\\n\" + (item.content || \"\")) : (item.content || \"（无内容）\");\n    var meta = [];\n    if (item.country) meta.push(\"地区：\" + item.country);\n    if (item.userAgent) meta.push(\"UA：\" + item.userAgent);\n    if (item.updatedAt) meta.push(\"更新：\" + formatTime(item.updatedAt));\n    byId(\"fbModalMeta\").textContent = meta.join(\" · \") || \"无更多信息\";\n    byId(\"fbStatusSelect\").value = item.status || \"pending\";\n    setValue(\"fbAdminNote\", item.adminNote || \"\");\n    byId(\"feedbackModal\").hidden = false;\n  }\n\n  function closeFeedback() {\n    byId(\"feedbackModal\").hidden = true;\n    state.currentFeedback = null;\n  }\n\n  async function saveFeedback() {\n    if (!state.currentFeedback) return;\n    var btn = byId(\"fbSaveBtn\");\n    btn.disabled = true;\n    try {\n      await request(\"/admin/api/feedback/update\", {\n        method: \"POST\",\n        body: JSON.stringify({\n          key: state.currentFeedback.key,\n          status: inputValue(\"fbStatusSelect\"),\n          adminNote: inputValue(\"fbAdminNote\")\n        })\n      });\n      closeFeedback();\n      toast(\"处理结果已保存\");\n      await loadFeedback(true);\n      loadAll();\n    } catch (err) {\n      if (err.message !== \"登录已失效\") toast(err.message || \"保存失败\", true);\n    } finally {\n      btn.disabled = false;\n    }\n  }\n\n  async function deleteFeedback() {\n    if (!state.currentFeedback) return;\n    if (!window.confirm(\"确定删除这条反馈吗？删除后无法恢复。\")) return;\n    var btn = byId(\"fbDeleteBtn\");\n    btn.disabled = true;\n    try {\n      await request(\"/admin/api/feedback/delete\", {\n        method: \"POST\",\n        body: JSON.stringify({ key: state.currentFeedback.key })\n      });\n      closeFeedback();\n      toast(\"反馈已删除\");\n      await loadFeedback(true);\n      loadAll();\n    } catch (err) {\n      if (err.message !== \"登录已失效\") toast(err.message || \"删除失败\", true);\n    } finally {\n      btn.disabled = false;\n    }\n  }\n\n  function switchTab(tab) {\n    state.activeTab = tab;\n    document.querySelectorAll(\"#tabs .tab-btn\").forEach(function (btn) {\n      btn.classList.toggle(\"active\", btn.getAttribute(\"data-tab\") === tab);\n    });\n    [\"version\", \"notice\", \"feedback\", \"recommend\", \"overview\"].forEach(function (name) {\n      var section = byId(\"tab-\" + name);\n      if (section) section.hidden = name !== tab;\n    });\n    if (tab === \"feedback\") loadFeedback(true);\n    if (tab === \"overview\") {\n      request(\"/admin/api/overview\").then(function (data) {\n        state.overview = data;\n        state.config = data.config || state.config;\n        renderOverview();\n      }).catch(function (err) { if (err.message !== \"登录已失效\") toast(err.message, true); });\n    }\n  }\n\n  function bindEvents() {\n    byId(\"loginBtn\").addEventListener(\"click\", login);\n    byId(\"loginPassword\").addEventListener(\"keydown\", function (e) { if (e.key === \"Enter\") login(); });\n    byId(\"logoutBtn\").addEventListener(\"click\", function () {\n      clearSession();\n      showLogin(\"\");\n      toast(\"已退出\");\n    });\n    byId(\"tabs\").addEventListener(\"click\", function (e) {\n      var btn = e.target.closest(\".tab-btn\");\n      if (btn) switchTab(btn.getAttribute(\"data-tab\"));\n    });\n    byId(\"saveVersionBtn\").addEventListener(\"click\", saveVersion);\n    byId(\"saveNoticeBtn\").addEventListener(\"click\", saveNotice);\n    byId(\"saveRecommendBtn\").addEventListener(\"click\", saveRecommend);\n    byId(\"reloadVersionBtn\").addEventListener(\"click\", loadAll);\n    byId(\"reloadNoticeBtn\").addEventListener(\"click\", loadAll);\n    byId(\"reloadRecommendBtn\").addEventListener(\"click\", loadAll);\n\n    [\"noticeText\", \"noticeDetail\"].forEach(function (id) {\n      byId(id).addEventListener(\"input\", function () {\n        state.config = state.config || {};\n        state.config.notice = inputValue(\"noticeText\");\n        state.config.noticeDetail = inputValue(\"noticeDetail\");\n        renderNoticePreview();\n      });\n    });\n    [\"verVersion\", \"verBuild\", \"verNote\", \"verIpa\", \"verManifest\"].forEach(function (id) {\n      byId(id).addEventListener(\"input\", function () {\n        state.config = state.config || {};\n        state.config.latestVersion = inputValue(\"verVersion\");\n        state.config.latestBuild = inputValue(\"verBuild\");\n        state.config.releaseNote = inputValue(\"verNote\");\n        state.config.ipaUrl = inputValue(\"verIpa\");\n        state.config.manifestUrl = inputValue(\"verManifest\");\n        renderVersionPreview();\n      });\n    });\n    byId(\"suggestionsInput\").addEventListener(\"input\", function () {\n      state.config = state.config || {};\n      state.config.suggestions = inputValue(\"suggestionsInput\").split(/[\\s|,，]+/).filter(Boolean).join(\"|\");\n      renderSuggestionsPreview();\n    });\n\n    byId(\"feedbackTypeSeg\").addEventListener(\"click\", function (e) {\n      var btn = e.target.closest(\"button[data-type]\");\n      if (!btn) return;\n      state.feedbackType = btn.getAttribute(\"data-type\");\n      byId(\"feedbackTypeSeg\").querySelectorAll(\"button\").forEach(function (b) {\n        b.classList.toggle(\"active\", b === btn);\n      });\n      loadFeedback(true);\n    });\n    byId(\"feedbackStatusFilter\").addEventListener(\"change\", function () {\n      state.feedbackStatus = inputValue(\"feedbackStatusFilter\");\n      loadFeedback(true);\n    });\n    byId(\"refreshFeedbackBtn\").addEventListener(\"click\", function () { loadFeedback(true); });\n    byId(\"feedbackMoreBtn\").addEventListener(\"click\", function () { loadFeedback(false); });\n    byId(\"feedbackList\").addEventListener(\"click\", function (e) {\n      var card = e.target.closest(\".fb-card\");\n      if (card) openFeedback(card.getAttribute(\"data-key\"));\n    });\n    byId(\"fbModalClose\").addEventListener(\"click\", closeFeedback);\n    byId(\"fbCancelBtn\").addEventListener(\"click\", closeFeedback);\n    byId(\"fbSaveBtn\").addEventListener(\"click\", saveFeedback);\n    byId(\"fbDeleteBtn\").addEventListener(\"click\", deleteFeedback);\n    byId(\"feedbackModal\").addEventListener(\"click\", function (e) {\n      if (e.target === byId(\"feedbackModal\")) closeFeedback();\n    });\n    document.addEventListener(\"keydown\", function (e) {\n      if (e.key === \"Escape\" && !byId(\"feedbackModal\").hidden) closeFeedback();\n    });\n  }\n\n  async function boot() {\n    bindEvents();\n    if (!token) {\n      showLogin(\"\");\n      return;\n    }\n    showApp();\n    await loadAll();\n  }\n\n  boot();\n})();\n</script>\n</body>\n</html>\n";

function jsonResponse(value, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: jsonHeaders()
  });
}

function wantsHtmlPage(request) {
  const accept = (request.headers.get("accept") || "").toLowerCase();
  const ua = request.headers.get("user-agent") || "";
  if (/^KariBili/i.test(ua)) return false;
  return accept.includes("text/html");
}

function bytesToHex(bytes) {
  return Array.from(bytes).map(b => b.toString(16).padStart(2, "0")).join("");
}

function randomHex(byteLength) {
  const bytes = crypto.getRandomValues(new Uint8Array(byteLength));
  return bytesToHex(bytes);
}

function timingSafeEqualText(a, b) {
  const left = new TextEncoder().encode(String(a));
  const right = new TextEncoder().encode(String(b));
  if (left.length !== right.length) return false;
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}

async function hmacHex(secret, message) {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(message));
  return bytesToHex(new Uint8Array(signature));
}

async function createAdminToken(secret) {
  const exp = Math.floor(Date.now() / 1000) + ADMIN_SESSION_TTL_SECONDS;
  const nonce = randomHex(9);
  const payload = exp + "." + nonce;
  return payload + "." + await hmacHex(secret, payload);
}

async function verifyAdminToken(token, secret) {
  if (typeof token !== "string" || token.length > 200) return false;
  const parts = token.split(".");
  if (parts.length !== 3) return false;
  const exp = Number(parts[0]);
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return false;
  if (!/^[0-9a-f]{18}$/.test(parts[1])) return false;
  const expected = await hmacHex(secret, parts[0] + "." + parts[1]);
  return timingSafeEqualText(expected, parts[2]);
}

function getAdminPassword(env) {
  return env && typeof env.ADMIN_PASSWORD === "string" ? env.ADMIN_PASSWORD : "";
}

async function requireAdminAuth(request, env) {
  const secret = getAdminPassword(env);
  if (!secret) {
    return {
      ok: false,
      response: jsonResponse({
        error: true,
        reason: "尚未配置管理员密码 ADMIN_PASSWORD",
        setupRequired: true
      }, 503)
    };
  }
  const header = request.headers.get("authorization") || "";
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match || !(await verifyAdminToken(match[1].trim(), secret))) {
    return { ok: false, response: jsonResponse({ error: true, reason: "未登录或登录已失效" }, 401) };
  }
  return { ok: true };
}

async function readJsonBody(request) {
  const declaredLength = Number(request.headers.get("content-length") || 0);
  if (declaredLength > MAX_BODY_BYTES) return null;
  const text = await request.text();
  if (!text) return {};
  if (text.length > MAX_BODY_BYTES) return null;
  try {
    const parsed = JSON.parse(text);
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : null;
  } catch (_) {
    return null;
  }
}

async function readAdminConfig(env) {
  const config = {};
  for (const key of CONFIG_KEYS) {
    config[key] = await getConfig(env, key);
  }
  return config;
}

function validateAdminConfig(input) {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    return { error: "无效的配置数据" };
  }
  const updates = {};
  for (const key of Object.keys(input)) {
    if (!CONFIG_KEYS.includes(key)) continue;
    let value = input[key];
    if (key === "notice" || key === "noticeDetail" || key === "releaseNote") {
      value = String(value == null ? "" : value).replace(/\r\n/g, "\n").trim();
      const maxLength = key === "notice" ? 4000 : 20000;
      if (value.length > maxLength) return { error: key + " 内容过长（最多 " + maxLength + " 字）" };
      updates[key] = value;
    } else if (key === "latestVersion") {
      value = String(value == null ? "" : value).trim();
      if (!/^\d+\.\d+\.\d+(?:\.\d+)?$/.test(value)) {
        return { error: "版本号格式应为 x.y.z，例如 1.0.1" };
      }
      updates[key] = value;
    } else if (key === "latestBuild") {
      value = String(value == null ? "" : value).trim();
      if (!/^\d{1,10}$/.test(value)) {
        return { error: "构建号必须是纯数字，例如 2094" };
      }
      updates[key] = value;
    } else if (key === "ipaUrl" || key === "manifestUrl") {
      value = String(value == null ? "" : value).trim();
      if (value) {
        if (value.length > 2048) return { error: key + " 地址过长" };
        let parsed;
        try {
          parsed = new URL(value);
        } catch (_) {
          return { error: key + " 不是有效的网址" };
        }
        if (parsed.protocol !== "https:") return { error: key + " 必须使用 https://" };
      }
      updates[key] = value;
    } else if (key === "suggestions") {
      const raw = Array.isArray(value) ? value.join("|") : String(value == null ? "" : value);
      const items = raw.split(/[\s|,，]+/).map(x => x.trim()).filter(Boolean);
      if (items.length > 200) return { error: "推荐视频最多 200 个" };
      for (const item of items) {
        if (!/^[A-Za-z0-9_-]{2,40}$/.test(item)) {
          return { error: "推荐视频 BV 号格式不正确：" + item.slice(0, 20) };
        }
      }
      updates[key] = items.join("|");
    }
  }
  if (Object.keys(updates).length === 0) return { error: "没有可保存的配置项" };
  return { updates };
}

function isFeedbackKey(key) {
  return typeof key === "string" && /^(feedback|crash):[A-Za-z0-9._-]{1,100}$/.test(key);
}

function parseFeedbackRecord(key, raw) {
  let record = {};
  try {
    record = JSON.parse(raw);
  } catch (_) {
    record = { content: String(raw || "") };
  }
  if (!record || typeof record !== "object" || Array.isArray(record)) {
    record = { content: String(raw || "") };
  }
  record.key = key;
  record.id = record.id || key.split(":").slice(1).join(":");
  record.type = record.type || (key.startsWith("crash:") ? "crash" : "feedback");
  record.status = ADMIN_STATUSES.includes(record.status) ? record.status : "pending";
  return record;
}

async function listKvKeys(kv, prefix, limit) {
  if (!kv || typeof kv.list !== "function") return { keys: [], listComplete: true, cursor: null };
  try {
    const listed = await kv.list({ prefix, limit });
    return {
      keys: listed.keys || [],
      listComplete: listed.list_complete !== undefined ? !!listed.list_complete : true,
      cursor: listed.cursor || null
    };
  } catch (err) {
    console.error("读取 KV 列表失败", prefix, err);
    return { keys: [], listComplete: true, cursor: null };
  }
}

async function summarizeFeedbackPrefix(kv, prefix) {
  const summary = { total: 0, pending: 0, in_progress: 0, resolved: 0, wontfix: 0, truncated: false };
  if (!kv) return summary;
  const listed = await listKvKeys(kv, prefix, 1000);
  summary.truncated = !listed.listComplete;
  for (const key of listed.keys) {
    const raw = await kv.get(key.name);
    if (raw == null) continue;
    const record = parseFeedbackRecord(key.name, raw);
    summary.total++;
    if (ADMIN_STATUSES.includes(record.status)) summary[record.status]++;
  }
  return summary;
}

async function collectAdminOverview(env) {
  const kv = env && env.KARIBILI_KV;
  const stats = {};
  if (kv) {
    const listed = await listKvKeys(kv, "stats:", 1000);
    for (const key of listed.keys) {
      const value = await kv.get(key.name);
      stats[key.name.slice("stats:".length)] = value == null ? "0" : value;
    }
  }
  const apnsApps = {};
  let apnsTotal = 0;
  if (kv) {
    const listed = await listKvKeys(kv, "apns:", 1000);
    apnsTotal = listed.keys.length;
    for (const key of listed.keys) {
      const app = key.name.split(":")[1] || "未知";
      apnsApps[app] = (apnsApps[app] || 0) + 1;
    }
  }
  return {
    ok: true,
    kvBound: !!kv,
    adminPasswordConfigured: !!getAdminPassword(env),
    config: await readAdminConfig(env),
    stats,
    feedback: {
      feedback: await summarizeFeedbackPrefix(kv, "feedback:"),
      crash: await summarizeFeedbackPrefix(kv, "crash:")
    },
    apns: { total: apnsTotal, apps: apnsApps }
  };
}

async function handleAdminFeedbackList(request, env, url) {
  const kv = env && env.KARIBILI_KV;
  if (!kv) {
    return jsonResponse({ ok: true, items: [], cursor: null, listComplete: true, kvBound: false });
  }
  const type = url.searchParams.get("type") === "crash" ? "crash" : "feedback";
  const status = url.searchParams.get("status") || "all";
  const cursor = url.searchParams.get("cursor") || undefined;
  let listed;
  try {
    listed = await kv.list({ prefix: type + ":", cursor, limit: 50 });
  } catch (err) {
    console.error("读取反馈列表失败", err);
    return jsonError("Failed to list feedback", 500);
  }
  const items = [];
  for (const key of (listed.keys || [])) {
    const raw = await kv.get(key.name);
    if (raw == null) continue;
    const record = parseFeedbackRecord(key.name, raw);
    if (status !== "all" && record.status !== status) continue;
    items.push(record);
  }
  items.sort((a, b) => {
    const ta = Date.parse(a.receivedAt || "") || 0;
    const tb = Date.parse(b.receivedAt || "") || 0;
    return tb - ta;
  });
  const listComplete = listed.list_complete !== undefined ? !!listed.list_complete : true;
  return jsonResponse({
    ok: true,
    items,
    cursor: listComplete ? null : (listed.cursor || null),
    listComplete,
    kvBound: true
  });
}

async function handleAdminFeedbackUpdate(request, env) {
  const kv = env && env.KARIBILI_KV;
  if (!kv) return jsonResponse({ error: true, reason: "KARIBILI_KV 未绑定，无法保存反馈处理结果" }, 503);
  const body = await readJsonBody(request);
  if (!body) return jsonResponse({ error: true, reason: "请求格式不正确" }, 400);
  const key = String(body.key || "");
  if (!isFeedbackKey(key)) return jsonResponse({ error: true, reason: "反馈编号不正确" }, 400);
  const status = String(body.status || "");
  if (!ADMIN_STATUSES.includes(status)) return jsonResponse({ error: true, reason: "处理状态不正确" }, 400);
  const adminNote = String(body.adminNote == null ? "" : body.adminNote).replace(/\r\n/g, "\n").trim();
  if (adminNote.length > 5000) return jsonResponse({ error: true, reason: "处理备注过长（最多 5000 字）" }, 400);
  const raw = await kv.get(key);
  if (raw == null) return jsonResponse({ error: true, reason: "反馈不存在或已过期" }, 404);
  const record = parseFeedbackRecord(key, raw);
  const stored = Object.assign({}, record);
  delete stored.key;
  stored.status = status;
  stored.adminNote = adminNote;
  stored.updatedAt = new Date().toISOString();
  if (status === "resolved" || status === "wontfix") {
    if (!stored.handledAt) stored.handledAt = stored.updatedAt;
  } else {
    delete stored.handledAt;
  }
  await kv.put(key, JSON.stringify(stored), { expirationTtl: FEEDBACK_TTL_SECONDS });
  record.status = status;
  record.adminNote = adminNote;
  record.updatedAt = stored.updatedAt;
  if (stored.handledAt) record.handledAt = stored.handledAt;
  else delete record.handledAt;
  return jsonResponse({ ok: true, item: record });
}

async function handleAdminFeedbackDelete(request, env) {
  const kv = env && env.KARIBILI_KV;
  if (!kv) return jsonResponse({ error: true, reason: "KARIBILI_KV 未绑定，无法删除反馈" }, 503);
  const body = await readJsonBody(request);
  if (!body) return jsonResponse({ error: true, reason: "请求格式不正确" }, 400);
  const key = String(body.key || "");
  if (!isFeedbackKey(key)) return jsonResponse({ error: true, reason: "反馈编号不正确" }, 400);
  await kv.delete(key);
  return jsonResponse({ ok: true });
}

async function handleAdminApi(request, env, ctx, path, method, url) {
  if (path === "/admin/api/login") {
    if (method !== "POST") return jsonError("Method Not Allowed", 405);
    const secret = getAdminPassword(env);
    if (!secret) {
      return jsonResponse({
        error: true,
        reason: "尚未配置管理员密码 ADMIN_PASSWORD",
        setupRequired: true
      }, 503);
    }
    const body = await readJsonBody(request);
    if (!body || typeof body.password !== "string" || !body.password) {
      return jsonResponse({ error: true, reason: "请输入管理员密码" }, 400);
    }
    if (body.password.length > 512 || !timingSafeEqualText(body.password, secret)) {
      return jsonResponse({ error: true, reason: "密码错误" }, 401);
    }
    const token = await createAdminToken(secret);
    return jsonResponse({ ok: true, token, expiresIn: ADMIN_SESSION_TTL_SECONDS });
  }

  const auth = await requireAdminAuth(request, env);
  if (!auth.ok) return auth.response;

  if (path === "/admin/api/overview") {
    if (method !== "GET") return jsonError("Method Not Allowed", 405);
    return jsonResponse(await collectAdminOverview(env));
  }

  if (path === "/admin/api/config") {
    if (method === "GET") {
      return jsonResponse({ ok: true, kvBound: !!(env && env.KARIBILI_KV), config: await readAdminConfig(env) });
    }
    if (method !== "POST") return jsonError("Method Not Allowed", 405);
    const kv = env && env.KARIBILI_KV;
    if (!kv) return jsonResponse({ error: true, reason: "KARIBILI_KV 未绑定，无法保存配置" }, 503);
    const body = await readJsonBody(request);
    if (!body) return jsonResponse({ error: true, reason: "请求格式不正确" }, 400);
    const result = validateAdminConfig(body);
    if (result.error) return jsonResponse({ error: true, reason: result.error }, 400);
    for (const [key, value] of Object.entries(result.updates)) {
      await kv.put("config:" + key, value);
    }
    return jsonResponse({ ok: true, config: await readAdminConfig(env) });
  }

  if (path === "/admin/api/feedback") {
    if (method !== "GET") return jsonError("Method Not Allowed", 405);
    return handleAdminFeedbackList(request, env, url);
  }

  if (path === "/admin/api/feedback/update") {
    if (method !== "POST") return jsonError("Method Not Allowed", 405);
    return handleAdminFeedbackUpdate(request, env);
  }

  if (path === "/admin/api/feedback/delete") {
    if (method !== "POST") return jsonError("Method Not Allowed", 405);
    return handleAdminFeedbackDelete(request, env);
  }

  return jsonError("Not Found", 404);
}

async function route(request, env, ctx) {
  const url = new URL(request.url);
  const rawPath = url.pathname;
  const path = rawPath.length > 1 && rawPath.endsWith("/") ? rawPath.slice(0, -1) : rawPath;
  const method = request.method.toUpperCase();

  if (method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
        "Access-Control-Allow-Headers": "Content-Type, Authorization"
      }
    });
  }

  if (method !== "GET" && method !== "POST") {
    return jsonError("Method Not Allowed", 405);
  }

  if (path === "/health") {
    return rawText("OK");
  }

  if (path === "/") {
    if (method === "GET" && wantsHtmlPage(request)) {
      return new Response(null, {
        status: 302,
        headers: { "Location": "/admin", "Cache-Control": "no-store" }
      });
    }
    return rawText("OK");
  }

  if (path === "/admin" && method === "GET") {
    return new Response(ADMIN_HTML, {
      status: 200,
      headers: {
        "content-type": "text/html; charset=utf-8",
        "cache-control": "no-store",
        "x-content-type-options": "nosniff",
        "x-frame-options": "DENY",
        "x-robots-tag": "noindex, nofollow",
        "referrer-policy": "no-referrer"
      }
    });
  }

  if (path.startsWith("/admin/api/")) {
    return handleAdminApi(request, env, ctx, path, method, url);
  }

  if (path === "/geetest") {
    return handleGeetestPage();
  }

  if (path === "/karibili/install.html" || path === "/karibili/install") {
    return handleInstallPage(env);
  }

  if (rawPath.startsWith(SKIN_PATH_PREFIX)) {
    return handleSkinRequest(request, env, ctx, rawPath.slice(SKIN_PATH_PREFIX.length));
  }

  if (path === "/bili/notice/detail") {
    return quoted(await getConfig(env, "noticeDetail"));
  }

  if (path === "/bili/notice") {
    return quoted(await getConfig(env, "notice"));
  }

  if (path === "/bili/newver/note") {
    return quoted(await getConfig(env, "releaseNote"));
  }

  if (path === "/bili/newver") {
    const version = (await getConfig(env, "latestVersion")).trim() || CONFIG.latestVersion;
    const build = (await getConfig(env, "latestBuild")).trim() || CONFIG.latestBuild;
    return quoted(`${version}|${build}`);
  }

  if (path === "/bili/sgsfrmdrk") {
    return quoted(await getConfig(env, "suggestions"));
  }

  if (rawPath === "/bili/feedback" || rawPath.startsWith("/bili/feedback/")) {
    return handleFeedback(request, env, rawPath, false);
  }

  if (rawPath === "/bili/crashfeedback" || rawPath.startsWith("/bili/crashfeedback/")) {
    return handleFeedback(request, env, rawPath, true);
  }

  if (path.startsWith("/analyze/add/")) {
    const metric = decodeURIComponent(path.slice("/analyze/add/".length));
    if (!metric) return jsonError("Missing metric", 400);
    return handleStartupStat(env, metric);
  }

  const apnsMatch = path.match(/^\/apns\/devtoken\/add\/([^/]+)\/([^/]+)\/([^/]+)$/);
  if (apnsMatch) {
    return handleApnsToken(env, decodeURIComponent(apnsMatch[1]), decodeURIComponent(apnsMatch[2]), apnsMatch[3], request);
  }

  return jsonError("Not Found", 404);
}

export default {
  async fetch(request, env, ctx) {
    let response;
    try {
      response = await route(request, env, ctx);
    } catch (err) {
      console.error("Worker 未处理异常", err);
      response = jsonError("Internal Server Error", 500);
    }
    if (request.method.toUpperCase() === "OPTIONS") return response;
    const headers = new Headers(response.headers);
    headers.set("Access-Control-Allow-Origin", "*");
    return new Response(response.body, {
      status: response.status,
      statusText: response.statusText,
      headers
    });
  }
};
