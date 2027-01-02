/*
 * HES HUD Core: an original holographic ring HUD for HES (Assimilis).
 * Layered tick rings, a segmented XP band, six stat gauges, scanners and a voice ring around "H.E.S. / ASSIMILIS".
 * Same control surface as the VPS Core: setGraph, setState, beat, react, pulse, pause, start, setTheme.
 */
(function () {
  'use strict';

  var THEMES = {
    cyan: { main: '79,209,255', soft: '168,233,255', deep: '11,58,85', accent: '255,181,71', bg0: '#06182a', bg1: '#02070e' },
    violet: { main: '192,132,252', soft: '226,200,255', deep: '58,20,85', accent: '255,181,71', bg0: '#170a2a', bg1: '#05020e' },
  };
  var STATS = [
    ['VIT', '61,220,151'], ['STR', '255,92,92'], ['INT', '79,170,255'],
    ['WIS', '170,120,255'], ['CHA', '255,110,190'], ['DSC', '255,190,70'],
  ];
  var TAU = Math.PI * 2;

  function rng(seed) {
    return function () {
      seed = (seed * 1664525 + 1013904223) >>> 0;
      return seed / 4294967296;
    };
  }

  // Where the rings sit when they go around the HES core: room is kept at the sides for readable stats and below for
  // the level line. core.html places the core with the same numbers.
  function frame(w, h) {
    return { cx: w / 2, cy: h / 2 - Math.min(10, h * 0.04), R: Math.max(40, Math.min(h * 0.40, w / 2 - 74)) };
  }

  function mount(host, opts) {
    opts = opts || {};
    var canvas = document.createElement('canvas');
    host.appendChild(canvas);
    var ctx = canvas.getContext('2d');
    var theme = THEMES[opts.theme] || THEMES.cyan;
    var around = !!opts.around; // the HES core of the desktop sits in the middle; this draws the stats around it
    var W = 0, H = 0, DPR = 1, traces = [];
    var running = false, raf = 0, last = performance.now() / 1000, t = 0;
    var S = {
      state: 'idle', level: 1, rank: 'E', xp: 0, stats: {}, quests: 0, questsDone: 0, streak: 0,
      brain: 'AUTO', beat: 0, beatTarget: 0, flash: 0, waves: [], spin: 0, scan: 0, dots: 0,
      ticker: ['SYSTEM ONLINE'],
    };

    function resize() {
      DPR = Math.min(window.devicePixelRatio || 1, 2.5);
      W = host.clientWidth || window.innerWidth;
      H = host.clientHeight || window.innerHeight;
      canvas.width = Math.round(W * DPR);
      canvas.height = Math.round(H * DPR);
      canvas.style.width = W + 'px';
      canvas.style.height = H + 'px';
      buildTraces();
    }

    // Circuit traces running out from the rings to the edges.
    function buildTraces() {
      var r = rng(7), R = Math.min(W, H) * 0.43, cx = W / 2, cy = H / 2;
      traces = [];
      for (var i = 0; i < 26; i++) {
        var a = r() * TAU, d = R * (1.04 + r() * 0.05);
        var x = cx + Math.cos(a) * d, y = cy + Math.sin(a) * d, pts = [[x, y]];
        for (var k = 0; k < 3; k++) {
          var horiz = (k % 2 === 0) === (Math.abs(Math.cos(a)) > 0.5);
          var len = R * (0.12 + r() * 0.35);
          if (horiz) x += Math.cos(a) > 0 ? len : -len; else y += Math.sin(a) > 0 ? len : -len;
          pts.push([x, y]);
        }
        traces.push({ pts: pts, phase: r() * 10, node: r() < 0.6 });
      }
    }

    function c(rgb, a) { return 'rgba(' + rgb + ',' + a + ')'; }

    function ring(cx, cy, r, w, col) {
      ctx.beginPath(); ctx.arc(cx, cy, r, 0, TAU); ctx.lineWidth = w; ctx.strokeStyle = col; ctx.stroke();
    }

    function arc(cx, cy, r, a0, a1, w, col, cap) {
      ctx.beginPath(); ctx.arc(cx, cy, r, a0, a1); ctx.lineWidth = w; ctx.strokeStyle = col;
      ctx.lineCap = cap || 'butt'; ctx.stroke(); ctx.lineCap = 'butt';
    }

    function band(cx, cy, r0, r1, a0, a1, col) {
      ctx.beginPath(); ctx.arc(cx, cy, r1, a0, a1); ctx.arc(cx, cy, r0, a1, a0, true); ctx.closePath();
      ctx.fillStyle = col; ctx.fill();
    }

    function text(s, x, y, size, col, font, spacing, align) {
      ctx.font = font.replace('#', size.toFixed(1) + 'px');
      ctx.fillStyle = col; ctx.textAlign = align || 'center'; ctx.textBaseline = 'middle';
      if ('letterSpacing' in ctx) ctx.letterSpacing = (spacing || 0) + 'px';
      ctx.fillText(s, x, y);
      if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
    }

    // Around the core: one XP ring, one ring of six stat gauges, and the numbers in type you can read at arm's length.
    // Nothing else, so the core stays the thing you see.
    function drawAround() {
      var m = theme.main, soft = theme.soft, f = frame(W, H), cx = f.cx, cy = f.cy, R = f.R;
      var think = S.state === 'thinking', mono = '700 # JetBrainsMono, monospace', top = -Math.PI / 2;
      ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
      ctx.clearRect(0, 0, W, H);

      // XP: a quiet track, filled clockwise from the top.
      var xp = Math.max(0, Math.min(1, S.xp));
      ring(cx, cy, R, 3, c(m, 0.16));
      if (xp > 0) arc(cx, cy, R, top, top + TAU * xp, 3, c(soft, 0.9), 'round');
      if (think) { // one light running round the ring
        arc(cx, cy, R, t * 2.4, t * 2.4 + 0.7, 3, c(theme.accent, 0.9), 'round');
      }

      // The six stats: a gauge each on the ring inside, in the order of the labels beside it.
      var rg = R * 0.9, size = Math.max(11, Math.min(14, R * 0.125));
      STATS.forEach(function (sd, i) {
        var right = i < 3, row = right ? i : 5 - i; // VIT STR INT down the right, WIS CHA DSC back up the left
        var span = TAU / 6, a0 = top + i * span + 0.07, a1 = a0 + span - 0.14;
        var v = S.stats[sd[0]] != null ? S.stats[sd[0]] : 10, frac = Math.max(0.04, Math.min(1, v / 100));
        arc(cx, cy, rg, a0, a1, 4, c(sd[1], 0.16));
        arc(cx, cy, rg, a0, a0 + (a1 - a0) * frac, 4, c(sd[1], 0.95));
        var x = cx + (right ? 1 : -1) * (R + 14), y = cy + (row - 1) * size * 2.3;
        text(sd[0] + ' ' + v.toFixed(0), x, y, size, c(sd[1], 1), mono, 0, right ? 'left' : 'right');
      });

      // Reactions and listening: one soft wave at a time.
      S.waves = S.waves.filter(function (w) { return t - w.at < 1.6; });
      if (S.state === 'listening' && (!S.waves.length || t - S.waves[S.waves.length - 1].at > 1.1)) S.waves.push({ at: t, col: soft });
      S.waves.forEach(function (w) {
        var p = (t - w.at) / 1.6;
        ring(cx, cy, R * (0.45 + p * 0.5), 1.5, c(w.col, 0.45 * (1 - p)));
      });

      var y0 = Math.min(H - size * 0.8, cy + R + size * 1.35);
      text('LV ' + S.level + ' · RANK ' + S.rank + ' · XP ' + Math.round(xp * 100) + '%', cx, y0, size, c(soft, 1), mono, 0);
      if (H - y0 > size * 2.2) {
        text('QUESTS ' + S.questsDone + '/' + S.quests + ' · STREAK ' + S.streak + 'D', cx, y0 + size * 1.5, size * 0.9, c(soft, 0.75), mono, 0);
      }
    }

    function draw() {
      if (around) return drawAround();
      var m = theme.main, soft = theme.soft, deep = theme.deep, amb = theme.accent;
      var cx = W / 2, cy = H / 2, R = Math.min(W, H) * 0.41;
      var st = S.state, think = st === 'thinking', listen = st === 'listening', speak = st === 'speaking';
      var glowBoost = 1 + S.flash * 0.8 + S.beat * 0.4;

      ctx.setTransform(DPR, 0, 0, DPR, 0, 0);

      // Backdrop: deep radial glow, faint grid, circuit traces.
      var g = ctx.createRadialGradient(cx, cy, R * 0.1, cx, cy, Math.max(W, H) * 0.75);
      g.addColorStop(0, theme.bg0); g.addColorStop(1, theme.bg1);
      ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
      ctx.lineWidth = 1; ctx.strokeStyle = c(m, 0.045);
      var step = Math.max(18, R / 9);
      ctx.beginPath();
      for (var gx = cx % step; gx < W; gx += step) { ctx.moveTo(gx, 0); ctx.lineTo(gx, H); }
      for (var gy = cy % step; gy < H; gy += step) { ctx.moveTo(0, gy); ctx.lineTo(W, gy); }
      ctx.stroke();
      traces.forEach(function (tr) {
        ctx.beginPath(); ctx.moveTo(tr.pts[0][0], tr.pts[0][1]);
        for (var i = 1; i < tr.pts.length; i++) ctx.lineTo(tr.pts[i][0], tr.pts[i][1]);
        ctx.lineWidth = 1; ctx.strokeStyle = c(m, 0.16); ctx.stroke();
        var e = tr.pts[tr.pts.length - 1];
        if (tr.node) { ctx.beginPath(); ctx.arc(e[0], e[1], 2.2, 0, TAU); ctx.fillStyle = c(m, 0.45); ctx.fill(); }
        // a data pulse running along the trace
        var p = ((t * 0.35 + tr.phase) % 1.6) / 1.6, seg = Math.min(tr.pts.length - 2, Math.floor(p * (tr.pts.length - 1)));
        var f = p * (tr.pts.length - 1) - seg, a0 = tr.pts[seg], a1 = tr.pts[seg + 1];
        ctx.beginPath(); ctx.arc(a0[0] + (a1[0] - a0[0]) * f, a0[1] + (a1[1] - a0[1]) * f, 1.8, 0, TAU);
        ctx.fillStyle = c(soft, 0.8); ctx.fill();
      });

      // Ambient halo behind the rings.
      var halo = ctx.createRadialGradient(cx, cy, R * 0.3, cx, cy, R * 1.15);
      halo.addColorStop(0, c(m, 0.10 * glowBoost)); halo.addColorStop(0.6, c(m, 0.05)); halo.addColorStop(1, c(m, 0));
      ctx.fillStyle = halo; ctx.beginPath(); ctx.arc(cx, cy, R * 1.15, 0, TAU); ctx.fill();

      ctx.globalCompositeOperation = 'lighter';

      // 1. Outer bezel: fine ticks, majors and bearings.
      var rot1 = t * 0.03;
      ring(cx, cy, R, 1.2, c(m, 0.55));
      ring(cx, cy, R * 1.025, 0.8, c(m, 0.25));
      ctx.beginPath();
      for (var i = 0; i < 180; i++) {
        var a = rot1 + i * TAU / 180, major = i % 5 === 0, len = R * (major ? 0.05 : 0.025);
        ctx.moveTo(cx + Math.cos(a) * R, cy + Math.sin(a) * R);
        ctx.lineTo(cx + Math.cos(a) * (R - len), cy + Math.sin(a) * (R - len));
      }
      ctx.lineWidth = 1; ctx.strokeStyle = c(soft, 0.5); ctx.stroke();
      for (var b = 0; b < 12; b++) {
        var ab = rot1 + b * TAU / 12;
        text(String((b * 30 + 90) % 360).padStart(3, '0'), cx + Math.cos(ab) * R * 1.055, cy + Math.sin(ab) * R * 1.055, R * 0.034, c(soft, 0.45), '600 # JetBrainsMono, monospace', 0.5);
      }

      // 2. Broken ring with amber markers, counter-rotating.
      var rot2 = -t * 0.06 - S.spin * 0.3;
      for (var q = 0; q < 4; q++) {
        var s0 = rot2 + q * TAU / 4;
        arc(cx, cy, R * 0.925, s0 + 0.08, s0 + TAU / 4 - 0.08, 2, c(m, 0.7));
      }
      arc(cx, cy, R * 0.925, rot2 + 0.5, rot2 + 0.75, 4, c(amb, 0.9));
      arc(cx, cy, R * 0.925, rot2 + Math.PI + 0.9, rot2 + Math.PI + 1.0, 4, c(amb, 0.8));

      // 3. Segmented XP band: 40 blocks, lit clockwise from the top as XP fills the level.
      var segs = 40, lit = Math.round(Math.max(0, Math.min(1, S.xp)) * segs), r0 = R * 0.79, r1 = R * 0.885;
      for (var k = 0; k < segs; k++) {
        var a0 = -Math.PI / 2 + k * TAU / segs + 0.025, a1 = a0 + TAU / segs - 0.05;
        var on = k < lit, wave = 0.5 + 0.5 * Math.sin(t * 2.2 - k * 0.35);
        band(cx, cy, r0, r1, a0, a1, on ? c(soft, 0.42 + 0.25 * wave * glowBoost) : c(m, 0.08 + (think ? 0.12 * wave : 0)));
      }
      ring(cx, cy, r0 - 2, 1, c(m, 0.5));
      ring(cx, cy, r1 + 2, 1, c(m, 0.5));
      text('XP ' + Math.round(S.xp * 100) + '%', cx, cy - R * 0.755, R * 0.04, c(soft, 0.85), '600 # JetBrainsMono, monospace', 2);

      // 4. Six stat gauges.
      var rg = R * 0.715;
      STATS.forEach(function (sd, i) {
        var span = TAU / 6, a0 = -Math.PI / 2 + i * span + 0.09, a1 = a0 + span - 0.18;
        var v = S.stats[sd[0]] != null ? S.stats[sd[0]] : 10, frac = Math.max(0.03, Math.min(1, v / 100));
        arc(cx, cy, rg, a0, a1, R * 0.03, c(sd[1], 0.13));
        arc(cx, cy, rg, a0, a0 + (a1 - a0) * frac, R * 0.03, c(sd[1], 0.75 + 0.2 * S.flash));
        var mid = (a0 + a1) / 2, lr = R * 0.655;
        text(sd[0] + ' ' + v.toFixed(0), cx + Math.cos(mid) * lr, cy + Math.sin(mid) * lr, R * 0.034, c(sd[1], 0.9), '700 # JetBrainsMono, monospace', 1);
      });

      // 5. Dotted ring (spins hard while thinking).
      var rot5 = t * 0.15 + S.dots, rd = R * 0.6;
      for (var d = 0; d < 96; d++) {
        var ad = rot5 + d * TAU / 96;
        ctx.beginPath(); ctx.arc(cx + Math.cos(ad) * rd, cy + Math.sin(ad) * rd, d % 8 === 0 ? 1.8 : 1, 0, TAU);
        ctx.fillStyle = c(soft, d % 8 === 0 ? 0.8 : 0.35); ctx.fill();
      }

      // 6. Scanner ring: translucent track with sweeping arcs.
      var rs = R * 0.535;
      ring(cx, cy, rs, R * 0.04, c(m, 0.07));
      var sweep = S.scan;
      arc(cx, cy, rs, sweep, sweep + 0.9, R * 0.04, c(m, 0.35));
      arc(cx, cy, rs, -sweep * 0.7 + 2, -sweep * 0.7 + 2.5, R * 0.02, c(soft, 0.5));
      arc(cx, cy, rs, sweep * 1.3 + 4, sweep * 1.3 + 4.25, R * 0.04, c(amb, 0.45));

      // 7. Inner tick ring + voice ring.
      var ri = R * 0.47;
      ring(cx, cy, ri, 1, c(m, 0.6));
      ctx.beginPath();
      for (var n = 0; n < 72; n++) {
        var an = -t * 0.08 + n * TAU / 72, lv = speak || listen ? (0.3 + 0.7 * Math.abs(Math.sin(n * 1.7 + t * 9))) * (listen ? 0.6 : S.beat) : 0;
        var inner = ri - R * (0.018 + lv * 0.07);
        ctx.moveTo(cx + Math.cos(an) * ri, cy + Math.sin(an) * ri);
        ctx.lineTo(cx + Math.cos(an) * inner, cy + Math.sin(an) * inner);
      }
      ctx.lineWidth = speak ? 2 : 1; ctx.strokeStyle = c(soft, speak ? 0.85 : 0.45); ctx.stroke();

      // Expanding waves from reactions and listening.
      S.waves = S.waves.filter(function (w) { return t - w.at < 1.6; });
      if (listen && (!S.waves.length || t - S.waves[S.waves.length - 1].at > 0.7)) S.waves.push({ at: t, col: soft });
      S.waves.forEach(function (w) {
        var p = (t - w.at) / 1.6;
        ring(cx, cy, R * (0.4 + p * 0.62), 2 * (1 - p) + 0.5, c(w.col, 0.6 * (1 - p)));
      });

      ctx.globalCompositeOperation = 'source-over';

      // 8. Centre: dark lens, name plate.
      var rc = R * 0.4;
      var label = { idle: 'ONLINE', listening: 'LISTENING', thinking: 'THINKING', speaking: 'SPEAKING' }[st] || 'ONLINE';
      var blink = think ? 0.5 + 0.5 * Math.sin(t * 8) : 1;
      var lens = ctx.createRadialGradient(cx, cy - rc * 0.2, rc * 0.1, cx, cy, rc);
      lens.addColorStop(0, c(deep, 0.95)); lens.addColorStop(1, 'rgba(2,8,16,0.96)');
      ctx.fillStyle = lens; ctx.beginPath(); ctx.arc(cx, cy, rc, 0, TAU); ctx.fill();
      ring(cx, cy, rc, 1.5, c(m, 0.8));
      ring(cx, cy, rc * 0.93, 0.8, c(m, 0.3));
      ctx.save();
      ctx.shadowColor = c(m, 1); ctx.shadowBlur = R * (0.06 + 0.05 * glowBoost);
      text('H.E.S.', cx, cy - rc * 0.02, R * 0.15, c(soft, 0.98), '800 # Orbitron, sans-serif', R * 0.02);
      ctx.restore();
      text('ASSIMILIS', cx, cy + rc * 0.32, R * 0.052, c(m, 0.95), '700 # Orbitron, sans-serif', R * 0.016);
      text('LV ' + S.level + ' · RANK ' + S.rank, cx, cy - rc * 0.42, R * 0.04, c(soft, 0.75), '600 # JetBrainsMono, monospace', 1.5);
      text('● ' + label, cx, cy + rc * 0.58, R * 0.036, c(st === 'idle' ? '61,220,151' : amb, 0.9 * blink), '600 # JetBrainsMono, monospace', 1.5);

      // 9. Corner brackets and side readouts.
      var br = R * 1.13, bl = R * 0.12;
      [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(function (s) {
        var x = cx + s[0] * br * 0.72, y = cy + s[1] * br * 0.72;
        ctx.beginPath(); ctx.moveTo(x, y + s[1] * -bl); ctx.lineTo(x, y); ctx.lineTo(x + s[0] * -bl, y);
        ctx.lineWidth = 1.5; ctx.strokeStyle = c(m, 0.5); ctx.stroke();
      });
      // Readouts beside the rings, only where they fit clear of the bearings.
      var gap = cx - R * 1.16, fs = Math.max(9, R * 0.04);
      if (gap > fs * 8) {
        var rows = [['QUESTS', S.questsDone + '/' + S.quests], ['STREAK', S.streak + 'D'], ['BRAIN', S.brain], ['SHIELD', 'ACTIVE']];
        rows.forEach(function (row, i) {
          var left = i < 2, x = left ? gap : W - gap, y = cy + (i % 2 ? 1 : -1) * fs * 1.1;
          text(row[0] + ' ' + row[1], x, y, fs, c(soft, 0.7), '600 # JetBrainsMono, monospace', 1, left ? 'right' : 'left');
        });
      }
    }

    var lastFrame = 0, nap = 0;
    function tick() {
      if (nap) { clearTimeout(nap); nap = 0; }
      if (!running || document.hidden) { raf = 0; return; }
      var nowMs = performance.now();
      var activeState = S.state !== 'idle' || S.flash > 0.05 || S.beat > 0.05 || S.waves.length > 0;
      var minInterval = activeState ? 16 : 66; // 60 fps when something happens, 15 when idle: this face is the home screen, all day
      if (nowMs - lastFrame < minInterval - 4) {
        next(minInterval - (nowMs - lastFrame));
        return;
      }
      lastFrame = nowMs;
      var now = nowMs / 1000, dt = Math.min(0.1, now - last);
      last = now; t += dt;
      var think = S.state === 'thinking';
      S.scan += dt * (think ? 4.5 : 0.8);
      S.dots += dt * (think ? 2.2 : 0);
      S.spin += dt * (think ? 1.5 : 0);
      S.beat += (S.beatTarget - S.beat) * Math.min(1, dt * 14);
      S.beatTarget *= Math.pow(0.02, dt);
      S.flash *= Math.pow(0.05, dt);
      draw();
      if (running) next(minInterval);
    }
    // Between idle frames the page sleeps, instead of being woken 60 times a second to do nothing.
    function next(ms) {
      if (ms < 20) { raf = requestAnimationFrame(tick); return; }
      raf = 0;
      nap = setTimeout(function () { nap = 0; raf = requestAnimationFrame(tick); }, ms - 8);
    }
    function wake() {
      if (!running || !nap) return;
      clearTimeout(nap); nap = 0;
      raf = requestAnimationFrame(tick);
    }

    function setGraph(g) {
      var h = (g && g.hud) || {};
      if (h.level != null) S.level = h.level;
      if (h.rank) S.rank = h.rank;
      if (h.xp != null) S.xp = h.xp;
      if (h.stats) S.stats = h.stats;
      if (h.quests != null) S.quests = h.quests;
      if (h.questsDone != null) S.questsDone = h.questsDone;
      if (h.streak != null) S.streak = h.streak;
      if (h.brain) S.brain = String(h.brain).toUpperCase();
      if (!running) draw();
    }

    var api = {
      start: function () { if (!running) { running = true; last = performance.now() / 1000; lastFrame = 0; raf = requestAnimationFrame(tick); } },
      pause: function () { running = false; if (nap) { clearTimeout(nap); nap = 0; } if (raf) { cancelAnimationFrame(raf); raf = 0; } },
      setGraph: setGraph,
      setState: function (s) { S.state = s || 'idle'; wake(); },
      setTheme: function (n) { theme = THEMES[n] || theme; },
      beat: function (l) { S.beatTarget = Math.max(S.beatTarget, Math.min(1, l || 0.6)); wake(); },
      react: function () { S.flash = 1; S.waves.push({ at: t, col: theme.accent }); wake(); },
      pulse: function () { S.flash = Math.max(S.flash, 0.6); },
      // test hook: jump the clock so stills show motion states deterministically
      _at: function (sec) { t = sec; S.scan = sec * 0.8; draw(); },
    };
    window.addEventListener('resize', resize);
    document.addEventListener('visibilitychange', function () {
      if (document.hidden) { if (nap) { clearTimeout(nap); nap = 0; } if (raf) { cancelAnimationFrame(raf); raf = 0; } }
      else if (running && !raf && !nap) { last = performance.now() / 1000; raf = requestAnimationFrame(tick); }
    });
    resize();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(function () { if (!running) draw(); });
    draw();
    return api;
  }

  window.HesHud = { mount: mount, frame: frame };
})();
