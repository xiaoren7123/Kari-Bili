# 咔哩喵哩自建 API（Cloudflare Worker）

咔哩喵哩自建的 Cloudflare Worker 辅助服务（极验页、更新检查、推荐、反馈、统计、皮肤等）。B 站视频、评论、用户接口仍然直连 `api.bilibili.com`，不在这里。

## 已实现的接口

| 接口 | 作用 | 返回内容 |
| --- | --- | --- |
| `/` | 连通性检查（App 调用） | `OK`；浏览器直接访问会跳转到 `/admin` |
| `/health` | 健康检查 | `OK` |
| `/admin` | 图形化管理台 | HTML（内嵌在 `worker.js` 中） |
| `/bili/notice` | 首页公告 | 文本（JSON 字符串格式，兼容 App 的 `apiFixed()`） |
| `/bili/notice/detail` | 公告详情 | 文本，留空时 App 自动显示首页公告 |
| `/bili/newver` | 版本检查 | `版本号\|构建号`，如 `1.0.0\|1351` |
| `/bili/newver/note` | 更新说明 | 文本 |
| `/bili/sgsfrmdrk` | 推荐列表 | `BV号\|BV号` |
| `/bili/feedback/<base64>` | 接收普通反馈 | 反馈编号，如 `FB-20261231-A1B2C3` |
| `/bili/crashfeedback/<base64>` | 接收崩溃反馈（支持 POST multipart 文件） | 反馈编号 |
| `/analyze/add/<名称>` | 启动次数统计 | `Success` |
| `/apns/devtoken/add/<App>/<类型>/<Token>` | 登记 APNs Token | `Success` |
| `/geetest?gt=...&challenge=...` | 登录极验验证页 | HTML，验证通过后回调 `drkbili://logincap?...` |
| `/karibili/install.html` | 更新安装页 | HTML，显示版本并给出下载/安装按钮 |
| `/karibili/res/skin/<路径>` | 皮肤下载 | zip 文件 |

## 图形化管理台

部署新版 `worker.js` 后，浏览器打开：

- `https://xiaoren827.iskaribiliapi.dpdns.org/admin`（或直接打开根域名，会自动跳转）
- 管理台包含 5 个页面：**版本发布**（版本号、构建号、更新说明、IPA 下载地址、OTA 清单地址）、**公告管理**（首页公告与公告详情）、**反馈处理**（普通反馈/崩溃反馈、状态筛选、处理备注、删除）、**推荐视频**、**运行概览**。
- App 的「发现新版本」提示来自 `/bili/newver`、`/bili/newver/note`：在「版本发布」保存新版本后，App 下次检查更新就会显示新版本提示，无需重新部署 Worker。当前 App 没有接入 Apple 远程推送，所以不会向设备发系统推送通知。

### 首次使用：设置管理员密码

1. Cloudflare 控制台 → Worker `karibili-api` → **Settings / 设置** → **Variables and Secrets / 变量和密钥**。
2. 添加一个类型为 **Secret / 密钥** 的变量：
   - 名称：`ADMIN_PASSWORD`
   - 值：你自己设定的管理员密码
3. 保存并部署（Deploy）。如果同时还没绑定 `KARIBILI_KV`，也要在 **Bindings / 绑定** 里添加 KV 命名空间，变量名 `KARIBILI_KV`；否则管理台只能读取默认配置，无法保存版本/公告，也无法保存反馈处理结果。
4. 打开 `/admin` 输入密码登录。登录令牌保存在浏览器 localStorage，有效期 7 天；修改 `ADMIN_PASSWORD` 会让之前所有登录立即失效。

管理接口（均需 `Authorization: Bearer <token>`，登录接口除外）：

| 接口 | 方法 | 作用 |
| --- | --- | --- |
| `/admin/api/login` | POST | 用 `ADMIN_PASSWORD` 换取管理令牌 |
| `/admin/api/overview` | GET | 配置、KV 状态、启动统计、反馈数量、APNs Token 数量 |
| `/admin/api/config` | GET/POST | 读取/保存版本、公告、推荐、安装地址配置 |
| `/admin/api/feedback` | GET | 反馈列表，支持 `type=feedback|crash`、`status=`、`cursor=` |
| `/admin/api/feedback/update` | POST | 更新反馈状态与管理备注 |
| `/admin/api/feedback/delete` | POST | 删除反馈 |

管理台页面源码在 `admin.html`，构建时内嵌进 `worker.js` 的 `ADMIN_HTML` 常量。改了 `admin.html` 后运行 `node sync-admin.mjs` 重新内嵌，再部署 `worker.js`（Cloudflare 控制台仍然只需要粘贴 `worker.js` 一个文件）。

## 部署（网页控制台，最简单）

1. 登录 <https://dash.cloudflare.com/>，左侧进入 **Workers & Pages**。
2. 点 **Create** → 选 **Start with Hello World**（或「从 Hello World 开始」），Worker 名字填 `karibili-api`。
3. 点 **Edit code**，把 `worker.js` 的全部内容粘贴进去，覆盖原来的示例代码，然后 **Deploy**。
4. 部署完成后会得到一个 `https://karibili-api.你的子域.workers.dev` 地址。
5. 把地址填到客户端 `CodeExt.swift` 里的 `KariBiliAPI.baseURL`（末尾不要加 `/`）。

`KariBiliAPI.baseURL` 是客户端唯一的接口地址（当前为 `https://xiaoren827.iskaribiliapi.dpdns.org`），上面所有接口、极验页、安装页和皮肤都会走这个 Worker，不再回退到其他服务。

## 修改公告、版本、推荐视频、安装包地址

推荐用上面的图形化管理台修改（绑定 `KARIBILI_KV` 后即时生效，不用重新部署）。也可以直接改 `worker.js` 顶部的 `CONFIG` 再点一次 Deploy：

```js
const CONFIG = {
  notice: "欢迎使用咔哩喵哩自建服务",
  noticeDetail: "公告详情，可留空",
  latestVersion: "1.0.0",
  latestBuild: "1351",
  releaseNote: "当前已是最新版本。",
  suggestions: "BV1xx|BV1yy",
  ipaUrl: "",       // 例如 https://你的存储/KariBili.ipa
  manifestUrl: ""   // 例如 https://你的存储/manifest.plist（OTA 在线安装用）
};
```

更新安装页 `/karibili/install.html` 会显示当前版本号，并根据 `ipaUrl` / `manifestUrl` 生成「下载安装包」和「在线安装」按钮；两个都没填时会显示配置提示。

## 可选：绑定 KV（保存反馈、Token，并支持不重新部署直接改内容）

不绑定 KV 也能用，但反馈、崩溃反馈、启动统计、APNs Token 只会打印到 Worker 日志里，不会保存；公告、版本、安装包地址也只能改 `worker.js` 后重新部署。

1. Cloudflare 控制台 → **Storage & Databases** → **KV** → 创建一个命名空间，例如 `karibili-kv`。
2. 回到刚创建的 Worker → **Settings** → **Bindings** → 添加 **KV namespace**，变量名填 **`KARIBILI_KV`**，选择刚建的命名空间，保存并重新部署。
3. 绑定后，可在 KV 里直接新增这些键来热更新内容（不用重新部署）：
   - `config:notice`
   - `config:noticeDetail`
   - `config:latestVersion`
   - `config:latestBuild`
   - `config:releaseNote`
   - `config:suggestions`
   - `config:ipaUrl`
   - `config:manifestUrl`

反馈记录保存在 `feedback:<编号>`，崩溃反馈保存在 `crash:<编号>`，启动统计在 `stats:<名称>`，APNs Token 在 `apns:<App>:<Token>`。

## 皮肤下载说明

Worker 会优先读取 R2 绑定 `KARIBILI_ASSETS` 里的皮肤文件（键为 `karibili/res/skin/<路径>`），没有绑定或没有命中时，自动从公开的 B 站装扮存档仓库 `KimmyXYC/bilibili-skin` 拉取并缓存到 Cloudflare 边缘。

App 内置的 359 个皮肤里，这个公开存档能匹配到 **158 个**（含 2 个改名映射）；其余 201 个目前没有可用的公开文件。如果你手里有剩下的皮肤 zip，可以：

1. 在 Cloudflare 控制台创建一个 R2 存储桶。
2. 在 Worker 的 **Settings → Bindings** 里绑定为变量 `KARIBILI_ASSETS`。
3. 按 `karibili/res/skin/12周年夏日狂欢/12周年夏日狂欢_package.zip` 这样的键上传 zip 文件，Worker 会优先返回 R2 里的版本，不需要重新部署代码。

## 本地测试

需要 Node.js 18+：

```bash
cd cloudflare-worker
node test.mjs
```
