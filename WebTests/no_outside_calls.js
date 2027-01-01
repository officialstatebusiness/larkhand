'use strict';
// Camera privacy, checked in a real browser page:  node Larkhand/WebTests/no_outside_calls.js
//
// The hand-tracking bundle (Web/vendor/mediapipe/vision_bundle.mjs) has usage logging built in: about once a minute
// it posts counts to an address outside this computer. The app stops that with the page rule it serves with every
// file (WebTracker.swift, "Content-Security-Policy"). This runs the app's own camera worker (Web/vision-worker.js)
// twice, side by side, on a local server, and reads one blank picture:
//   1. with no page rule: the post is tried (shows the check can see it);
//   2. with the app's rule, read from WebTracker.swift: hand tracking still starts and reads the picture, the post is
//      refused by the rule (the browser's own report says which rule), and nothing leaves the computer.
// Every request to another computer is answered here with an empty reply and listed, so nothing is ever sent out.
//
// Needs the engine and the hand model, which are not kept in git. Either have them in Web/vendor, or point
// HAND_VENDOR at a folder laid out the same way (a mediapipe folder and a models folder). Without them it says SKIP and checks only the rule's text.
// Takes about 70 seconds: the bundle waits a minute before its first post.
const http = require('http'), fs = require('fs'), path = require('path');
const HERE = path.join(__dirname, '..'), WEB = path.join(HERE, 'Web');
const VENDOR = path.resolve(process.env.HAND_VENDOR || path.join(WEB, 'vendor'));
const NEEDED = ['mediapipe/vision_bundle.mjs', 'mediapipe/wasm/vision_wasm_internal.js', 'mediapipe/wasm/vision_wasm_internal.wasm', 'models/gesture_recognizer.task'];
const WAIT = 75000;

let good = 0, bad = 0;
const check = (name, ok, detail) => { if (ok) { good++; console.log('ok   ' + name); } else { bad++; console.log('FAIL ' + name + (detail !== undefined ? '  ' + JSON.stringify(detail) : '')); } };
const finish = () => { console.log(`\n${good} passed, ${bad} failed`); process.exit(bad ? 1 : 0); };

// the rule exactly as the app serves it
const swift = fs.readFileSync(path.join(HERE, 'Larkhand', 'Gestures', 'WebTracker.swift'), 'utf8');
const found = swift.match(/"Content-Security-Policy":\s*"([^"]+)"/);
const RULE = found ? found[1] : '';
const part = (rule, name) => (rule.split(';').map((s) => s.trim()).find((s) => s.split(/\s+/)[0] === name) || '').split(/\s+/).slice(1);
console.log('== Camera privacy: the hand-tracking bundle sends nothing out');
console.log('rule: ' + RULE);
check('the app serves a page rule', RULE.length > 0);
check('the rule allows nothing by default', part(RULE, 'default-src').join(' ') === "'none'", part(RULE, 'default-src'));
const conn = part(RULE, 'connect-src');
check('the rule lets the page and its workers talk only to the app itself', conn.length > 0 && conn.every((s) => s === 'kv:' || s === "'self'"), conn);

const missing = NEEDED.filter((f) => !fs.existsSync(path.join(VENDOR, f)));
if (missing.length) { console.log('SKIP the browser checks: not in ' + VENDOR + ': ' + missing.join(', ')); finish(); }

// a local stand for the app's kv: scheme: kv: becomes this server, and the browser's reports of refused requests come back here
const STAND_RULE = RULE.replace(/\bkv:/g, "'self'") + '; report-uri /__report';
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm' };
const reports = [];
const stand = (withRule) => http.createServer((q, r) => {
  const url = decodeURIComponent(q.url.split('?')[0]);
  if (url === '/__report') {
    let d = ''; q.on('data', (c) => { d += c; });
    q.on('end', () => { try { const j = JSON.parse(d); reports.push(j['csp-report'] || j); } catch (e) { reports.push({ raw: d.slice(0, 200) }); } r.writeHead(204); r.end(); });
    return;
  }
  const rest = url;
  let file = null, body;
  if (rest === '/check.html') body = Buffer.from('<!doctype html><title>check</title>');
  else {
    const base = rest.startsWith('/vendor/') ? VENDOR : WEB, inner = rest.startsWith('/vendor/') ? rest.slice('/vendor'.length) : rest;
    file = path.join(base, path.normalize(inner));
    if (!file.startsWith(base + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) { r.writeHead(404); return r.end(); }
    body = fs.readFileSync(file);
  }
  const head = { 'Content-Type': types[path.extname(rest)] || 'application/octet-stream' };
  if (withRule) head['Content-Security-Policy'] = STAND_RULE;
  r.writeHead(200, head); r.end(body);
});
const listen = (server) => new Promise((done) => server.listen(0, '127.0.0.1', () => done(server.address().port)));

// starts the app's camera worker in a page, lets it load, and gives it one blank picture
async function run(context, port) {
  const outside = [];
  await context.route('**/*', (route) => {
    const u = new URL(route.request().url());
    if (u.hostname === '127.0.0.1') return route.continue();
    outside.push(route.request().method() + ' ' + u.pathname + ' (on another computer; answered here, not sent)');
    return route.fulfill({ status: 204 });
  });
  const page = await context.newPage();
  await page.goto(`http://127.0.0.1:${port}/check.html`);
  const seen = await page.evaluate(() => new Promise((done) => {
    const w = new Worker('vision-worker.js'), log = [];
    const stop = setTimeout(() => done(log.concat('no answer in 60 s')), 60000);
    w.onmessage = (e) => {
      log.push(e.data.type + (e.data.message ? ': ' + e.data.message : ''));
      if (e.data.type === 'ready') {
        const c = new OffscreenCanvas(640, 480); c.getContext('2d').fillRect(0, 0, 640, 480);
        const pic = c.transferToImageBitmap(); w.postMessage({ type: 'picture', bitmap: pic, at: 1000 }, [pic]);
      }
      if (['result', 'failed', 'bad'].includes(e.data.type)) { clearTimeout(stop); done(log); }
    };
    w.postMessage({ type: 'load', delegate: 'CPU', face: false });
  }));
  return { page, outside, seen };
}

(async () => {
  // two stands side by side: every file served with the app's rule, or with none
  const openStand = stand(false), appStand = stand(true), openPort = await listen(openStand), appPort = await listen(appStand);
  const { chromium } = require('playwright');
  const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {});
  try {
    const [open, app] = await Promise.all([run(await browser.newContext(), openPort), run(await browser.newContext(), appPort)]);
    check('with no rule, hand tracking starts and reads a picture', open.seen.includes('ready') && open.seen.includes('result'), open.seen);
    check("with the app's rule, hand tracking starts and reads a picture", app.seen.includes('ready') && app.seen.includes('result'), app.seen);
    const refused = () => reports.filter((x) => /^https?:/.test(x['blocked-uri'] || '') && !(x['blocked-uri'] || '').includes('127.0.0.1'));
    for (let t = 0; t < WAIT && (open.outside.length === 0 || refused().length === 0); t += 500) await new Promise((r) => setTimeout(r, 500));
    console.log('with no rule, tried: ' + JSON.stringify(open.outside));
    console.log("with the app's rule, refused: " + JSON.stringify(refused().map((x) => ({ to: new URL(x['blocked-uri']).pathname + ' (another computer)', rule: x['effective-directive'] || x['violated-directive'], from: (x['source-file'] || '').replace(/^https?:\/\/127\.0\.0\.1:\d+\//, '') }))));
    check('with no rule, the bundle tries to post to another computer within a minute', open.outside.some((s) => s.startsWith('POST ')), open.outside);
    check("with the app's rule, the browser refuses that post (connect-src)", refused().some((x) => /connect-src/.test(x['effective-directive'] || x['violated-directive'] || '')), reports);
    check("with the app's rule, nothing at all goes to another computer", app.outside.length === 0, app.outside);
  } catch (e) { check('ran', false, String(e && e.stack || e).split('\n').slice(0, 3).join(' | ')); }
  await browser.close(); openStand.close(); appStand.close(); finish();
})();
