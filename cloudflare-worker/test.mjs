import assert from "node:assert/strict";
import worker from "./worker.js";

class MemoryKV {
  constructor() {
    this.store = new Map();
  }
  async get(key) {
    return this.store.has(key) ? this.store.get(key) : null;
  }
  async put(key, value) {
    this.store.set(key, String(value));
  }
  async delete(key) {
    this.store.delete(key);
  }
  async list(options = {}) {
    const prefix = options.prefix || "";
    const limit = options.limit || 1000;
    const all = [...this.store.keys()].filter(key => key.startsWith(prefix)).sort().map(name => ({ name }));
    const start = options.cursor ? Number(options.cursor) : 0;
    const page = all.slice(start, start + limit);
    const complete = start + page.length >= all.length;
    return {
      keys: page,
      list_complete: complete,
      cursor: complete ? undefined : String(start + page.length)
    };
  }
}

const env = { KARIBILI_KV: new MemoryKV() };
const base = "https://karibili-api.example.workers.dev";

async function call(path, init) {
  return worker.fetch(new Request(base + path, init), env);
}

async function jsonString(path) {
  const res = await call(path);
  assert.equal(res.status, 200);
  const text = await res.text();
  return JSON.parse(text);
}

// 基础健康检查
{
  const res = await call("/");
  assert.equal(res.status, 200);
  assert.equal(await res.text(), "OK");
  assert.equal(res.headers.get("access-control-allow-origin"), "*");
}

// 公告 / 版本 / 更新说明 / 推荐列表
{
  assert.equal(await jsonString("/bili/notice"), "欢迎使用咔哩喵哩自建服务");
  assert.equal(await jsonString("/bili/notice/detail"), "");
  assert.equal(await jsonString("/bili/newver"), "1.0.0|1351");
  assert.equal(await jsonString("/bili/newver/note"), "当前已是最新版本。");
  assert.equal(await jsonString("/bili/sgsfrmdrk"), "BV1GJ411x7h7");
}

// KV 热更新配置
{
  await env.KARIBILI_KV.put("config:notice", "新公告");
  await env.KARIBILI_KV.put("config:noticeDetail", "详情\\n第二行");
  await env.KARIBILI_KV.put("config:latestVersion", "1.1.0");
  await env.KARIBILI_KV.put("config:latestBuild", "1400");
  await env.KARIBILI_KV.put("config:releaseNote", "修复了一些问题");
  await env.KARIBILI_KV.put("config:suggestions", "BV1aa|BV1bb");
  assert.equal(await jsonString("/bili/notice"), "新公告");
  assert.equal(await jsonString("/bili/notice/detail"), "详情\\n第二行");
  assert.equal(await jsonString("/bili/newver"), "1.1.0|1400");
  assert.equal(await jsonString("/bili/newver/note"), "修复了一些问题");
  assert.equal(await jsonString("/bili/sgsfrmdrk"), "BV1aa|BV1bb");
}

// 普通反馈：路径里是 UTF-8 文本的 Base64
{
  const feedbackText = "范围：网络请求\n位置：首页\n详细信息：超时\n用户描述：测试反馈";
  const encoded = Buffer.from(feedbackText, "utf8").toString("base64");
  const res = await call(`/bili/feedback/${encoded}`);
  assert.equal(res.status, 200);
  const id = await res.text();
  assert.match(id, /^FB-\d{8}-[0-9A-F]{6}$/);
  const saved = JSON.parse(await env.KARIBILI_KV.get(`feedback:${id}`));
  assert.equal(saved.type, "feedback");
  assert.equal(saved.content, feedbackText);
}

// Base64 中带 / 的路径也能完整解析（"???" -> "Pz8/"）
{
  const res = await call("/bili/feedback/Pz8/");
  assert.equal(res.status, 200);
  const id = await res.text();
  const saved = JSON.parse(await env.KARIBILI_KV.get(`feedback:${id}`));
  assert.equal(saved.content, "???");
}

// 崩溃反馈：multipart 上传文件 + Base64 文件名
{
  const fileName = "咔哩喵哩-崩溃日志.log";
  const encodedName = Buffer.from(fileName, "utf8").toString("base64");
  const form = new FormData();
  form.append("file", new File(["User Description: 测试\n\n崩溃堆栈"], "crash.log"), "crash.log");
  const res = await call(`/bili/crashfeedback/${encodedName}`, { method: "POST", body: form });
  assert.equal(res.status, 200);
  const id = await res.text();
  const saved = JSON.parse(await env.KARIBILI_KV.get(`crash:${id}`));
  assert.equal(saved.type, "crash");
  assert.equal(saved.subject, fileName);
  assert.equal(saved.content, "User Description: 测试\n\n崩溃堆栈");
}

// 空反馈应拒绝
{
  const res = await call("/bili/feedback/");
  assert.equal(res.status, 400);
}

// 启动统计
{
  assert.equal(await jsonString("/analyze/add/MLStatsiOSAppStartupCount"), "Success");
  assert.equal(await env.KARIBILI_KV.get("stats:MLStatsiOSAppStartupCount"), "1");
  assert.equal(await jsonString("/analyze/add/MLStatsiOSAppStartupCount"), "Success");
  assert.equal(await env.KARIBILI_KV.get("stats:MLStatsiOSAppStartupCount"), "2");
  assert.equal(await jsonString("/analyze/add/MLStatswatchOSAppStartupCount"), "Success");
}

// APNs Token 校验与登记
{
  const bad = await call("/apns/devtoken/add/KariBili_Watch_Promotion/0/not-a-token");
  assert.equal(bad.status, 400);
  assert.deepEqual(await bad.json(), { error: true, reason: "Invalid hexadecimal APNs token" });

  const token = "a".repeat(64);
  assert.equal(await jsonString(`/apns/devtoken/add/KariBili_Watch_Promotion/0/${token}`), "Success");
  const saved = JSON.parse(await env.KARIBILI_KV.get(`apns:KariBili_Watch_Promotion:${token}`));
  assert.equal(saved.app, "KariBili_Watch_Promotion");
  assert.equal(saved.type, "0");
  assert.equal(saved.token, token);
}

// 未知路径返回 404
{
  const res = await call("/not-found");
  assert.equal(res.status, 404);
  assert.deepEqual(await res.json(), { error: true, reason: "Not Found" });
}

// 未绑定 KV 时也能正常返回成功
{
  const res = await worker.fetch(new Request(base + "/bili/feedback/" + Buffer.from("无KV测试").toString("base64")), {});
  assert.equal(res.status, 200);
  assert.match(await res.text(), /^FB-/);
  const stat = await worker.fetch(new Request(base + "/analyze/add/MLStatswatchOSAppStartupCount"), {});
  assert.equal(JSON.parse(await stat.text()), "Success");
}

// 登录极验页
{
  const res = await call("/geetest?gt=abc&challenge=def");
  assert.equal(res.status, 200);
  assert.match(res.headers.get("content-type"), /text\/html/);
  const html = await res.text();
  assert.match(html, /initGeetest/);
  assert.match(html, /static\.geetest\.com\/static\/tools\/gt\.js/);
  assert.match(html, /logincap/);
  assert.match(html, /drkbili/);
}

// 安装页：未配置地址时给出提示
{
  const res = await call("/karibili/install.html");
  assert.equal(res.status, 200);
  const html = await res.text();
  assert.match(html, /站长还没有配置安装包地址/);
  assert.match(html, /mlhd:\/\/close/);
}

// 安装页：配置地址后生成下载/在线安装按钮，且转义内容
{
  await env.KARIBILI_KV.put("config:ipaUrl", "https://example.com/karibili.ipa?x=1&y=2");
  await env.KARIBILI_KV.put("config:manifestUrl", "https://example.com/manifest.plist");
  const res = await call("/karibili/install.html");
  const html = await res.text();
  assert.match(html, /itms-services:\/\/\?action=download-manifest&amp;url=/);
  assert.match(html, /href="https:\/\/example\.com\/karibili\.ipa\?x=1&amp;y=2"/);
  assert.match(html, /在线安装/);
  assert.match(html, /下载安装包/);
  await env.KARIBILI_KV.put("config:ipaUrl", "");
  await env.KARIBILI_KV.put("config:manifestUrl", "");
}

// 皮肤代理：从 GitHub 存档拉取并正确编码特殊字符
{
  const originalFetch = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url) => {
    calls.push(String(url));
    return new Response(new Uint8Array([0x50, 0x4b, 0x03, 0x04]), {
      status: 200,
      headers: { "content-type": "application/zip" }
    });
  };
  try {
    const rawPath = "/karibili/res/skin/" + encodeURIComponent("#EveOneCat") + "/" + encodeURIComponent("#EveOneCat_package.zip");
    const res = await call(rawPath);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("x-skin-source"), "github-archive");
    assert.equal(calls.length, 1);
    assert.equal(calls[0], "https://raw.githubusercontent.com/KimmyXYC/bilibili-skin/main/%23EveOneCat/%23EveOneCat_package.zip");
    assert.deepEqual([...new Uint8Array(await res.arrayBuffer())], [0x50, 0x4b, 0x03, 0x04]);

    calls.length = 0;
    const res2 = await call("/karibili/res/skin/" + encodeURIComponent("2233魔法学院") + "/" + encodeURIComponent("魔法学院.zip"));
    assert.equal(res2.status, 200);
    assert.equal(calls[0], "https://raw.githubusercontent.com/KimmyXYC/bilibili-skin/main/" + encodeURIComponent("2233魔法学院") + "/" + encodeURIComponent("魔法学院_package.zip"));
  } finally {
    globalThis.fetch = originalFetch;
  }
}

// 皮肤代理：存档没有时返回 404
{
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response("not found", { status: 404 });
  try {
    const res = await call("/karibili/res/skin/" + encodeURIComponent("不存在的皮肤/不存在_package.zip"));
    assert.equal(res.status, 404);
  } finally {
    globalThis.fetch = originalFetch;
  }
}


// 管理台页面：浏览器访问根路径会跳转，App 仍然拿到 OK
{
  const browser = await worker.fetch(new Request(base + "/", {
    headers: { accept: "text/html,application/xhtml+xml", "user-agent": "Mozilla/5.0" }
  }), env);
  assert.equal(browser.status, 302);
  assert.equal(browser.headers.get("location"), "/admin");

  const app = await worker.fetch(new Request(base + "/", {
    headers: { accept: "text/html", "user-agent": "KariBili/1.0 CFNetwork" }
  }), env);
  assert.equal(app.status, 200);
  assert.equal(await app.text(), "OK");

  const page = await call("/admin");
  assert.equal(page.status, 200);
  assert.match(page.headers.get("content-type"), /text\/html/);
  const html = await page.text();
  assert.match(html, /咔哩喵哩管理台/);
  assert.match(html, /ADMIN_PASSWORD/);
  assert.match(html, /版本发布/);
  assert.match(html, /反馈处理/);
  assert.match(html, /公告管理/);
}

// 管理接口：未配置密码时给出 setupRequired，不登录无法访问
{
  const noSecret = await worker.fetch(new Request(base + "/admin/api/login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ password: "x" })
  }), { KARIBILI_KV: env.KARIBILI_KV });
  assert.equal(noSecret.status, 503);
  const data = await noSecret.json();
  assert.equal(data.setupRequired, true);

  const unauth = await worker.fetch(new Request(base + "/admin/api/overview"), {
    KARIBILI_KV: env.KARIBILI_KV,
    ADMIN_PASSWORD: "test-admin-pass"
  });
  assert.equal(unauth.status, 401);
}

// 管理接口：登录、版本/公告/推荐配置、反馈处理
{
  const adminEnv = { KARIBILI_KV: env.KARIBILI_KV, ADMIN_PASSWORD: "test-admin-pass" };
  const adminCall = (path, init) => worker.fetch(new Request(base + path, init), adminEnv);
  const loginBody = (password) => ({
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ password })
  });

  const wrong = await adminCall("/admin/api/login", loginBody("wrong"));
  assert.equal(wrong.status, 401);

  const login = await adminCall("/admin/api/login", loginBody("test-admin-pass"));
  assert.equal(login.status, 200);
  const loginData = await login.json();
  assert.equal(loginData.ok, true);
  assert.match(loginData.token, /^\d+\.[0-9a-f]{18}\.[0-9a-f]{64}$/);
  const authHeaders = {
    "content-type": "application/json",
    "authorization": "Bearer " + loginData.token
  };

  const overviewRes = await adminCall("/admin/api/overview", { headers: authHeaders });
  assert.equal(overviewRes.status, 200);
  const overview = await overviewRes.json();
  assert.equal(overview.kvBound, true);
  assert.equal(overview.adminPasswordConfigured, true);
  assert.ok(overview.feedback.feedback.total >= 2);
  assert.ok(overview.feedback.crash.total >= 1);
  assert.ok(overview.stats.MLStatsiOSAppStartupCount);

  // 非法版本号拒绝
  const badVersion = await adminCall("/admin/api/config", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({ latestVersion: "not-a-version", latestBuild: "2000" })
  });
  assert.equal(badVersion.status, 400);

  // 保存版本配置并立即反映到 App 接口
  const saveVersion = await adminCall("/admin/api/config", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({
      latestVersion: "1.2.0",
      latestBuild: "2104",
      releaseNote: "管理台测试更新说明",
      ipaUrl: "https://example.com/KariBili.ipa",
      manifestUrl: ""
    })
  });
  assert.equal(saveVersion.status, 200);
  assert.equal((await saveVersion.json()).config.latestVersion, "1.2.0");
  assert.equal(await jsonString("/bili/newver"), "1.2.0|2104");
  assert.equal(await jsonString("/bili/newver/note"), "管理台测试更新说明");

  // 公告与推荐
  const saveNotice = await adminCall("/admin/api/config", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({ notice: "管理台公告", noticeDetail: "详情第一行\n第二行" })
  });
  assert.equal(saveNotice.status, 200);
  assert.equal(await jsonString("/bili/notice"), "管理台公告");
  assert.equal(await jsonString("/bili/notice/detail"), "详情第一行\n第二行");

  const saveSuggestions = await adminCall("/admin/api/config", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({ suggestions: "BV1GJ411x7h7\nBV1xx411c7mD" })
  });
  assert.equal(saveSuggestions.status, 200);
  assert.equal(await jsonString("/bili/sgsfrmdrk"), "BV1GJ411x7h7|BV1xx411c7mD");

  // 反馈列表、标记处理、删除
  const listRes = await adminCall("/admin/api/feedback?type=feedback&status=all", { headers: authHeaders });
  assert.equal(listRes.status, 200);
  const listData = await listRes.json();
  assert.ok(listData.items.length >= 2);
  const first = listData.items[0];
  assert.equal(first.status, "pending");
  assert.ok(first.key.startsWith("feedback:"));

  const updateRes = await adminCall("/admin/api/feedback/update", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({ key: first.key, status: "resolved", adminNote: "已定位问题" })
  });
  assert.equal(updateRes.status, 200);
  const updated = await updateRes.json();
  assert.equal(updated.item.status, "resolved");
  const stored = JSON.parse(await env.KARIBILI_KV.get(first.key));
  assert.equal(stored.status, "resolved");
  assert.equal(stored.adminNote, "已定位问题");
  assert.ok(stored.handledAt);

  const resolvedRes = await adminCall("/admin/api/feedback?type=feedback&status=resolved", { headers: authHeaders });
  const resolvedData = await resolvedRes.json();
  assert.ok(resolvedData.items.some(item => item.key === first.key));

  const crashRes = await adminCall("/admin/api/feedback?type=crash&status=all", { headers: authHeaders });
  const crashData = await crashRes.json();
  assert.ok(crashData.items.some(item => item.type === "crash" && item.subject.includes("崩溃日志")));

  const deleteRes = await adminCall("/admin/api/feedback/delete", {
    method: "POST",
    headers: authHeaders,
    body: JSON.stringify({ key: first.key })
  });
  assert.equal(deleteRes.status, 200);
  assert.equal(await env.KARIBILI_KV.get(first.key), null);

  // 没有 KV 时管理接口写操作返回 503
  const noKvEnv = { ADMIN_PASSWORD: "test-admin-pass" };
  const noKvLogin = await worker.fetch(new Request(base + "/admin/api/login", loginBody("test-admin-pass")), noKvEnv);
  const noKvToken = (await noKvLogin.json()).token;
  const noKvSave = await worker.fetch(new Request(base + "/admin/api/config", {
    method: "POST",
    headers: { "content-type": "application/json", "authorization": "Bearer " + noKvToken },
    body: JSON.stringify({ notice: "x" })
  }), noKvEnv);
  assert.equal(noKvSave.status, 503);
}

console.log("All Worker tests passed.");
