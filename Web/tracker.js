/* The connector between Larkhand and its hand tracking (gestures.js and vision-worker.js). */
'use strict';
const video = document.querySelector('video'), ink = document.querySelector('canvas').getContext('2d');
let worker, machine, body = null, last = -1, began = 0, using = 'GPU';
let tally = { looks: 0, hands: 0, strays: 0, ms: 0, since: 0 };
let mouth = null;      /* the optional open-mouth click (face-extras.js) */
let shapes = false;    /* send the hand's joints, for shapes taught in the app */
let eyes = null, lesson = null;      /* optional eye pointing (eyes.js): reading, or learning from dots */
let rests = false;                   /* eye pointing rests while the head is turned away */
let swipes = null;                   /* the optional swipe reader (swipes.js), when one is plugged in */
let tryout = null;                   /* a reader of its own while practising swipes */
const send = m => window.webkit.messageHandlers.kv.postMessage(m);
const fail = text => send({ error: String(text).slice(0, 160) });

/* A hidden frame that answers like a worker, for web engines whose workers have no graphics (Linux). */
const drawsOn = canvas => { try { return !!canvas.getContext('webgl2'); } catch (e) { return false; } };
const needsFrame = !drawsOn(new OffscreenCanvas(1, 1)) && drawsOn(document.createElement('canvas'));
function frameWorker() {
  const frame = document.createElement('iframe'), waiting = [];
  let open = false;
  const hear = e => { if (e.source === frame.contentWindow && it.onmessage) it.onmessage(e); };
  const it = { onmessage: null, onerror: null,
    postMessage(m, move) { if (open) frame.contentWindow.postMessage(m, '*', move || []); else waiting.push([m, move]); },
    terminate() { removeEventListener('message', hear); frame.remove(); } };
  frame.onload = () => { open = true; waiting.splice(0).forEach(w => it.postMessage(w[0], w[1])); };
  addEventListener('message', hear);
  frame.hidden = true; frame.src = 'vision-frame.html';
  document.body.append(frame);
  return it;
}

/* cfg: {reach, face, check}. check loads the models on a blank picture and leaves the camera alone. */
async function start(cfg, delegate) {
  const r = cfg.reach;
  /* cfg.extras: the optional switches (hand-extras.js); with all off the reader is the reader itself */
  machine = YM.handExtras.wrap(YM.gestures.create, Object.assign({ aimBox: { left: 0.5 - r * 0.4, right: 0.5 + r * 0.4, top: 0.42 - r * 0.36, bottom: 0.42 + r * 0.36 } }, cfg.extras));
  mouth = cfg.extras && cfg.extras.mouth ? YM.faceExtras.clicker() : null;
  shapes = !!(cfg.extras && cfg.extras.shapes);
  swipes = cfg.extras && cfg.extras.swipe && YM.swipes ? YM.swipes.create({ aspect: 0.75 }) : null;
  rests = !!(cfg.extras && cfg.extras.away);
  eyes = cfg.eyes ? YM.eyes.reader(cfg.eyes, rests) : null;
  /* how much nearer or farther is one zoom step, if the hand's own travel was taught */
  if (cfg.extras && cfg.extras.zoomStep) YM.handExtras.timing.zoomStep = cfg.extras.zoomStep;
  if (!cfg.check && !video.srcObject) {
    try { video.srcObject = await navigator.mediaDevices.getUserMedia({ video: { width: 640, height: 480 }, audio: false }); await video.play(); }
    catch (e) { return fail('camera: ' + e.name); }
  }
  using = delegate || 'GPU';
  if (worker) worker.terminate();
  worker = needsFrame ? frameWorker() : new Worker('vision-worker.js');
  const broken = why => { worker.terminate(); if (delegate === 'CPU') fail(why); else start(cfg, 'CPU'); };
  worker.onerror = e => broken(e.message || 'tracking thread stopped');
  worker.onmessage = async e => {
    const m = e.data;
    if (m.type === 'failed' || m.type === 'bad') return broken(m.message);
    if (m.type === 'ready' && cfg.check) {
      const blank = new OffscreenCanvas(640, 480); blank.getContext('2d').fillRect(0, 0, 640, 480);
      const bitmap = blank.transferToImageBitmap();
      return worker.postMessage({ type: 'picture', bitmap, at: performance.now() }, [bitmap]);
    }
    if (m.type === 'ready') { send({ ready: delegate }); return look(); }
    if (m.type !== 'result') return;
    if (cfg.check) {
      /* the reading of one look is run too, so a mistake in it shows without a camera */
      try { began = performance.now(); step(m); } catch (error) { return fail('reading the hand: ' + error.message); }
      return send({ checked: delegate, ms: Math.round(m.ms) });
    }
    try { step(m); } catch (error) { return fail('reading the hand: ' + error.message); }
    report(m); setTimeout(look, Math.max(0, 30 - (performance.now() - began)));
  };
  worker.postMessage({ type: 'load', delegate: delegate || 'GPU', face: cfg.face });
  delegate = delegate || 'GPU';
}
const still = new OffscreenCanvas(640, 480).getContext('2d');
async function look() {
  if (video.readyState < 2 || video.currentTime === last) return setTimeout(look, 8);
  last = video.currentTime; began = performance.now();
  /* WebKit can hand the graphics processor a black picture straight from a video; a plain canvas first avoids it */
  still.drawImage(video, 0, 0, 640, 480);
  const bitmap = still.canvas.transferToImageBitmap();
  worker.postMessage({ type: 'picture', bitmap, at: began }, [bitmap]);
}
function step(m) {
  if (m.pose !== undefined) body = m.pose;
  const points = m.hand.landmarks && m.hand.landmarks[0], g = m.hand.gestures && m.hand.gestures[0] && m.hand.gestures[0][0];
  /* every hand counts: the menu's "is it on my arm" filter is only counted, so it cannot hide the dots */
  const mine = !!points;
  if (points && YM.gestures.arm(points, body) === null) tally.strays++;
  const hand = mine ? { points, world: m.hand.worldLandmarks && m.hand.worldLandmarks[0], gesture: g ? g.categoryName : '', score: g ? g.score : 0 } : null;
  const seen = machine.feed(hand, began);
  ink.clearRect(0, 0, 640, 480); ink.fillStyle = seen.pinched ? '#fc0' : '#3f6';
  if (mine) points.forEach(p => ink.fillRect(p.x * 640 - 4, p.y * 480 - 4, 8, 8));
  let head = null;
  const f = m.face;      /* 1 nose tip, 33 and 263 outer eye corners, 152 chin */
  if (f) {
    const eyes = { x: (f[33].x + f[263].x) / 2, y: (f[33].y + f[263].y) / 2 };
    head = { yaw: -Math.atan((f[1].x - eyes.x) / Math.abs(f[263].x - f[33].x)), pitch: Math.atan((f[1].y - eyes.y) / (f[152].y - eyes.y || 1)),
      roll: Math.atan2((f[263].y - f[33].y) * 480, (f[263].x - f[33].x) * 640) };
  }
  let acts = seen.acts;
  if (swipes) acts = swiped(acts, larkhandWay(swipes.feed(hand, began), hand, !!seen.aim), seen.pinched, seen.armed !== false);
  /* practising: the hand and what Larkhand would have read there. Only while the practice screen is up */
  const trial = tryout ? { hand, way: seen.pinched ? null : larkhandWay(tryout.feed(hand, began), hand, !!seen.aim) } : null;
  if (mouth) {
    const gape = f ? YM.faceExtras.gape(f, video.videoHeight / video.videoWidth || 0.75) : null;
    if (mouth(gape, began)) acts = acts.concat('mouth');
    /* an opening mouth moves the chin, which the head pointer reads: it holds still meanwhile */
    if (gape > YM.faceExtras.T.closed) head = null;
  }
  let gaze = null;
  if (lesson) { if (lesson.feed(f, began)) send({ looked: true }); }
  else if (eyes) gaze = eyes(f);
  /* fingers up: the index and middle tips well above the wrist */
  const upright = !!points && points[8].y < points[0].y - 0.12 && points[12].y < points[0].y - 0.15;
  const joints = shapes && mine && m.hand.worldLandmarks && m.hand.worldLandmarks[0];
  /* how big the hand looks, wrist to middle knuckle: the same measure the zoom uses */
  const span = mine ? Math.hypot(points[0].x - points[9].x, points[0].y - points[9].y) : null;
  send({ trial, span, gaze, shape: joints ? joints.flatMap(p => [p.x, p.y, p.z]) : null, hand: !!mine, upright, pose: seen.pose, acts, aim: seen.aim, pinched: seen.pinched, point: seen.point, armed: seen.armed !== false, head, t: began / 1000 });
}
/* Every five seconds: how it is really going (numbers only, no pictures). */
function report(m) {
  tally.looks++; tally.ms += m.ms; if (m.hand.landmarks && m.hand.landmarks.length) { tally.hands++; }
  if (!tally.since) tally.since = began;
  if (began - tally.since < 5000) return;
  const px = new OffscreenCanvas(32, 24).getContext('2d'); px.drawImage(video, 0, 0, 32, 24);
  const d = px.getImageData(0, 0, 32, 24).data; let light = 0; for (let i = 0; i < d.length; i += 4) light += d[i] + d[i + 1] + d[i + 2];
  send({ stats: using + ' looks=' + tally.looks + ' withHand=' + tally.hands + ' strays=' + tally.strays + ' msPerLook=' + Math.round(tally.ms / tally.looks)
    + ' picture=' + video.videoWidth + 'x' + video.videoHeight + ' brightness=' + Math.round(light / (32 * 24 * 3)) });
  tally = { looks: 0, hands: 0, strays: 0, ms: 0, since: began };
}
/* While a pointer is showing, only a clearly open hand can swipe. */
function larkhandWay(way, hand, pointing) { return pointing && !(hand && hand.gesture === 'Open_Palm') ? null : way; }
function practise(on) { tryout = on && YM.swipes ? YM.swipes.create({ aspect: 0.75 }) : null; }
/* A plugged-in reader's left and right take the place of the built-in flicks. Pinched, a flick still scrolls. */
function swiped(acts, way, pinched, armed) {
  if (pinched) return acts;
  const rest = acts.filter(a => a !== 'left' && a !== 'right');
  return armed && (way === 'left' || way === 'right') ? rest.concat('swipe' + way) : rest;
}
function lookAt(x, y) { lesson = lesson || YM.eyes.calibration(); lesson.look(x, y, performance.now()); }
function stopLearning() { lesson = null; }
function learnEyes() {
  if (!lesson) return;
  const r = lesson.learn();
  lesson = null;
  if (r.good) eyes = YM.eyes.reader(r.model, rests);
  send({ learned: r.model, good: r.good });
}
function note(text) { document.getElementById('note').textContent = text; }
