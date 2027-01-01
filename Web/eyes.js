/* Looking to point, for the Mac app: learns from a few dots where your eyes mean, then reads it. Uses face.js.
   Only numbers: no picture is kept. */
window.YM = window.YM || {};
(function (YM) {
  'use strict';
  var SETTLE = 900,     /* time to find a new dot before it counts */
      LOOKS = 20, BLINK = 0.12,
      /* the head's turn and nod: looking away is well outside what they were during the lesson */
      AWAY = [{ i: 2, least: 0.12 }, { i: 3, least: 0.10 }],
      BACK = 0.6;       /* once away, come this much nearer before it counts again */

  function outside(seen, f, share) {
    return AWAY.some(function (a, k) {
      var low = seen[k][0], high = seen[k][1], margin = Math.max(a.least, (high - low) / 2) * share;
      return f[a.i] < low - margin || f[a.i] > high + margin;
    });
  }

  function open(points) { var f = YM.face.features(points, 'eyes'); return f && f[4] >= BLINK ? f : null; }

  function calibration() {
    var samples = [], spot = null, from = 0, got = 0;
    return {
      look: function (x, y, now) { spot = { x: x, y: y }; from = now + SETTLE; got = 0; },
      /* true once, when this dot has been looked at enough */
      feed: function (points, now) {
        var f = spot && now >= from ? open(points) : null;
        if (!f) return false;
        samples.push({ f: f, x: spot.x, y: spot.y });
        if (++got < LOOKS) return false;
        spot = null;
        return true;
      },
      learn: function () {
        var model = YM.face.fit(samples);
        if (model) model.seen = AWAY.map(function (a) {
          var v = samples.map(function (s) { return s.f[a.i]; });
          return [Math.min.apply(null, v), Math.max.apply(null, v)];
        });
        return { model: model, good: YM.face.good(model) };
      }
    };
  }

  /* feed(points) is where you look, in screen shares, or null (no face, a blink, or, when rests is asked for,
     the head turned away) */
  function reader(model, rests) {
    var at = null, gone = false;
    return function (points) {
      var f = open(points);
      if (!f) return null;
      if (rests && model.seen) {
        gone = outside(model.seen, f, gone ? BACK : 1);
        if (gone) return null;
      }
      var to = YM.face.apply(model, f);
      if (!at) at = to;
      var far = Math.hypot(to.x - at.x, to.y - at.y), ease = Math.max(0.08, Math.min(0.7, far * 1.8));
      at = { x: at.x + (to.x - at.x) * ease, y: at.y + (to.y - at.y) * ease };
      return at;
    };
  }

  YM.eyes = { calibration: calibration, reader: reader };
})(window.YM);
