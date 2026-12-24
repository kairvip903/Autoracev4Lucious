#!/bin/bash
# Cai / cap nhat Lucious Web Control (cong 8090). Khong dung vao /opt/lucious-hop. Chay lai bao nhieu lan cung duoc.
set -e
[ "$(id -u)" = 0 ] || { echo "Chay bang root: sudo bash lucious-web-setup.sh"; exit 1; }
NODE=$(command -v node || true)
[ -n "$NODE" ] || { echo "Khong thay node"; exit 1; }
"$NODE" -e 'process.exit(+process.versions.node.split(".")[0]>=18?0:1)' || { echo "Can Node 18 tro len, dang la $("$NODE" -v)"; exit 1; }
D=${LW_DIR:-/opt/lucious-web}; mkdir -p "$D"; chmod 700 "$D"
cat > "$D/server.js" <<'LUCIOUS_EOF'
// Lucious Web Control · không cần npm install · node server.js
// Script (KaitunRaceV4) -> POST /sync   |   Web -> /login, /state, /cfg, /cmd
"use strict";
const http = require("http"), fs = require("fs"), path = require("path"), crypto = require("crypto");
const PORT = Number(process.env.PORT) || 8090;
const HOST = process.env.HOST || "0.0.0.0";
const VERIFY = process.env.VERIFY_URL || "http://127.0.0.1:8080/verify"; // server key đang chạy sẵn
const DATA = process.env.DATA || path.join(__dirname, "data.json");
const PROXY = process.env.TRUST_PROXY === "1"; // chỉ bật khi đứng sau Caddy / Nginx
const HTML = fs.readFileSync(path.join(__dirname, "index.html"));

const RACES = ["Human", "Mink", "Fishman", "Skypiea", "Ghoul", "Cyborg"];
const FLAGS = ["AutoV4", "UpgradeV3", "PullLever", "FinishTrain", "AutoTrial", "WinPvP", "BuyGear", "AutoGear", "StackTrain", "TurnRace",
  "AutoRace", "AutoRaid", "HopMoon", "HopTrial"];
const CMDS = ["hop", "moon", "rejoin", "race", "done", "undone"];
const MAX_ACC = 30, REVERIFY = 6 * 3600e3, KEEP = 14 * 86400e3, ONLINE = 35e3;

const sha = s => crypto.createHash("sha256").update(String(s)).digest("hex");
const rid = () => crypto.randomBytes(24).toString("hex");
const now = () => Date.now();
const str = (v, n) => (typeof v === "string" ? v : v == null ? "" : String(v)).replace(/[\u0000-\u001f]/g, " ").slice(0, n);
const num = (v, a, b, d) => { v = Number(v); return Number.isFinite(v) ? Math.min(b, Math.max(a, v)) : d; };

// db.rooms[hash(key)] = {at, accts:{uid:{...}}} · db.saved[hash(hwid|uid)] = cfg (key 24h đổi thì cài đặt vẫn còn)
let db = { rooms: {}, saved: {} };
try { const d = JSON.parse(fs.readFileSync(DATA, "utf8")); if (d && d.rooms) db = { rooms: d.rooms, saved: d.saved || {} }; } catch (e) {}
for (const k of ["rooms", "saved"]) db[k] = Object.assign(Object.create(null), db[k]);
let dirty = false;
function flush() {
  if (!dirty) return;
  dirty = false;
  try { fs.writeFileSync(DATA + ".tmp", JSON.stringify(db), { mode: 0o600 }); fs.renameSync(DATA + ".tmp", DATA); } catch (e) { console.error("ghi data lỗi:", e.message); }
}
setInterval(flush, 5000).unref();
setInterval(() => {
  const t = now();
  for (const k in db.rooms) if (t - db.rooms[k].at > KEEP) { delete db.rooms[k]; dirty = true; }
  for (const k in db.saved) if (t - (db.saved[k].at || 0) > 60 * 86400e3) { delete db.saved[k]; dirty = true; }
  for (const [k, s] of webTok) if (t > s.exp) webTok.delete(k);
  for (const [k, h] of hits) if (t > h.t) hits.delete(k);
}, 600e3).unref();
for (const s of ["SIGINT", "SIGTERM"]) process.on(s, () => { flush(); process.exit(0); });

const webTok = new Map(), accTok = new Map(), hits = new Map();
function limit(id, max, ms) {
  const t = now(); let h = hits.get(id);
  if (!h || t > h.t) hits.set(id, h = { n: 0, t: t + ms });
  return ++h.n > max;
}
function cleanCfg(c, base) {
  c = c && typeof c === "object" ? c : {};
  const o = Object.assign({ role: "main", order: RACES.slice(0, 4).concat(["Ghoul", "Cyborg"]), off: [], flags: {}, gfx: 2, fps: 60, hopDelay: 3 }, base);
  o.flags = Object.assign({}, o.flags);
  // màu Gear chính mỗi tộc: red / blue = khách tự chọn, không có = để script chọn
  o.gears = Object.assign({}, o.gears);
  if (c.gears && typeof c.gears === "object") for (const r of RACES) { const g = c.gears[r]; if (g === "red" || g === "blue") o.gears[r] = g; else if (g === "auto") delete o.gears[r]; }
  if (c.role === "main" || c.role === "support") o.role = c.role;
  if (Array.isArray(c.order)) {
    const l = [...new Set(c.order.filter(r => RACES.includes(r)))];
    o.order = l.concat(RACES.filter(r => !l.includes(r)));
  }
  if (Array.isArray(c.off)) o.off = [...new Set(c.off.filter(r => RACES.includes(r)))];
  if (c.flags && typeof c.flags === "object") for (const k of FLAGS) if (typeof c.flags[k] === "boolean") o.flags[k] = c.flags[k];
  for (const k of FLAGS) if (typeof o.flags[k] !== "boolean") o.flags[k] = k !== "HopMoon";
  if ("gfx" in c) o.gfx = Math.round(num(c.gfx, 0, 3, o.gfx));
  if ("fps" in c) o.fps = Math.round(num(c.fps, 15, 240, o.fps));
  if ("hopDelay" in c) o.hopDelay = Math.round(num(c.hopDelay, 0, 60, o.hopDelay));
  return o;
}
function cleanSt(s) {
  s = s && typeof s === "object" ? s : {};
  const done = Array.isArray(s.done) ? s.done.filter(r => RACES.includes(r)).slice(0, 6) : [];
  return { race: str(s.race, 20), ver: str(s.ver, 6), next: str(s.next, 20), gear: num(s.gear, 0, 5, 0), frag: num(s.frag, 0, 1e12, 0), beli: num(s.beli, 0, 1e15, 0),
    lv: num(s.lv, 0, 1e5, 0), sea: num(s.sea, 0, 9, 0), fps: num(s.fps, 0, 999, 0), ping: num(s.ping, 0, 99999, 0), players: num(s.players, 0, 100, 0),
    phase: str(s.phase, 16), text: str(s.text, 160), note: str(s.note, 160), textEn: str(s.textEn, 160), noteEn: str(s.noteEn, 160), up: num(s.up, 0, 1e9, 0), done };
}
async function verifyKey(b) {
  const nonce = crypto.randomBytes(16).toString("hex");
  const r = await fetch(VERIFY, { method: "POST", headers: { "Content-Type": "application/json" }, signal: AbortSignal.timeout(12000),
    body: JSON.stringify({ key: b.key, hwid: b.hwid, user: b.user, device: b.device, nonce }) });
  if (r.status !== 200) return "busy";
  const d = await r.json();
  return d && d.ok === true ? "ok" : "bad";
}
const MOVED = "Key đã đổi. Đăng nhập lại bằng key mới đang dán trong script";
// Khách đổi key: acc (cùng máy + cùng acc) đã chạy bằng key mới thì gỡ khỏi phòng của key cũ
function leaveOld(room, uid, own) {
  for (const k in db.rooms) {
    if (k === room) continue;
    const a = db.rooms[k].accts, x = Object.prototype.hasOwnProperty.call(a, uid) && a[uid];
    if (x && x.own === own) { delete a[uid]; db.rooms[k].moved = now(); dirty = true; }
  }
}
// Phòng cũ chỉ tính là đã đổi key khi không còn acc nào đang chạy bằng key đó
const isMoved = R => !!R.moved && !Object.values(R.accts).some(a => now() - (a.seen || 0) < 120e3);
// Dọn 1 lần lúc khởi động: các phòng bị bỏ lại từ trước bản này, giữ acc ở phòng chạy gần nhất
{
  const best = new Map();
  const each = f => { for (const k in db.rooms) for (const u of Object.keys(db.rooms[k].accts)) f(k, u, db.rooms[k].accts[u]); };
  each((k, u, a) => { const o = best.get(a.own + u); if (!o || (a.seen || 0) > o.seen) best.set(a.own + u, { k, seen: a.seen || 0 }); });
  each((k, u, a) => { if (best.get(a.own + u).k !== k) { delete db.rooms[k].accts[u]; db.rooms[k].moved = now(); dirty = true; } });
}
const pending = new Map();
async function sync(b, ip) {
  let s = typeof b.tok === "string" && accTok.get(b.tok);
  if (!s) {
    const key = str(b.key, 200).trim(), hwid = str(b.hwid, 200), uid = str(b.uid, 20), user = str(b.user, 40);
    if (!key || !hwid || !/^\d{1,20}$/.test(uid) || !/^\w{1,40}$/.test(user)) return [400, { err: "bad" }];
    if (limit("v" + ip, 30, 60e3)) return [429, { err: "slow" }];
    const pk = sha(key + "|" + hwid + "|" + uid);
    let p = pending.get(pk);
    if (!p) { p = verifyKey({ key, hwid, user, device: str(b.device, 80) }).catch(() => "busy").finally(() => pending.delete(pk)); pending.set(pk, p); }
    const v = await p;
    if (v === "busy") return [503, { err: "verify" }];
    if (v !== "ok") return [403, { err: "key" }];
    const room = sha(key), own = sha(hwid + "|" + uid);
    const R = db.rooms[room] = db.rooms[room] || { at: now(), accts: {} };
    let A = Object.prototype.hasOwnProperty.call(R.accts, uid) ? R.accts[uid] : null;
    if (!A || A.own !== own) {
      if (!A && Object.keys(R.accts).length >= MAX_ACC) return [403, { err: "full" }];
      const old = db.saved[own];
      A = R.accts[uid] = { own, name: user, rev: now(), cfg: cleanCfg(old ? null : b.cur, old ? old.cfg : null), cmds: [], n: 0 };
    }
    A.name = user;
    leaveOld(room, uid, own);
    s = { room, uid, exp: now() + REVERIFY };
    for (const [t, x] of accTok) if (x.room === room && x.uid === uid) accTok.delete(t);
    b.tok = rid();
    accTok.set(b.tok, s);
  }
  const R = db.rooms[s.room], A = R && R.accts[s.uid];
  if (!A || now() > s.exp) { accTok.delete(b.tok); return [401, { err: "tok" }]; }
  const t = now();
  R.at = t; delete R.moved; A.seen = t; A.job = str(b.job, 40); A.place = str(b.place, 20); A.st = cleanSt(b.st); A.ack = num(b.rev, 0, 1e15, 0); dirty = true;
  const cmds = A.cmds.filter(c => t - c.at < 120e3);
  A.cmds = []; // giao đúng 1 lần: lệnh hop không được lặp lại sau khi sang server mới
  const team = [];
  for (const id in R.accts) {
    const x = R.accts[id];
    if (id !== s.uid && t - (x.seen || 0) < 90e3) team.push({ name: x.name, role: x.cfg.role, job: x.job, place: x.place, race: x.st && x.st.race });
  }
  return [200, { tok: b.tok, rev: A.rev, cfg: b.rev === A.rev ? undefined : A.cfg, cmds, team }];
}
function view(R) {
  const t = now();
  return Object.keys(R.accts).map(id => {
    const a = R.accts[id];
    return { uid: id, name: a.name, on: t - (a.seen || 0) < ONLINE, ago: Math.round((t - (a.seen || 0)) / 1000), cfg: a.cfg, st: a.st || {}, job: a.job, got: a.ack === a.rev, wait: a.cmds.length };
  }).sort((a, b) => (b.on - a.on) || (a.cfg.role > b.cfg.role ? 1 : a.cfg.role < b.cfg.role ? -1 : a.name.localeCompare(b.name)));
}
function web(p, b, ip, tok) {
  if (p === "/login") {
    if (limit("l" + ip, 12, 60e3)) return [429, { err: "Thử quá nhiều lần, chờ 1 phút" }];
    const room = sha(str(b.key, 200).trim());
    if (!db.rooms[room]) return [404, { err: "Chưa thấy key này. Chạy script bằng key này trước, chờ khoảng 15 giây rồi đăng nhập lại" }];
    if (isMoved(db.rooms[room])) return [404, { err: MOVED }];
    const t = rid();
    webTok.set(t, { room, exp: now() + 7 * 86400e3 });
    return [200, { tok: t }];
  }
  const w = webTok.get(tok), R = w && now() < w.exp && db.rooms[w.room];
  if (!R) return [401, { err: "Phiên hết hạn, đăng nhập lại" }];
  if (p !== "/logout" && isMoved(R)) { webTok.delete(tok); return [401, { err: MOVED }]; }
  if (limit("w" + tok, 240, 60e3)) return [429, { err: "Thao tác quá nhanh" }];
  if (p === "/logout") { webTok.delete(tok); return [200, {}]; }
  if (p === "/state") return [200, { accts: view(R) }];
  const ids = (Array.isArray(b.uids) ? b.uids : []).map(String).filter(u => Object.prototype.hasOwnProperty.call(R.accts, u)).slice(0, MAX_ACC);
  if (!ids.length) return [400, { err: "Chưa chọn acc" }];
  if (p === "/cfg") {
    for (const u of ids) {
      const a = R.accts[u];
      a.cfg = cleanCfg(b.cfg, a.cfg);
      a.rev = Math.max(now(), a.rev + 1);
      db.saved[a.own] = { at: now(), cfg: a.cfg };
    }
    dirty = true;
    return [200, { accts: view(R) }];
  }
  if (p === "/cmd") {
    if (!CMDS.includes(b.type)) return [400, { err: "Lệnh lạ" }];
    if ((b.type === "done" || b.type === "undone") && !RACES.includes(b.race)) return [400, { err: "Tộc lạ" }];
    for (const u of ids) {
      const a = R.accts[u];
      a.cmds = a.cmds.filter(c => now() - c.at < 120e3 && !(c.type === b.type && c.race === b.race)).slice(-9);
      a.cmds.push({ id: ++a.n, type: b.type, race: b.race, at: now() });
    }
    return [200, { accts: view(R) }];
  }
  if (p === "/remove") {
    for (const u of ids) if (now() - (R.accts[u].seen || 0) > ONLINE) delete R.accts[u];
    dirty = true;
    return [200, { accts: view(R) }];
  }
  return [404, { err: "404" }];
}
const SEC = { "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store",
  "Content-Security-Policy": "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'" };
http.createServer((q, r) => {
  const p = (q.url || "/").split("?")[0];
  const send = (c, o) => { if (!r.headersSent) { r.writeHead(c, Object.assign({ "Content-Type": "application/json; charset=utf-8" }, SEC)); r.end(JSON.stringify(o)); } };
  if (q.method === "GET") {
    if (p === "/") { r.writeHead(200, Object.assign({ "Content-Type": "text/html; charset=utf-8" }, SEC)); return r.end(HTML); }
    if (p === "/health") return send(200, { ok: true });
    return send(404, { err: "404" });
  }
  if (q.method !== "POST") return send(405, { err: "405" });
  const ip = (PROXY && String(q.headers["x-forwarded-for"] || "").split(",").pop().trim()) || q.socket.remoteAddress || "?";
  if (limit("ip" + ip, 900, 60e3)) return send(429, { err: "slow" });
  const parts = []; let size = 0;
  q.on("data", d => { size += d.length; if (size > 16384) { send(413, { err: "big" }); q.destroy(); } else parts.push(d); });
  q.on("error", () => {});
  q.on("end", async () => {
    try {
      const b = JSON.parse(Buffer.concat(parts).toString("utf8") || "{}");
      if (!b || typeof b !== "object" || Array.isArray(b)) return send(400, { err: "json" });
      const [c, o] = p === "/sync" ? await sync(b, ip) : web(p, b, ip, String(q.headers["x-tok"] || ""));
      send(c, o);
    } catch (e) { if (!(e instanceof SyntaxError)) console.error(e); send(e instanceof SyntaxError ? 400 : 500, { err: "server" }); }
  });
}).listen(PORT, HOST, () => console.log("Lucious Web Control chạy ở cổng " + PORT));
LUCIOUS_EOF
cat > "$D/index.html" <<'LUCIOUS_EOF'
<!doctype html>
<html lang="vi"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#000"><title>Lucious · Điều khiển Race V4</title>
<style>
:root{--ac:#e4e4e2;--dim:#96969a;--card:#0c0c0d;--line:#202022;--line2:#303034;--ok:#4ade80;--warn:#f0b35a;--bad:#ff6b5e;--mono:ui-monospace,Menlo,Consolas,monospace}
*{margin:0;padding:0;box-sizing:border-box}
html{-webkit-text-size-adjust:100%;color-scheme:dark}
body{background:#000;color:#f5f5f5;font:15px/1.5 -apple-system,"Segoe UI",Roboto,sans-serif;min-height:100vh}
button,input,select{font:inherit;color:inherit}
button{cursor:pointer;border:0;background:none;-webkit-tap-highlight-color:transparent}
:focus-visible{outline:2px solid var(--ac);outline-offset:2px}
[hidden]{display:none!important}
.wrap{max-width:1060px;margin:0 auto;padding:18px 16px calc(90px + env(safe-area-inset-bottom))}
header{display:flex;align-items:center;justify-content:space-between;margin-bottom:18px}
.brand{font-weight:700;font-size:17px}.brand span{color:var(--dim);font-weight:400}
.btn{min-height:44px;padding:0 16px;border-radius:11px;border:1px solid var(--line2);background:#121214;font-weight:600;font-size:14px}
.btn:active{background:#1c1c1f}.btn:disabled{opacity:.4;cursor:default}
.btn.fill{background:var(--ac);color:#000;border-color:var(--ac)}
.btn.red{color:var(--bad)}
.hb{display:flex;gap:8px}.lang{min-width:52px;padding:0 12px}
dialog{margin:auto;width:min(620px,calc(100vw - 24px));max-height:88vh;background:#0c0c0d;color:inherit;border:1px solid var(--line2);border-radius:16px;padding:16px}dialog::backdrop{background:rgba(0,0,0,.75)}
dialog textarea{width:100%;height:46vh;margin:10px 0 12px;background:#050505;color:#dcdcda;border:1px solid var(--line2);border-radius:11px;padding:12px;font:12.5px/1.6 var(--mono);resize:none;white-space:pre}
.dg{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.login{max-width:400px;margin:12vh auto 0}
.login h1{font-size:26px;line-height:1.2;margin-bottom:8px}.login p{color:var(--dim);margin-bottom:18px}
.login input{width:100%;height:50px;border-radius:11px;border:1px solid var(--line2);background:#09090a;padding:0 14px;font-size:16px;margin-bottom:10px}
.login .btn{width:100%;height:50px}.err{color:var(--bad);font-size:14px;margin-top:12px;min-height:20px}
.accs{display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));gap:10px;margin-bottom:22px}
.acc{text-align:left;padding:13px 14px;border:1px solid var(--line);border-radius:14px;background:var(--card);min-width:0}
.acc.sel{border-color:var(--ac)}
.acc .n{display:flex;align-items:center;gap:8px;font-weight:600}.acc .n b{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:600}
.dot{width:8px;height:8px;border-radius:50%;background:#555;flex:none}.on .dot{background:var(--ok)}
.role{margin-left:auto;font-size:12px;color:var(--dim);flex:none}
.acc .s{font-size:13px;color:var(--dim);margin-top:5px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.cols{display:grid;grid-template-columns:1fr 1fr;gap:16px;align-items:start}
@media(max-width:780px){.cols{grid-template-columns:1fr}}
.col{display:grid;gap:16px;min-width:0}
.card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:16px;min-width:0}
h2{font-size:16px;margin-bottom:4px}.hint{font-size:13px;color:var(--dim);margin-bottom:12px}
.stat{font-size:18px;font-weight:600;line-height:1.35;overflow-wrap:anywhere}
.nums{display:grid;grid-template-columns:repeat(4,1fr);gap:12px 8px;margin-top:14px}
.nums div{min-width:0}.nums small{display:block;color:var(--dim);font-size:12px}.nums b{font:600 15px var(--mono);font-variant-numeric:tabular-nums;white-space:nowrap}
.acts{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:16px}
.race{display:flex;align-items:center;gap:6px;min-height:52px;border-top:1px solid var(--line);background:var(--card)}
.race:first-child{border-top:0}.race.drag{background:#19191c;position:relative;z-index:2}
.grip{width:32px;height:44px;color:#66666c;touch-action:none;cursor:grab;flex:none;font-size:18px}
.no{width:20px;font:600 14px var(--mono);color:var(--dim);flex:none}
.rn{flex:1;min-width:0;font-weight:600}.rn u{text-decoration:none}.rn small{display:block;font-weight:400;font-size:12px;color:var(--dim)}
.race.off .rn{color:#6d6d72;font-weight:400}.race.done .rn small{color:var(--ok)}.race.now .rn small{color:var(--warn)}
.sm{width:38px;height:44px;border-radius:9px;flex:none;color:#c9c9cc;font-size:16px}.sm:disabled{opacity:.2}
.chk{min-width:58px;height:34px;padding:0 9px;border-radius:9px;border:1px solid var(--line2);font-size:13px;color:var(--dim)}
.race.done .chk{color:var(--ok);border-color:#2b5a3b}
.sw{display:flex;align-items:center;gap:12px;min-height:50px;width:100%;text-align:left;border-top:1px solid var(--line)}
.sw:first-of-type{border-top:0}.sw span{flex:1}.sw small{display:block;color:var(--dim);font-size:12.5px;line-height:1.35}
.sw i,.tg{width:44px;height:26px;border-radius:13px;background:#38383d;position:relative;flex:none;transition:background .18s}
.sw i:after,.tg:after{content:"";position:absolute;left:3px;top:3px;width:20px;height:20px;border-radius:50%;background:#fff;transition:transform .18s}
[aria-checked=true] i,.tg[aria-checked=true]{background:#30a14e}[aria-checked=true] i:after,.tg[aria-checked=true]:after{transform:translateX(18px)}
.seg{display:grid;grid-template-columns:repeat(var(--c),1fr);border:1px solid var(--line2);border-radius:11px;overflow:hidden;margin-bottom:14px}
.seg button{min-height:46px;font-size:13.5px;padding:4px 6px;line-height:1.25;border-left:1px solid var(--line2);color:#c2c2c6}
.seg button:first-child{border-left:0}.seg button[aria-pressed=true]{background:var(--ac);color:#000;font-weight:600}
.f{display:flex;align-items:center;justify-content:space-between;gap:12px;min-height:48px;border-top:1px solid var(--line)}
.gs{flex-wrap:nowrap}.gs .rn{flex:0 1 auto;min-width:0}.gs select{min-width:0;flex:0 1 230px;width:230px;text-overflow:ellipsis}.gd{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:9px}.gd.red{background:#ff5f57}.gd.blue{background:#4c9dff}
.f select{height:40px;border-radius:9px;border:1px solid var(--line2);background:#121214;padding:0 10px}
.empty{color:var(--dim);padding:30px 0}
.bar{position:fixed;left:0;right:0;bottom:0;padding:11px 16px calc(11px + env(safe-area-inset-bottom));background:#0a0a0b;border-top:1px solid var(--line2);font-size:14px;color:var(--dim);display:flex;gap:12px;align-items:center;justify-content:center}
.bar.ok{color:var(--ok)}.bar.bad{color:var(--bad)}
@media(max-width:480px){.rn u{display:none}.sm{width:30px}.grip{width:24px}.no{width:16px}.race{gap:4px}.chk{min-width:48px;padding:0 6px}}
@media(prefers-reduced-motion:reduce){*{transition:none!important}}
</style></head><body><div class="wrap">
<header><div class="brand">Lucious <span>Race V4</span></div><div class="hb"><button class="btn lang" id="lang"></button><button class="btn" id="out" hidden></button></div></header>
<form class="login" id="login"><h1 id="lh"></h1><p id="lp"></p>
<input id="key" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="Key Lucious" aria-label="Key Lucious"><button class="btn fill" id="lb"></button><div class="err" id="lerr" role="alert"></div></form>
<main id="app" hidden><div class="accs" id="accs"></div><div id="detail"></div></main></div>
<dialog id="dlg" aria-labelledby="dt"><h2 id="dt"></h2><div class="hint" id="dh" style="margin:0"></div><textarea id="dx" readonly spellcheck="false" aria-labelledby="dt"></textarea><div class="dg"><button class="btn fill" id="dc"></button><button class="btn" id="dd"></button><button class="btn" id="dq"></button></div></dialog>
<div class="bar" id="bar" role="status" hidden></div>
<script>
"use strict";
const $=s=>document.querySelector(s);let lang=(navigator.language||"vi").slice(0,2)==="vi"?"vi":"en";try{lang=localStorage.getItem("lrl")||lang}catch(e){}
const t=(v,e)=>lang==="en"?e:v,RN=()=>({Human:"Human",Mink:"Mink <u>("+t("Thỏ","Rabbit")+")</u>",Fishman:"Fishman <u>("+t("Cá","Shark")+")</u>",Skypiea:"Skypiea <u>("+t("Thiên thần","Angel")+")</u>",Ghoul:"Ghoul",Cyborg:"Cyborg"});
const ER={"Key đã đổi. Đăng nhập lại bằng key mới đang dán trong script":"Your key has changed. Sign in again with the new key used in your script","Thử quá nhiều lần, chờ 1 phút":"Too many tries, wait a minute","Chưa thấy key này. Chạy script bằng key này trước, chờ khoảng 15 giây rồi đăng nhập lại":"This key has not been seen yet. Run the script with it first, wait about 15 seconds, then sign in again","Phiên hết hạn, đăng nhập lại":"Session expired, sign in again","Thao tác quá nhanh":"Too many changes, slow down","Chưa chọn acc":"No account selected"},er=m=>t(m,ER[m]||m);
const FL=()=>[["UpgradeV3",t("Tự lên V2, V3","Upgrade to V2, V3")],["PullLever",t("Tự gạt cần","Pull the lever"),t("Lấy Blue Gear rồi gạt cần Temple of Time","Gets the Blue Gear, then pulls the Temple of Time lever")],["FinishTrain",t("Tự luyện tập","Finish training")],["AutoTrial",t("Tự vào Trial","Enter Trials")],["WinPvP",t("Tự thắng PvP sau Trial","Win the PvP after Trials")],["BuyGear",t("Tự mua Gear","Buy Gears")],["AutoGear",t("Tự lắp Gear","Equip Gears")],["StackTrain",t("Gộp luyện tập với Trial","Combine training with Trials")],["TurnRace",t("Tự bật tộc V3 / V4","Activate race V3 / V4")],["AutoRace",t("Tự đổi tộc theo thứ tự","Change race in order"),t("Quay tộc tốn 3.000 Fragments mỗi lần","Each reroll costs 3,000 Fragments")],["AutoRaid",t("Raid khi thiếu Fragments","Raid when short of Fragments")],["HopTrial",t("Đổi server khi Trial / gạt cần","Hop servers for Trials / lever")],["HopMoon",t("Đổi server tìm rằm","Hop servers for full moon")]];
const GF=()=>[t("Giữ nguyên","Unchanged"),t("Tắt hiệu ứng","No effects"),t("Chỉ còn nhân vật","Characters only"),t("Tắt hình","Screen off")],GH=()=>[t("Không đụng vào đồ hoạ.","Graphics are left alone."),t("Tắt ánh sáng, bóng, hạt, vệt chiêu.","Turns off lights, shadows, particles and trails."),t("Ẩn cả map và hiệu ứng, chỉ thấy người chơi và quái.","Hides the map and effects. Only players and enemies stay visible."),t("Ngừng vẽ 3D, màn hình trắng hoặc đen. Nhẹ nhất khi treo máy.","Stops drawing 3D, so the screen goes blank. Lightest option for AFK.")];
const GR={Human:["blue","Limit Break","Psycho"],Mink:["blue","Whirlwind","Lightning Cloak"],Fishman:["red","Whirlpool","Leviathan's Armor"],Skypiea:["blue","King's Rule","Prince of the Skies"],Ghoul:["red","Domain Expansion","Blood Siphon"],Cyborg:["red","Aftershock","Energy Control"]},gn=(r,g)=>(g==="blue"?t("Xanh","Blue"):t("Đỏ","Red"))+" · "+GR[r][g==="blue"?1:2];
let tok="",A=[],cur=null,all=false,busy=0,timer,poll,dragging=false,last="";
try{tok=localStorage.getItem("lrc")||""}catch(e){}
const esc=s=>String(s==null?"":s).replace(/[&<>"']/g,c=>"&#"+c.charCodeAt(0)+";");
const kf=n=>n>=1e9?(n/1e9).toFixed(1)+"B":n>=1e6?(n/1e6).toFixed(1)+"M":n>=1e4?(n/1e3).toFixed(1)+"K":String(n||0);
const ago=s=>s<60?s+t(" giây","s"):s<3600?Math.floor(s/60)+t(" phút"," min"):s<86400?Math.floor(s/3600)+t(" giờ"," h"):Math.floor(s/86400)+t(" ngày"," d");
function bar(m,c){const b=$("#bar");b.hidden=!m;b.textContent=m||"";b.className="bar "+(c||"")}
async function api(p,b){const r=await fetch(p,{method:"POST",headers:{"Content-Type":"application/json","x-tok":tok},body:JSON.stringify(b||{})});const d=await r.json().catch(()=>({}));
 if(r.status===401&&p!=="/login"){leave();$("#lerr").textContent=er(d.err);throw Error(er(d.err))}if(!r.ok)throw Error(d.err?er(d.err):t("Lỗi ","Error ")+r.status);return d}
function leave(){tok="";try{localStorage.removeItem("lrc")}catch(e){}clearInterval(poll);A=[];cur=null;last="";$("#app").hidden=$("#out").hidden=true;$("#login").hidden=false;bar()}
async function enter(){$("#login").hidden=true;$("#app").hidden=$("#out").hidden=false;await load();clearInterval(poll);if(tok)poll=setInterval(()=>{if(!document.hidden)load()},3000)}
async function load(){if(busy||dragging)return;const n=++seq;try{const d=await api("/state");if(n===seq&&!busy&&!dragging)take(d.accts);if($("#bar").classList.contains("bad"))bar()}catch(e){if(tok)bar(t("Mất kết nối web, đang thử lại","Connection lost, retrying"),"bad")}}
let seq=0;
function take(l){A=l;if(!A.find(a=>a.uid===cur))cur=A[0]?A[0].uid:null;draw()}
const tx=s=>(lang==="en"&&s.textEn)||s.text||"",me=()=>A.find(a=>a.uid===cur),ids=()=>all?A.map(a=>a.uid):[cur];
function push(patch){const a=me();if(!a)return;const own="role"in patch;for(const u of own?[cur]:ids()){const x=A.find(z=>z.uid===u);Object.assign(x.cfg,patch,patch.flags?{flags:Object.assign({},x.cfg.flags,patch.flags)}:{},patch.gears?{gears:Object.assign({},x.cfg.gears,patch.gears)}:{})}
 busy++;seq++;draw();bar(t("Đang lưu…","Saving…"));const u=own?[cur]:ids();
 api("/cfg",{uids:u,cfg:patch}).then(d=>{busy--;if(!busy)take(d.accts);bar(u.length>1?t("Đã lưu cho "+u.length+" acc","Saved for "+u.length+" accounts"):t("Đã lưu","Saved"),"ok");clearTimeout(timer);timer=setTimeout(bar,2500)}).catch(e=>{busy--;if(tok){bar(t("Chưa lưu được: ","Not saved: ")+e.message,"bad");load()}})}
function cmd(type,race){busy++;seq++;api("/cmd",{uids:race?[cur]:ids(),type,race}).then(d=>{busy--;take(d.accts);const a=me();bar(a&&!a.on?t("Acc đang offline, lệnh hết hạn sau 2 phút","Account is offline, the command expires in 2 minutes"):t("Đã gửi lệnh, script nhận trong khoảng 8 giây","Sent, the script picks it up within about 8 seconds"),"ok");clearTimeout(timer);timer=setTimeout(bar,3500)}).catch(e=>{busy--;if(tok)bar(e.message,"bad")})}
const sw=(k,x,h,v)=>`<button class="sw" role="switch" aria-checked="${!!v}" data-f="${k}"><span>${x}${h?`<small>${h}</small>`:""}</span><i></i></button>`;
function draw(){
 $("#accs").innerHTML=A.map(a=>`<button class="acc ${a.on?"on":""} ${a.uid===cur?"sel":""}" data-u="${a.uid}" aria-pressed="${a.uid===cur}"><div class="n"><i class="dot"></i><b>${esc(a.name)}</b><span class="role">${a.cfg.role==="support"?t("Phụ","Support"):t("Chính","Main")}</span></div><div class="s">${a.on?esc((a.st.race||"?")+" "+(a.st.gear||0)+"/5 · "+tx(a.st)):"Offline "+ago(a.ago)}</div></button>`).join("");
 const a=me(),D=$("#detail");if(!a){D.innerHTML='<p class="empty">'+t("Chưa có acc nào. Chạy script trong game, acc sẽ tự hiện ở đây.","No accounts yet. Run the script in game and they show up here.")+'</p>';last="";return}
 const s=a.st,c=a.cfg,dn=s.done||[],act=document.activeElement,fk=act&&act.closest&&act.closest("#detail")&&(act.dataset.k||act.dataset.f);
 const n=(l,v)=>`<div><small>${l}</small><b>${esc(v)}</b></div>`;let no=0;
 const h=`<div class="cols"><div class="col"><section class="card"><div class="hint">${esc(a.name)} · ${a.on?t("đang chạy","running"):"offline "+ago(a.ago)}${a.on&&!a.got?t(" · đang chờ script nhận cài đặt"," · waiting for the script to apply settings"):""}</div><div class="stat">${esc(c.flags.AutoV4?(tx(s)||t("Chưa có trạng thái","No status yet")):t("Đang dừng","Stopped"))}</div>${s.note?`<div class="hint" style="margin:6px 0 0">${esc((lang==="en"&&s.noteEn)||s.note)}</div>`:""}
<div class="nums">${n(t("Tộc","Race"),s.race||"?")}${n("Gear",(s.gear||0)+"/5")}${n("Fragments",kf(s.frag))}${n("Beli",kf(s.beli))}${n("Level",s.lv||0)}${n("Sea",s.sea||"?")}${n("FPS",s.fps||0)}${n("Ping",(s.ping||0)+"ms")}</div>
<div class="acts"><button class="btn ${c.flags.AutoV4?"red":"fill"}" data-k="run">${c.flags.AutoV4?t("Dừng","Stop"):t("Chạy","Run")}</button><button class="btn" data-c="moon">${t("Tìm server rằm","Find full moon")}</button><button class="btn" data-c="hop">${t("Đổi server","Hop server")}</button><button class="btn" data-c="rejoin">${t("Vào lại game","Rejoin")}</button><button class="btn" style="grid-column:1/-1" data-k="exp">${t("Xuất config","Export config")}</button></div></section>
<section class="card"><h2>${t("Thứ tự up V4","V4 race order")}</h2><div class="hint">${t('Kéo hoặc bấm mũi tên. Làm xong tộc này mới sang tộc kế. Tộc đã up từ trước thì bấm "Xong" để bỏ qua.','Drag or use the arrows. Each race is finished before the next starts. Press "Done" to skip a race you already finished.')}</div><div id="races">
${c.order.map((r,i)=>{const off=c.off.includes(r),d=dn.includes(r),now=s.race===r;if(!off)no++;return`<div class="race ${off?"off":""} ${d?"done":now?"now":""}" data-r="${r}"><button class="grip" aria-label="${t("Kéo","Drag")} ${r}" tabindex="-1">≡</button><span class="no">${off?"–":no}</span><span class="rn">${RN()[r]}<small>${off?t("Không làm","Skipped"):d?t("Đã đủ 5/5","Done 5/5"):now?t("Đang làm ","Working ")+(s.gear||0)+"/5":s.next===r?t("Kế tiếp","Next"):""}</small></span><button class="chk" data-k="d${r}" data-done="${d?0:1}">${d?t("Bỏ","Undo"):t("Xong","Done")}</button><button class="sm" data-k="u${r}" data-mv="-1" aria-label="${t("Đưa lên","Move up")} ${r}" ${i?"":"disabled"}>▲</button><button class="sm" data-k="w${r}" data-mv="1" aria-label="${t("Đưa xuống","Move down")} ${r}" ${i<5?"":"disabled"}>▼</button><button class="tg" role="switch" aria-checked="${!off}" data-k="o${r}" data-off="1" aria-label="${t("Làm tộc","Include")} ${r}"></button></div>`}).join("")}</div>
<button class="btn" style="width:100%;margin-top:12px" data-c="race">${t("Đổi ngay sang tộc đầu tiên chưa xong","Switch to the first unfinished race now")}</button></section>
<section class="card"><h2>${t("Gear từng tộc","Gears per race")}</h2><div class="hint">${t("Màu chọn được 2 Gear (Tier 2), màu còn lại 1 Gear. Để mặc định thì script tự chọn.","The color you pick gets 2 Gears (Tier 2), the other gets 1. Leave it on default and the script picks.")}</div>${c.order.map(r=>{const g=(c.gears||{})[r],v=g==="red"||g==="blue"?g:"auto";return`<label class="f gs"><span class="rn"><i class="gd ${v==="auto"?GR[r][0]:v}"></i>${RN()[r]}</span><select data-gear="${r}">${["auto","blue","red"].map(k=>`<option value="${k}" ${k===v?"selected":""}>${k==="auto"?t("Mặc định","Default")+" ("+gn(r,GR[r][0])+")":gn(r,k)}</option>`).join("")}</select></label>`}).join("")}<div class="hint" style="margin:10px 0 0">${t('Gear đã lắp đủ mà khác màu bạn chọn thì script tới Ancient Clock đổi lại, việc này có thể tốn Fragments. Tộc đã đủ 5/5 và đã sang tộc khác thì không quay lại đổi.','If the Gears are already full and differ from your pick, the script goes to the Ancient Clock to swap one, which may cost Fragments. It does not go back to a race it already finished and left.')}</div></section></div>
<div class="col"><section class="card">${A.length>1?`<button class="sw" role="switch" aria-checked="${all}" data-k="all"><span>${t("Chỉnh tất cả "+A.length+" acc cùng lúc","Edit all "+A.length+" accounts together")}<small>${t("Trừ vai trò chính / phụ và đánh dấu tộc xong","Except the main / support role and done marks")}</small></span><i></i></button>`:""}<div class="f" style="${A.length>1?"":"border:0"}"><span>${t("Vai trò của","Role of")} ${esc(a.name)}</span></div><div class="seg" style="--c:2"><button data-role="main" aria-pressed="${c.role!=="support"}">${t("Acc chính","Main")}</button><button data-role="support" aria-pressed="${c.role==="support"}">${t("Acc phụ","Support")}</button></div><div class="hint" style="margin:0">${t("Acc phụ đi theo server acc chính và nhường thắng PvP. Thứ tự tộc chỉ áp dụng cho acc chính.","Supports follow the main account and let it win the PvP. Race order applies to the main account only.")}</div></section>
<section class="card"><h2>${t("Đồ hoạ","Graphics")}</h2><div class="hint">${GH()[c.gfx]}</div><div class="seg" style="--c:2">${GF().map((g,i)=>`<button data-g="${i}" aria-pressed="${c.gfx===i}" style="${i>1?"border-top:1px solid var(--line2);":""}${i%2?"":"border-left:0"}">${g}</button>`).join("")}</div>
<label class="f">${t("Giới hạn FPS","FPS limit")}<select data-n="fps">${[...new Set([15,20,30,45,60,120,240,c.fps])].sort((x,y)=>x-y).map(v=>`<option ${v===c.fps?"selected":""}>${v}</option>`).join("")}</select></label><label class="f">${t("Chờ trước khi đổi server","Wait before hopping")}<select data-n="hopDelay">${[...new Set([0,3,5,10,20,30,60,c.hopDelay])].sort((x,y)=>x-y).map(v=>`<option value="${v}" ${v===c.hopDelay?"selected":""}>${v} ${t("giây","s")}</option>`).join("")}</select></label></section>
<section class="card"><h2>${t("Chức năng","Features")}</h2>${FL().map(f=>sw(f[0],f[1],f[2],c.flags[f[0]])).join("")}</section>${a.on?"":`<button class="btn red" data-k="rm">${t("Xoá acc này khỏi web","Remove this account from the web")}</button>`}</div></div>`;
 if(h===last)return;if(act&&act.tagName==="SELECT"&&busy===0&&D.contains(act)&&last)return;last=h;D.innerHTML=h;if(fk){const e=D.querySelector(`[data-k="${fk}"],[data-f="${fk}"]`);if(e)e.focus({preventScroll:true})}}
$("#login").onsubmit=async e=>{e.preventDefault();const b=e.target.querySelector("button"),k=$("#key").value.trim();$("#lerr").textContent="";if(!k)return $("#lerr").textContent=t("Nhập key trước đã","Enter your key first");b.disabled=true;try{tok=(await api("/login",{key:k})).tok;try{localStorage.setItem("lrc",tok)}catch(e){}$("#key").value="";await enter()}catch(x){$("#lerr").textContent=x.message==="Failed to fetch"?t("Không kết nối được máy chủ","Cannot reach the server"):x.message}b.disabled=false};
$("#out").onclick=()=>{api("/logout").catch(()=>{});leave()};
$("#accs").onclick=e=>{const b=e.target.closest("[data-u]");if(b){cur=b.dataset.u;last="";draw()}};
$("#detail").onclick=e=>{const b=e.target.closest("button");if(!b)return;const c=me().cfg,d=b.dataset,row=b.closest("[data-r]"),r=row&&row.dataset.r;
 if(d.f)push({flags:{[d.f]:!c.flags[d.f]}});else if(d.c)cmd(d.c);else if(d.k==="exp")exp();else if(d.k==="run")push({flags:{AutoV4:!c.flags.AutoV4}});else if(d.k==="all"){all=!all;draw()}
 else if(d.k==="rm")api("/remove",{uids:[cur]}).then(x=>take(x.accts)).catch(x=>bar(x.message,"bad"));
 else if(d.role)push({role:d.role});else if(d.g)push({gfx:+d.g});else if(d.done)cmd(+d.done?"done":"undone",r);
 else if(d.off)push({off:c.off.includes(r)?c.off.filter(x=>x!==r):c.off.concat(r)});
 else if(d.mv){const o=c.order.slice(),i=o.indexOf(r),j=i+ +d.mv;if(o[j]){[o[i],o[j]]=[o[j],o[i]];push({order:o})}}};
$("#detail").onchange=e=>{const gr=e.target.dataset.gear;if(gr){const v=e.target.value;e.target.blur();push({gears:{[gr]:v}});return}const n=e.target.dataset.n;if(n){const v=+e.target.value;e.target.blur();push({[n]:v})}};
$("#detail").addEventListener("pointerdown",e=>{const g=e.target.closest(".grip");if(!g)return;e.preventDefault();const row=g.closest(".race"),box=row.parentNode;dragging=true;row.classList.add("drag");
 const mv=v=>{const q=[...box.children].filter(x=>x!==row),n=q.find(x=>{const b=x.getBoundingClientRect();return v.clientY<b.top+b.height/2});if(n?row.nextSibling!==n:box.lastChild!==row)box.insertBefore(row,n||null)};
 const up=v=>{removeEventListener("pointermove",mv);removeEventListener("pointerup",up);removeEventListener("pointercancel",up);dragging=false;row.classList.remove("drag");const o=[...box.children].map(x=>x.dataset.r);last="";if(v.type==="pointerup"&&o.join()!==me().cfg.order.join())push({order:o});else draw()};
 addEventListener("pointermove",mv);addEventListener("pointerup",up);addEventListener("pointercancel",up)});
const LD="https://raw.githubusercontent.com/kairvip903/Autoracev4Lucious/main/KaitunRaceV4";
function exp(){const a=me(),c=a.cfg,q=l=>"{"+l.map(x=>JSON.stringify(x)).join(", ")+"}",by=r=>A.filter(x=>(x.cfg.role==="support")===(r==="support")).map(x=>x.name);
 $("#dx").value=`-- Lucious Kaitun Race V4 · ${a.name}
getgenv().LH_Key = "" -- ${t("dán key của bạn","paste your key")}

getgenv().KaitunV4 = {
    Main = ${q(by("main"))},
    Support = ${q(by("support"))},
    RaceOrder = ${q(c.order.filter(r=>!c.off.includes(r)))},
    Gears = {${c.order.filter(r=>/^(red|blue)$/.test((c.gears||{})[r])).map(r=>r+' = "'+c.gears[r]+'"').join(", ")}}, -- ${t("tộc không ghi = mặc định","races left out use the default")}
    Gfx = ${c.gfx}, -- ${GF().map((g,i)=>i+" "+g).join(" · ")}
    FPS = ${c.fps},
    HopDelay = ${c.hopDelay},
    Flags = {
${["AutoV4",...FL().map(f=>f[0])].map(k=>"        "+k+" = "+!!c.flags[k]+",").join("\n")}
    },
}

loadstring(game:HttpGet("${LD}"))()
`;$("#dt").textContent=t("Config của ","Config for ")+a.name;$("#dh").textContent=t("Dán vào executor. Acc nào đã có cài đặt trên web thì web được ưu tiên.","Paste it into your executor. If the web already has settings for an account, the web wins.");
 $("#dc").textContent="Copy";$("#dd").textContent=t("Tải file","Download");$("#dq").textContent=t("Đóng","Close");$("#dlg").showModal();$("#dx").scrollTop=0}
$("#dq").onclick=()=>$("#dlg").close();$("#dlg").onclick=e=>{if(e.target===$("#dlg"))$("#dlg").close()};
$("#dc").onclick=async()=>{const x=$("#dx");let ok=false;try{await navigator.clipboard.writeText(x.value);ok=true}catch(e){x.focus();x.select();x.setSelectionRange(0,x.value.length);try{ok=document.execCommand("copy")}catch(e){}}
 $("#dc").textContent=ok?t("Đã copy","Copied"):t("Giữ để copy","Hold to copy");if(ok)setTimeout(()=>$("#dc").textContent="Copy",1500)};
$("#dd").onclick=()=>{const u=URL.createObjectURL(new Blob([$("#dx").value],{type:"text/plain"})),a=document.createElement("a");a.href=u;a.download="KaitunV4_"+me().name+".lua";a.click();setTimeout(()=>URL.revokeObjectURL(u),5000)};
function paint(){document.documentElement.lang=lang;document.title=t("Lucious · Điều khiển Race V4","Lucious · Race V4 control");$("#lang").textContent=t("EN","VI");$("#lang").setAttribute("aria-label",t("Switch to English","Chuyển sang tiếng Việt"));$("#out").textContent=t("Đăng xuất","Sign out");$("#lh").textContent=t("Điều khiển script từ web","Control the script from the web");$("#lp").textContent=t("Nhập đúng key đang dùng trong script. Phải chạy script trước ít nhất một lần.","Enter the key you use in the script. Run the script at least once first.");$("#lb").textContent=t("Vào","Sign in");$("#lerr").textContent="";last="";if(tok&&A.length)draw()}
$("#lang").onclick=()=>{lang=lang==="en"?"vi":"en";try{localStorage.setItem("lrl",lang)}catch(e){}bar();paint()};
paint();if(tok)enter();
</script></body></html>
LUCIOUS_EOF
"$NODE" --check "$D/server.js"
[ -n "$LW_TEST" ] && { echo "test ok"; exit 0; }
cat > /etc/systemd/system/lucious-web.service <<EOF
[Unit]
Description=Lucious Web Control
After=network-online.target
[Service]
WorkingDirectory=$D
ExecStart=$NODE $D/server.js
Restart=always
RestartSec=3
MemoryMax=300M
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable lucious-web >/dev/null 2>&1
systemctl restart lucious-web
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then ufw allow 8090/tcp >/dev/null; fi
sleep 2
if curl -fs http://127.0.0.1:8090/health >/dev/null; then echo "OK: web chay o http://$(curl -4 -s --max-time 5 ifconfig.me || echo IP-VPS):8090"; else echo "LOI, gui log nay:"; journalctl -u lucious-web -n 20 --no-pager; exit 1; fi
C=$(curl -s -o /dev/null -w '%{http_code}' -XPOST http://127.0.0.1:8080/verify -H 'Content-Type: application/json' -d '{"key":"x","hwid":"x","user":"x","device":"x","nonce":"x"}' || true)
[ "$C" = 200 ] && echo "OK: server key tra loi" || echo "CANH BAO: /verify tra $C, script se khong ket noi duoc web"
