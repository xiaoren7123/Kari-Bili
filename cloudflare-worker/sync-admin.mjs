// 把 admin.html 内嵌进 worker.js 的 ADMIN_HTML 常量，方便单文件粘贴部署。
// 修改 admin.html 后运行：node sync-admin.mjs
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const dir = path.dirname(fileURLToPath(import.meta.url));
const htmlPath = path.join(dir, "admin.html");
const workerPath = path.join(dir, "worker.js");

const html = fs.readFileSync(htmlPath, "utf8");
let worker = fs.readFileSync(workerPath, "utf8");
const start = worker.indexOf("const ADMIN_HTML = ");
const endMarker = ";\n\nfunction jsonResponse";
const end = start >= 0 ? worker.indexOf(endMarker, start) : -1;
if (start < 0 || end < 0) {
  throw new Error("worker.js 中找不到 ADMIN_HTML 常量位置");
}
worker = worker.slice(0, start) + "const ADMIN_HTML = " + JSON.stringify(html) + ";" + worker.slice(end + 1);
fs.writeFileSync(workerPath, worker);
console.log("已把 admin.html 内嵌到 worker.js（" + Buffer.byteLength(html, "utf8") + " 字节）");
