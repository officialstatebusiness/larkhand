/* Swipes from one hand: a flick with one finger or with the open hand, left / right / up / down, the way the
   person sees it. No camera and no model in here.

     window.YM.swipes.create({ aspect }) -> { feed(hand, now) -> 'left'|'right'|'up'|'down'|null, reset() }
     hand: what gestures.js feed() gets ({points, world, gesture, score}) or null. now: milliseconds.

   The idea: a swipe is a quick stroke that STARTS FROM REST. The way back is told from a new swipe by where it
   goes: a stroke back toward the spot the last swipe set off from is a return, unless it carries on past it.

   Lengths are shares of the picture's width (up and down are converted with `aspect`). */
(function (root) {
  'use strict';
  var T = {
    aspect: 0.75,
    restMs: 200,        /* this long in one spot (two looks or more) is rest */
    restR: 0.3,         /* "one spot": within this many hand sizes (never under restMin) */
    restMin: 0.018,
    reach: 1.6,         /* a swipe travels this many hand sizes ... (chosen on the first recording) */
    reachMin: 0.12,     /* ... but never less than this */
    reachMax: 0.187,    /* ... and never needs more than this */
    moveMs: 450,        /* and gets there this soon after leaving the rest spot (chosen on the recording) */
    ratio: 1.25,        /* clearly more sideways than up-down, or the other way about */
    homeMs: 5000,       /* how long the way back is still expected (chosen on the recording) */
    homeNear: 0.7,      /* at rest within this much of a reach of the old spot: home again */
    lostMs: 300,        /* unseen longer than this: rest has to be found again */
    bridgeMs: 550,      /* a hand that was at rest or mid-stroke may be unseen this long (a swift hand blurs),
                           and the time unseen does not count against moveMs. 0: off */
    bridgeOpen: true,   /* only for a hand that was open where it rested: one finger is left as it was */
    shapeShare: 0.7,    /* share of the stroke in which the index must be straight or the hand open */
    edge: 0.04          /* a stroke that starts this near the edge of the picture does not count */
  };
  var BACK = { left: 'right', right: 'left', up: 'down', down: 'up' };

  function d3(a, b) { return Math.hypot(a.x - b.x, a.y - b.y, (a.z || 0) - (b.z || 0)); }
  /* a finger out, or an open hand: a fist and a loosely curled resting hand do not swipe */
  function shapeOk(hand) {
    if (hand.gesture === 'Closed_Fist') return false;
    if (hand.gesture === 'Open_Palm') return true;
    var w = hand.world && hand.world.length >= 21 ? hand.world : hand.points;
    return d3(w[5], w[8]) / (d3(w[5], w[6]) + d3(w[6], w[7]) + d3(w[7], w[8]) || 1) > 0.85;
  }

  /* the three fingers beside the index held out too: an open hand, whether or not it was given that name */
  function openHand(hand) {
    if (hand.gesture === 'Open_Palm') return true;
    var w = hand.world && hand.world.length >= 21 ? hand.world : hand.points;
    return [9, 13, 17].every(function (k) { return d3(w[k], w[k + 3]) / (d3(w[k], w[k + 1]) + d3(w[k + 1], w[k + 2]) + d3(w[k + 2], w[k + 3]) || 1) > 0.85; });
  }

  function create(options) {
    var t = Object.assign({}, T, options || {});
    var buf, anchor, leftAt, seen, ok, all, away, lost, wide = 0;
    function disarm() { anchor = null; buf = []; ok = all = 0; lost = 0; }
    function reset() { disarm(); seen = -1e9; away = null; leftAt = 0; }
    reset();

    function feed(hand, now) {
      var patience = anchor && (!t.bridgeOpen || wide > 0.5) ? Math.max(t.lostMs, t.bridgeMs) : t.lostMs;
      if (!hand || !hand.points || hand.points.length < 21) { if (now - seen > patience) disarm(); return null; }
      if (now - seen > patience) disarm();
      else if (anchor && now - seen > 120) lost += now - seen;
      seen = now;
      var p = hand.points, A = t.aspect;
      var size = Math.hypot(p[9].x - p[0].x, (p[9].y - p[0].y) * A) || 0.001;
      /* the index tip: it moves most in a finger flick, and goes with the hand in an open-hand swipe.
         Mirrored, so the person's right is positive. */
      var at = { t: now, x: 1 - p[8].x, y: p[8].y * A, open: openHand(hand) };
      var near = Math.max(t.restMin, t.restR * size);
      var reach = Math.max(t.reachMin, Math.min(t.reachMax, t.reach * size));
      if (away && now > away.until) away = null;

      /* rest: every look of the last restMs in one spot */
      buf.push(at);
      while (buf.length > 2 && now - buf[1].t >= t.restMs) buf.shift();
      if (buf.length >= 2 && now - buf[0].t >= t.restMs &&
          buf.every(function (q) { return Math.hypot(q.x - at.x, q.y - at.y) <= near; })) {
        var n = buf.length;
        anchor = buf.reduce(function (s, q) { return { x: s.x + q.x / n, y: s.y + q.y / n }; }, { x: 0, y: 0 });
        wide = buf.filter(function (q) { return q.open; }).length / n;
        leftAt = now; ok = all = 0; lost = 0;
        if (away && Math.hypot(anchor.x - away.x, anchor.y - away.y) < t.homeNear * reach) away = null;
        return null;
      }
      if (!anchor) return null;
      var dx = at.x - anchor.x, dy = at.y - anchor.y, far = Math.hypot(dx, dy);
      if (far <= near) { leftAt = now; ok = all = 0; lost = 0; return null; }
      all++; if (shapeOk(hand)) ok++;
      var moving = now - leftAt - lost;
      if (far < reach) { if (moving > t.moveMs) anchor = null; return null; }   /* too slow: a drift */
      if (moving > t.moveMs && !(away && away.going)) { anchor = null; return null; }
      var dir = Math.abs(dx) >= Math.abs(dy) * t.ratio ? (dx > 0 ? 'right' : 'left')
        : Math.abs(dy) >= Math.abs(dx) * t.ratio ? (dy > 0 ? 'down' : 'up') : null;
      if (!dir || ok < all * t.shapeShare) return null;
      if (away && dir === BACK[away.dir]) {
        /* on the way back. A reach beyond the old spot is a swipe of its own; short of that it is not */
        var past = dir === 'right' ? at.x - away.x : dir === 'left' ? away.x - at.x : dir === 'down' ? at.y - away.y : away.y - at.y;
        if (past < reach) { away.going = true; return null; }
      }
      /* against swipes that fire by themselves: not one that set off from the very edge, and a hand that was lost
         for long has to come back open */
      if (anchor.x < t.edge || anchor.x > 1 - t.edge || anchor.y < t.edge * A || anchor.y > (1 - t.edge) * A) return null;
      if (lost > t.lostMs && !at.open) return null;
      away = { dir: dir, x: anchor.x, y: anchor.y, until: now + t.homeMs, going: false };
      anchor = null; buf = [];
      return dir;
    }
    return { feed: feed, reset: reset };
  }

  var api = { create: create, timing: T };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  if (root) { root.YM = root.YM || {}; root.YM.swipes = api; }
})(typeof window !== 'undefined' ? window : null);
