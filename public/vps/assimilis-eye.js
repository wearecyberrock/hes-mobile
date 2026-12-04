/* Assimilis V2: live mini 3D particle murmuration orb (matching the Assimilis Core center; no eye, no mascot).
 *
 * Same API as V1 (window.AssimilisEye.mount(host, opts) -> { setThinking, setMood, look, setStyle, setMode,
 * wake, reboot, mode, style, thinking, mood, running }), so every place that mounted the indicator (topbar Deck
 * orb, voice/mic orb, AI chat orbs, and Desktop welcome/buddy/setup) renders the exact same reactive particle
 * sphere as the Core. Respects Graphite flat look, prefers-reduced-motion, document.hidden, and idleStill.
 */
(function () {
  'use strict';
  if (typeof window === 'undefined') return;

  const TAU = Math.PI * 2;
  const STYLE_ID = 'assimilis-reactor-style';
  const CSS = `.as-particle-orb{display:block;width:100%;height:100%;overflow:visible}`;

  const PALETTES = {
    violet:   { line: [144, 81, 225],  glow: [230, 20, 120],  hot: [255, 243, 251], flat: false },
    cyan:     { line: [26, 167, 201],  glow: [94, 231, 255],  hot: [239, 252, 255], flat: false },
    amber:    { line: [232, 137, 42],  glow: [255, 179, 71],  hot: [255, 244, 224], flat: false },
    graphite: { line: [141, 145, 153], glow: [122, 167, 238], hot: [246, 246, 247], flat: true }
  };

  function ensureStyle(doc) {
    if (!doc || typeof doc.getElementById !== 'function' || typeof doc.createElement !== 'function') return;
    if (doc.getElementById(STYLE_ID)) return;
    const st = doc.createElement('style');
    st.id = STYLE_ID;
    st.textContent = CSS;
    (doc.head || doc.documentElement).appendChild(st);
  }

  function themeNow(doc) {
    try {
      const name = doc && doc.documentElement && doc.documentElement.dataset && doc.documentElement.dataset.coreTheme;
      if (name && PALETTES[name]) return PALETTES[name];
    } catch (_) {}
    return PALETTES.violet;
  }

  function reducedMotion(win) {
    try {
      return !!(win && typeof win.matchMedia === 'function' && win.matchMedia('(prefers-reduced-motion: reduce)').matches);
    } catch (_) {
      return false;
    }
  }

  function makeParticles(N) {
    const golden = Math.PI * (3 - Math.sqrt(5));
    const px = new Float32Array(N), py = new Float32Array(N), pz = new Float32Array(N);
    const vx = new Float32Array(N), vy = new Float32Array(N), vz = new Float32Array(N);
    const hr = new Float32Array(N), ph = new Float32Array(N), sz = new Float32Array(N);
    const tint = new Uint8Array(N);
    for (let i = 0; i < N; i += 1) {
      const f = (i + 0.5) / N;
      const y = 1 - 2 * f;
      const r = Math.sqrt(Math.max(0, 1 - y * y));
      const a = golden * i;
      const shell = i % 5 === 0
        ? 0.22 + 0.36 * Math.cbrt(((i * 7919) % 1000) / 1000)
        : 0.64 + 0.36 * Math.sqrt(((i * 6271) % 1000) / 1000);
      px[i] = Math.cos(a) * r * shell;
      py[i] = y * shell;
      pz[i] = Math.sin(a) * r * shell;
      vx[i] = -pz[i] * 0.35;
      vy[i] = Math.sin(i * 1.7) * 0.12;
      vz[i] = px[i] * 0.35;
      hr[i] = shell;
      ph[i] = ((i * 104729) % 6283) / 1000;
      sz[i] = 0.68 + ((i * 3571) % 100) / 130;
      tint[i] = i % 7 === 0 ? 0 : (i % 3 === 0 ? 2 : 1);
    }
    return { N, px, py, pz, vx, vy, vz, hr, ph, sz, tint };
  }

  function mount(host, opts) {
    opts = opts || {};
    const doc = (host && host.ownerDocument) || (typeof document !== 'undefined' ? document : null);
    const win = (doc && doc.defaultView) || (typeof window !== 'undefined' ? window : globalThis);
    ensureStyle(doc);

    if (host) {
      if ('innerHTML' in host) { try { host.innerHTML = ''; } catch (_) {} }
      if (Array.isArray(host.children)) host.children.length = 0;
    }

    const cv = doc && typeof doc.createElement === 'function'
      ? doc.createElement('canvas')
      : (doc && typeof doc.createElementNS === 'function' ? doc.createElementNS('http://www.w3.org/1999/xhtml', 'canvas') : null);
    if (cv) {
      if (cv.classList && typeof cv.classList.add === 'function') cv.classList.add('as-particle-orb');
      if (typeof cv.setAttribute === 'function') cv.setAttribute('aria-hidden', 'true');
      if (host && typeof host.appendChild === 'function') host.appendChild(cv);
    }

    const ctx = (cv && typeof cv.getContext === 'function') ? cv.getContext('2d') : null;
    const idleStill = !!opts.idleStill;
    const showHud = !!opts.hud;
    const count = opts.look === 'lite' ? 96 : (idleStill ? 130 : 210);
    const P = makeParticles(count);

    let thinking = false;
    let mood = '';
    let style = opts.look || 'orb';
    let mode = 'particles';
    let running = false;
    let rafId = 0;
    let t = 0;
    let lastTs = 0;
    let hoverIn = false;
    let hoverUntil = 0;
    let pmx = 0, pmy = 0, pmvx = 0, pmvy = 0;
    let lookX = 0, lookY = 0;

    function isActive() {
      if (reducedMotion(win)) return false;
      if (doc && doc.hidden) return false;
      if (!idleStill) return true;
      return thinking || mood === 'listening' || mood === 'speaking' || hoverIn || (Date.now() < hoverUntil);
    }

    function syncDataset() {
      const target = cv || host;
      if (target && target.dataset) {
        target.dataset.thinking = thinking ? '1' : '0';
        target.dataset.mood = mood;
      }
    }

    function drawFrame(dt, still) {
      if (!ctx || !cv) return;
      const rect = (host && typeof host.getBoundingClientRect === 'function') ? host.getBoundingClientRect() : null;
      const w = Math.max(20, Math.round((rect && rect.width) || (host && host.clientWidth) || 32));
      const h = Math.max(20, Math.round((rect && rect.height) || (host && host.clientHeight) || 32));
      const dpr = Math.min(2, (win && win.devicePixelRatio) || 1);
      const pw = Math.round(w * dpr), phPx = Math.round(h * dpr);
      if (cv.width !== pw || cv.height !== phPx) { cv.width = pw; cv.height = phPx; }

      const C = themeNow(doc);
      const cx = w * 0.5, cy = h * 0.5;
      const ballR = Math.min(w, h) * (showHud ? 0.35 : 0.39);
      const N = P.N;
      const { px, py, pz, vx, vy, vz, hr, ph, sz, tint } = P;

      if (!still) {
        const sp = t * (thinking ? 1.55 : (mood === 'speaking' ? 1.35 : 0.72));
        const f1 = 2.0;
        const drag = Math.exp(-(thinking || mood ? 3.1 : 2.3) * dt);
        const hRad = 0.78, hRad2 = hRad * hRad;
        for (let i = 0; i < N; i += 1) {
          const x = px[i], y = py[i], z = pz[i];
          let ax = 0, ay = 0, az = 0;
          if (mood === 'speaking') {
            // 3-strand voice waveform inside the mini orb
            const strand = i % 3;
            const u = ((Math.floor(i / 3) / (N / 3)) * 2 - 1) * 0.88;
            const env = Math.cos(u * 1.48);
            const ty = Math.sin(u * (4.6 + strand * 1.2) - t * (5.2 + strand) + strand * 1.9) * 0.42 * env * env;
            const tz = Math.cos(u * 4.6 - t * 5.2 + strand * 1.9) * 0.22 * env;
            ax += (u - x) * 18; ay += (ty - y) * 18; az += (tz - z) * 18;
          } else {
            const breathe = mood === 'listening'
              ? (0.84 + 0.14 * Math.sin(t * 5.2 - hr[i] * 4.0))
              : (1 + 0.05 * Math.sin(t * 1.8 + ph[i]));
            const targetR = hr[i] * breathe;
            const r = Math.hypot(x, y, z) || 0.001;
            const err = (targetR - r) / r;
            const swirlSpeed = thinking ? 1.45 : (mood === 'listening' ? 0.95 : 0.58);
            const flow = thinking ? 1.6 : 1.15;
            ax += x * err * 4.8 + (Math.sin(y * f1 + sp) * Math.cos(z * f1 - sp * 0.7) - z * swirlSpeed + lookX * 0.35) * flow;
            ay += y * err * 4.8 + (Math.sin(z * f1 - sp * 0.8) * Math.cos(x * f1 + sp * 0.6) + lookY * 0.35) * flow;
            az += z * err * 4.8 + (Math.sin(x * f1 + sp * 0.9) * Math.cos(y * f1 - sp * 0.5) + x * swirlSpeed) * flow;
          }
          if (hoverIn) {
            const dx = x - pmx, dy = y - pmy, d2 = dx * dx + dy * dy;
            if (d2 < hRad2) {
              const d = Math.sqrt(d2) + 1e-4;
              const fall = 1 - d / hRad, f2 = fall * fall;
              ax += (dx / d) * 7.5 * f2 + (-dy / d) * 6.8 * f2 + pmvx * 1.2 * f2;
              ay += (dy / d) * 7.5 * f2 + (dx / d) * 6.8 * f2 + pmvy * 1.2 * f2;
              az += (0.5 - d) * 3.5 * f2;
            }
          }
          let nvx = (vx[i] + ax * dt) * drag;
          let nvy = (vy[i] + ay * dt) * drag;
          let nvz = (vz[i] + az * dt) * drag;
          const spd2 = nvx * nvx + nvy * nvy + nvz * nvz;
          if (spd2 > 9.0) { const sc = 3.0 / Math.sqrt(spd2); nvx *= sc; nvy *= sc; nvz *= sc; }
          vx[i] = nvx; vy[i] = nvy; vz[i] = nvz;
          px[i] = x + nvx * dt; py[i] = y + nvy * dt; pz[i] = z + nvz * dt;
        }
        pmvx *= Math.exp(-8 * dt);
        pmvy *= Math.exp(-8 * dt);
      }

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, w, h);

      // Soft ambient core aura (suppressed in Graphite flat mode)
      if (!C.flat) {
        const ar = ballR * 1.32;
        const gr = ctx.createRadialGradient(cx, cy, 0, cx, cy, ar);
        gr.addColorStop(0, `rgba(${C.hot[0]},${C.hot[1]},${C.hot[2]},0.26)`);
        gr.addColorStop(0.42, `rgba(${C.glow[0]},${C.glow[1]},${C.glow[2]},0.22)`);
        gr.addColorStop(1, `rgba(${C.line[0]},${C.line[1]},${C.line[2]},0)`);
        ctx.fillStyle = gr;
        ctx.fillRect(cx - ar, cy - ar, ar * 2, ar * 2);
      }

      ctx.globalCompositeOperation = C.flat ? 'source-over' : 'lighter';

      // Delicate segmented outer rings matching the Core & SVGs
      const ringR = ballR * (showHud ? 1.26 : 1.16);
      const rSpin = still ? 0 : t * (thinking ? 1.4 : 0.35);
      ctx.strokeStyle = `rgba(${C.line[0]},${C.line[1]},${C.line[2]},${C.flat ? 0.52 : 0.55})`;
      ctx.lineWidth = Math.max(0.7, Math.min(1.25, w * 0.02));
      ctx.lineCap = 'round';
      ctx.beginPath();
      const segs = 12;
      for (let s = 0; s < segs; s += 1) {
        const a0 = rSpin + (s / segs) * TAU;
        ctx.moveTo(cx + Math.cos(a0) * ringR, cy + Math.sin(a0) * ringR);
        ctx.arc(cx, cy, ringR, a0, a0 + (TAU / segs) * 0.52);
      }
      ctx.stroke();

      // Render fine starlight 3D murmuration particles
      const camF = 3.0;
      const basePt = Math.max(0.45, Math.min(1.08, ballR * 0.044));
      for (let i = 0; i < N; i += 1) {
        const z = pz[i];
        const persp = camF / (camF + z);
        const sx = cx + px[i] * ballR * persp;
        const sy = cy + py[i] * ballR * persp;
        const depth = Math.max(0, Math.min(1, 0.58 - z * 0.44));
        const col = (depth > 0.82 || tint[i] === 0) ? C.hot : (tint[i] === 1 ? C.glow : C.line);
        const alpha = 0.26 + 0.70 * depth;
        const rad = basePt * sz[i] * persp * (0.58 + 0.52 * depth);
        if (!C.flat && depth > 0.55) {
          ctx.fillStyle = `rgba(${col[0]},${col[1]},${col[2]},${(alpha * 0.24).toFixed(3)})`;
          ctx.beginPath();
          ctx.arc(sx, sy, rad * 2.1, 0, TAU);
          ctx.fill();
        }
        ctx.fillStyle = `rgba(${col[0]},${col[1]},${col[2]},${alpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(sx, sy, rad, 0, TAU);
        ctx.fill();
      }
      ctx.globalCompositeOperation = 'source-over';
    }

    function stopLoop() {
      running = false;
      if (rafId && win && typeof win.cancelAnimationFrame === 'function') {
        try { win.cancelAnimationFrame(rafId); } catch (_) {}
      }
      rafId = 0;
    }

    function tick(ts) {
      rafId = 0;
      if (destroyed || (host && host.isConnected === false)) { destroy(); return; }
      const dt = lastTs ? Math.min(0.05, Math.max(0.008, (ts - lastTs) / 1000)) : 0.016;
      lastTs = ts;
      const active = isActive();
      if (active) t += dt;
      drawFrame(dt, !active);
      if (active && win && typeof win.requestAnimationFrame === 'function') {
        running = true;
        rafId = win.requestAnimationFrame(tick);
      } else {
        running = false;
      }
    }

    function schedule() {
      if (destroyed) return;
      syncDataset();
      if (reducedMotion(win) || (doc && doc.hidden)) {
        stopLoop();
        drawFrame(0.016, true);
        return;
      }
      if (!rafId && win && typeof win.requestAnimationFrame === 'function') {
        running = true;
        rafId = win.requestAnimationFrame(tick);
      }
    }

    let destroyed = false;
    // Hover murmuration (listen on parent button when .aw-orb has pointer-events:none)
    const pointerTarget = (host && host.parentElement) || host;
    const onMove = (e) => {
      if (destroyed || !pointerTarget || typeof pointerTarget.getBoundingClientRect !== 'function') return;
      const r = pointerTarget.getBoundingClientRect();
      const rad = Math.max(10, Math.min(r.width, r.height) * 0.42);
      const nx = (e.clientX - (r.left + r.width * 0.5)) / rad;
      const ny = (e.clientY - (r.top + r.height * 0.5)) / rad;
      if (hoverIn) {
        pmvx = Math.max(-10, Math.min(10, (nx - pmx) * 28));
        pmvy = Math.max(-10, Math.min(10, (ny - pmy) * 28));
      }
      pmx = nx; pmy = ny; hoverIn = true;
      hoverUntil = Date.now() + 1400;
      schedule();
    };
    const onLeave = () => {
      hoverIn = false;
      hoverUntil = Date.now() + 900;
    };
    const onVis = () => {
      if (destroyed) return;
      if (host && host.isConnected === false) { destroy(); return; }
      if (doc && doc.hidden) stopLoop();
      else if (isActive()) schedule();
    };
    if (pointerTarget && typeof pointerTarget.addEventListener === 'function') {
      pointerTarget.addEventListener('pointermove', onMove, { passive: true });
      pointerTarget.addEventListener('pointerleave', onLeave, { passive: true });
    }
    if (doc && typeof doc.addEventListener === 'function') {
      doc.addEventListener('visibilitychange', onVis);
    }

    function destroy() {
      if (destroyed) return;
      destroyed = true;
      stopLoop();
      if (pointerTarget && typeof pointerTarget.removeEventListener === 'function') {
        pointerTarget.removeEventListener('pointermove', onMove);
        pointerTarget.removeEventListener('pointerleave', onLeave);
      }
      if (doc && typeof doc.removeEventListener === 'function') {
        doc.removeEventListener('visibilitychange', onVis);
      }
    }

    // Paint initial frame (idleStill draws 1 crisp frame then rests with running=false)
    syncDataset();
    if (reducedMotion(win) || (doc && doc.hidden)) {
      drawFrame(0.016, true);
      running = false;
    } else if (win && typeof win.requestAnimationFrame === 'function') {
      running = true;
      rafId = win.requestAnimationFrame(tick);
    }

    return {
      get mode() { return mode; },
      setMode(m) { if (m) mode = String(m); schedule(); },
      setThinking(b) { thinking = !!b; if (thinking) schedule(); else syncDataset(); },
      setMood(name) { mood = String(name || ''); if (mood) schedule(); else syncDataset(); },
      look(x, y) { lookX = Number(x) || 0; lookY = Number(y) || 0; if (isActive()) schedule(); },
      setStyle(s) { style = s || style; drawFrame(0.016, !isActive()); },
      get style() { return style; },
      get thinking() { return thinking; },
      get mood() { return mood; },
      get running() { return running; },
      wake() { hoverUntil = Date.now() + 1400; schedule(); },
      reboot() { lastTs = 0; schedule(); },
      destroy
    };
  }

  window.AssimilisEye = { mount };
})();
