/* Assimilis live logo: the seven-armed icon whose arms breathe between round tentacles and spikes and, every few
   seconds, break apart into pixels around the magenta eye and re-form (AGENTS.md section 6). One copy of the
   animation for every page: Assimilis World's welcome, the sign-in page and the "assimilated" overlay.

     const ctrl = AssimilisLogo.mount(hostElement, {
       idPrefix: 'awLogo',          // ids inside the SVG (unique per instance on a page)
       isVisible: () => true,       // draw only while this returns true; otherwise sleep (no frames)
       reducedMotion: () => false,  // defaults to prefers-reduced-motion
       firstDispersionAt: 7,        // seconds until the arms first turn into the eye
       dispersionEvery: 11,         // seconds between those transformations
     });
     ctrl.wake(); ctrl.setThinking(true); ctrl.triggerDispersion();

   Plain script, no dependencies, no network; safe under a "script-src 'self'" Content-Security-Policy. */
(function () {
  'use strict';
  if (typeof window === 'undefined' || window.AssimilisLogo) return;

  const pointer = {
    x: window.innerWidth * 0.5, y: window.innerHeight * 0.45, active: false, bound: false,
    ensure() {
      if (this.bound || typeof window.addEventListener !== 'function') return;
      this.bound = true;
      window.addEventListener('pointermove', (e) => { this.x = e.clientX; this.y = e.clientY; this.active = true; }, { passive: true });
    }
  };
  let reducedQuery = null;
  const mounted = [];
  function defaultReduced() {
    try {
      if (!reducedQuery && window.matchMedia) {
        reducedQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
        const wakeAll = () => mounted.forEach((c) => c.wake());
        if (reducedQuery.addEventListener) reducedQuery.addEventListener('change', wakeAll);
      }
      return Boolean(reducedQuery && reducedQuery.matches);
    } catch (_) { return false; }
  }
  let counter = 0;

  function buildTaperedRibbonPath(pts, tipFactor) {
    const capK = typeof tipFactor === 'number' ? tipFactor : 1.32;
    const n = pts.length;
    if (n < 2) return '';
    const left = [];
    const right = [];
    let endDx = 0, endDy = -1;
    let startDx = 0, startDy = -1;
    for (let i = 0; i < n; i++) {
      const prev = pts[Math.max(0, i - 1)];
      const next = pts[Math.min(n - 1, i + 1)];
      let dx = next.x - prev.x;
      let dy = next.y - prev.y;
      const len = Math.hypot(dx, dy) || 1;
      dx /= len;
      dy /= len;
      if (i === 0) { startDx = dx; startDy = dy; }
      if (i === n - 1) { endDx = dx; endDy = dy; }
      const nx = -dy;
      const ny = dx;
      const r = pts[i].r;
      left.push({ x: pts[i].x + nx * r, y: pts[i].y + ny * r });
      right.push({ x: pts[i].x - nx * r, y: pts[i].y - ny * r });
    }
    const tip = pts[n - 1];
    const tipCap = {
      x: tip.x + endDx * tip.r * capK,
      y: tip.y + endDy * tip.r * capK
    };
    const root = pts[0];
    const rootCap = {
      x: root.x - startDx * root.r * 0.72,
      y: root.y - startDy * root.r * 0.72
    };
    const f = (v) => v.toFixed(2);
    let d = `M ${f(left[0].x)} ${f(left[0].y)}`;
    for (let i = 1; i < n - 1; i++) {
      const mx = (left[i].x + left[i + 1].x) * 0.5;
      const my = (left[i].y + left[i + 1].y) * 0.5;
      d += ` Q ${f(left[i].x)} ${f(left[i].y)}, ${f(mx)} ${f(my)}`;
    }
    d += ` Q ${f(left[n - 1].x)} ${f(left[n - 1].y)}, ${f(tipCap.x)} ${f(tipCap.y)}`;
    d += ` Q ${f(right[n - 1].x)} ${f(right[n - 1].y)}, ${f((right[n - 2].x + right[n - 1].x) * 0.5)} ${f((right[n - 2].y + right[n - 1].y) * 0.5)}`;
    for (let i = n - 2; i >= 1; i--) {
      const mx = (right[i].x + right[i - 1].x) * 0.5;
      const my = (right[i].y + right[i - 1].y) * 0.5;
      d += ` Q ${f(right[i].x)} ${f(right[i].y)}, ${f(mx)} ${f(my)}`;
    }
    d += ` Q ${f(right[0].x)} ${f(right[0].y)}, ${f(rootCap.x)} ${f(rootCap.y)}`;
    d += ` Q ${f(left[0].x)} ${f(left[0].y)}, ${f(left[0].x)} ${f(left[0].y)} Z`;
    return d;
  }
  function mount(host, opts) {
    opts = opts || {};
    if (!host || typeof requestAnimationFrame === 'undefined') return null;
    const P = opts.idPrefix || ('asLogo' + (++counter));
    const firstAt = typeof opts.firstDispersionAt === 'number' ? opts.firstDispersionAt : 7.0;
    const every = typeof opts.dispersionEvery === 'number' ? opts.dispersionEvery : 11.0;
    const reduced = opts.reducedMotion || defaultReduced;
    const isVisible = opts.isVisible || (() => host.isConnected && !document.hidden && host.getClientRects().length > 0);
    pointer.ensure();

    const NS = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(NS, 'svg');
    svg.setAttribute('viewBox', '0 0 128 128');
    svg.setAttribute('aria-hidden', 'true');

    svg.innerHTML = `
      <defs>
        <radialGradient id="${P}MagGlow" cx="50%" cy="50%" r="50%">
          <stop offset="0%" stop-color="#ff7bc1" stop-opacity="1"/>
          <stop offset="45%" stop-color="#e61478" stop-opacity="0.78"/>
          <stop offset="100%" stop-color="#e61478" stop-opacity="0"/>
        </radialGradient>
        <radialGradient id="${P}CoreHalo" cx="50%" cy="50%" r="50%">
          <stop offset="0%" stop-color="#52b58f" stop-opacity="0.32"/>
          <stop offset="100%" stop-color="#3d8c6e" stop-opacity="0"/>
        </radialGradient>
      </defs>
      <circle id="${P}Halo" cx="64" cy="64" r="28" fill="url(#${P}CoreHalo)"/>
      <g id="${P}Arms" fill="#3d8c6e"></g>
      <circle id="${P}Hub" cx="64" cy="64" r="12.8" fill="#3d8c6e"/>
      <g id="${P}Voxels" shape-rendering="crispEdges"></g>
      <circle id="${P}EyeAura" cx="64" cy="64" r="13" fill="url(#${P}MagGlow)" opacity="0.55"/>
      <circle id="${P}EyeRing" cx="64" cy="64" r="9.5" fill="none" stroke="#ff4fa3" stroke-width="1.3" opacity="0"/>
      <g id="${P}EyeGroup">
        <rect id="${P}Socket" x="58.5" y="58.5" width="11" height="11" rx="2.4" fill="#11191f" fill-opacity="0.78"/>
        <rect id="${P}Iris" x="60" y="60" width="8" height="8" rx="1.6" fill="#e61478"/>
        <rect id="${P}Glint" x="62" y="61.5" width="2.4" height="2.4" fill="#ffe6f3"/>
      </g>
    `;

    host.appendChild(svg);
    host.classList.add('js-ready');

    // Seven arms, as in the brand reference (the owner's original layout). Each arm morphs between the
    // reference's round, curling tentacle (spike 0) and the sharp spike (spike 1); the change ripples around the ring.
    const ARMS = [
      { angle: -1.48, len: 48, bend:  0.52, curl:  1.15, w0: 11.4, w1: 3.8, phase: 0.0, freq: 1.00 },
      { angle: -0.50, len: 55, bend: -0.44, curl:  0.98, w0: 11.4, w1: 3.6, phase: 0.9, freq: 1.08 },
      { angle:  0.30, len: 49, bend:  0.50, curl: -1.06, w0: 11.2, w1: 3.8, phase: 1.8, freq: 0.94 },
      { angle:  1.24, len: 52, bend: -0.42, curl:  1.02, w0: 11.2, w1: 3.8, phase: 2.7, freq: 1.13 },
      { angle:  2.18, len: 48, bend:  0.46, curl: -0.96, w0: 11.0, w1: 3.6, phase: 3.6, freq: 0.97 },
      { angle:  3.04, len: 49, bend: -0.48, curl:  0.95, w0: 11.0, w1: 3.6, phase: 4.5, freq: 1.05 },
      { angle: -2.42, len: 50, bend:  0.44, curl: -1.08, w0: 11.2, w1: 3.8, phase: 5.4, freq: 1.11 },
    ];
    const ROUND = { len: 45, w0: 9.4, w1: 6.8, taperPow: 2.2, curlBoost: 1.6, cap: 0.95 };
    let spikeLevel = 0.35;            // eased, shared by all arms; each arm adds its ripple offset

    const armsLayer = svg.getElementById(P + 'Arms');
    const voxelsLayer = svg.getElementById(P + 'Voxels');
    const hubEl = svg.getElementById(P + 'Hub');
    const haloEl = svg.getElementById(P + 'Halo');
    const eyeAuraEl = svg.getElementById(P + 'EyeAura');
    const eyeRingEl = svg.getElementById(P + 'EyeRing');
    const eyeGroupEl = svg.getElementById(P + 'EyeGroup');
    const socketEl = svg.getElementById(P + 'Socket');
    const irisEl = svg.getElementById(P + 'Iris');

    const armPaths = ARMS.map(() => {
      const p = document.createElementNS(NS, 'path');
      armsLayer.appendChild(p);
      return p;
    });

    const voxels = [];
    for (let i = 0; i < ARMS.length; i++) {
      for (let j = 0; j < 6; j++) {
        const r = document.createElementNS(NS, 'rect');
        const sz = (3.2 + ((i + j) % 3) * 1.2).toFixed(1);
        r.setAttribute('width', sz);
        r.setAttribute('height', sz);
        const color = (j === 5 && i % 2 === 0) ? '#e61478' : (j % 2 === 0 ? '#52b58f' : '#3d8c6e');
        r.setAttribute('fill', color);
        r.setAttribute('opacity', '0');
        voxelsLayer.appendChild(r);
        voxels.push({
          el: r,
          armIdx: i,
          sFrac: 0.32 + (j / 5) * 0.68,
          radialBoost: 15 + (j * 5.2) + ((i * 7 + j * 3) % 11),
          tangentSign: ((i + j) % 2 === 0 ? 1 : -1) * (0.45 + (j % 3) * 0.25),
          spinSeed: (i * 1.7 + j * 0.9),
          size: Number(sz)
        });
      }
    }

    let drawnOnce = false;
    let baseAngle = 0;
    let smoothOmega = 0;
    let simTime = 0;
    let lastTs = performance.now();
    let hovered = false;
    let thinking = false;
    let dispersePhase = -1; // -1 = idle solid; 0..1 = progress of dispersion+reform
    let nextDisperseAt = firstAt;
    let pupilX = 0;
    let pupilY = 0;

    function triggerDispersion() {
      if (dispersePhase < 0) dispersePhase = 0;
    }

    host.addEventListener('pointerenter', () => { hovered = true; });
    host.addEventListener('pointerleave', () => { hovered = false; });
    host.addEventListener('click', (e) => {
      e.stopPropagation();
      triggerDispersion();
    });
    host.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        triggerDispersion();
      }
    });

    const STEPS = 18;

    function frame(now) {
      const dt = Math.min(0.05, Math.max(0.001, (now - lastTs) / 1000));
      lastTs = now;

      const visible = isVisible();
      // Under reduced motion draw one still frame (so the icon is never blank), then rest.
      if (visible && (!reduced() || !drawnOnce)) {
        drawnOnce = true;
        const speedMult = thinking ? 2.15 : (hovered ? 1.45 : 1.0);
        simTime += dt * speedMult;

        // Smooth bidirectional angular velocity: spins CW, slows smoothly, reverses CCW
        // A sway rather than a whirl: the body turns a little one way, then the other.
        const targetOmega = 0.34 * Math.sin(simTime * 0.48) + 0.14 * Math.sin(simTime * 1.14 + 0.7);
        const prevOmega = smoothOmega;
        smoothOmega += (targetOmega - smoothOmega) * Math.min(1, dt * 5.2);
        const omegaAccel = (smoothOmega - prevOmega) / dt;
        baseAngle += smoothOmega * dt * (thinking ? 1.55 : 1.0);

        // Manage periodic digital dispersion & reformation
        if (dispersePhase < 0 && simTime >= nextDisperseAt) {
          dispersePhase = 0;
        }
        let disperseAmt = 0;
        if (dispersePhase >= 0) {
          dispersePhase += dt * (thinking ? 0.42 : 0.28);
          if (dispersePhase >= 1) {
            dispersePhase = -1;
            nextDisperseAt = simTime + (thinking ? 5.5 : every);
          } else {
            if (dispersePhase < 0.36) {
              const u = dispersePhase / 0.36;
              disperseAmt = u * u * (3 - 2 * u);
            } else if (dispersePhase < 0.62) {
              disperseAmt = 1;
            } else {
              const u = 1 - (dispersePhase - 0.62) / 0.38;
              disperseAmt = u * u * (3 - 2 * u);
            }
          }
        }

        // Round <-> spike: a slow breath (about 9 s), sharper while thinking, bristling under the pointer.
        const breath = 0.5 - 0.5 * Math.cos(simTime * (Math.PI * 2 / 9));
        const spikeTarget = Math.min(1, Math.max(thinking ? 0.65 : 0, breath) + (hovered ? 0.45 : 0));
        spikeLevel += (spikeTarget - spikeLevel) * Math.min(1, dt * 2.4);

        // Global + per-arm shrink/expand pulse with living curl response
        const globalPulse = 0.90 + 0.14 * Math.sin(simTime * 0.92);
        const anchorTips = [];

        for (let aIdx = 0; aIdx < ARMS.length; aIdx++) {
          const a = ARMS[aIdx];
          const armScale = globalPulse * (0.84 + 0.20 * Math.sin(simTime * 1.5 * a.freq + a.phase));
          const intactFactor = Math.max(0.14, 1 - disperseAmt * 0.82);
          // This arm's spike amount: the shared level plus a ripple that travels around the ring.
          const ripple = 0.22 * Math.sin(simTime * 0.7 - aIdx * (Math.PI * 2 / ARMS.length));
          const sk0 = Math.min(1, Math.max(0, spikeLevel + ripple));
          const sk = sk0 * sk0 * (3 - 2 * sk0);
          const mix = (r0, s1) => r0 + (s1 - r0) * sk;
          const reach = mix(ROUND.len, a.len) * armScale * intactFactor;
          const step = reach / STEPS;
          const curlTighten = 1 + Math.max(0, 1 - armScale) * 1.5;
          const pts = [];
          let px = 64, py = 64;
          for (let i = 0; i <= STEPS; i++) {
            const s = i / STEPS;
            // Fluid kinematic spine: rotational drag + whip on spin reversal + dual traveling S-waves
            const spineLag = -smoothOmega * (0.35 * s + 1.08 * s * s) - omegaAccel * 0.22 * s * s;
            const wave1 = Math.sin(simTime * 3.1 * a.freq - s * 5.2 + a.phase) * (0.14 + 0.64 * s * s);
            const wave2 = Math.sin(simTime * 5.3 * a.freq - s * 8.4 + a.phase * 1.63) * (0.26 * s * s * s);
            const curve = a.bend * Math.sin(s * Math.PI * 1.15) + a.curl * curlTighten * mix(ROUND.curlBoost, 1) * s * s * 0.46;
            const theta = baseAngle + a.angle + spineLag + (wave1 + wave2 + curve) * Math.min(1, s * 1.55);
            if (i > 0) {
              px += Math.cos(theta) * step;
              py += Math.sin(theta) * step;
            }
            const taper = Math.pow(s, mix(ROUND.taperPow, 0.85));
            const w0 = mix(ROUND.w0, a.w0), w1 = mix(ROUND.w1, a.w1);
            const r = ((w0 * (1 - taper) + w1 * taper) * 0.5) * (1 - disperseAmt * 0.42 * s);
            pts.push({ x: px, y: py, r: Math.max(1.5, r) });
          }
          armPaths[aIdx].setAttribute('d', buildTaperedRibbonPath(pts, mix(ROUND.cap, 1.32)));
          armPaths[aIdx].setAttribute('opacity', (1 - disperseAmt * 0.62).toFixed(3));
          anchorTips.push({ pts, thetaOut: baseAngle + a.angle });
        }

        // Hub & halo breathe organically
        const hubR = 12.4 * (0.93 + 0.09 * Math.sin(simTime * 1.6)) * (1 - disperseAmt * 0.25);
        hubEl.setAttribute('r', hubR.toFixed(2));
        hubEl.setAttribute('opacity', (1 - disperseAmt * 0.48).toFixed(3));
        haloEl.setAttribute('r', (26 + 8 * Math.sin(simTime * 1.2) + disperseAmt * 14).toFixed(2));

        // Digital voxels peel off actual writhing tentacle spine points
        for (let vIdx = 0; vIdx < voxels.length; vIdx++) {
          const v = voxels[vIdx];
          if (disperseAmt <= 0.02) {
            v.el.setAttribute('opacity', '0');
            continue;
          }
          const armInfo = anchorTips[v.armIdx];
          const spineIdx = Math.min(STEPS, Math.max(1, Math.round(v.sFrac * STEPS)));
          const originPt = armInfo.pts[spineIdx] || { x: 64, y: 64 };
          const outAng = Math.atan2(originPt.y - 64, originPt.x - 64) + v.tangentSign * disperseAmt * 0.85;
          const burst = v.radialBoost * disperseAmt;
          const jitterX = Math.sin(simTime * 7.5 + v.spinSeed) * 1.8 * disperseAmt;
          const jitterY = Math.cos(simTime * 7.0 + v.spinSeed * 1.3) * 1.8 * disperseAmt;
          const vx = originPt.x + Math.cos(outAng) * burst + jitterX - v.size * 0.5;
          const vy = originPt.y + Math.sin(outAng) * burst + jitterY - v.size * 0.5;
          v.el.setAttribute('x', vx.toFixed(2));
          v.el.setAttribute('y', vy.toFixed(2));
          const blink = 0.65 + 0.35 * Math.sin(simTime * 12 + v.spinSeed * 2);
          v.el.setAttribute('opacity', (Math.min(1, disperseAmt * 1.35) * blink).toFixed(3));
        }

        // Central Magenta Eye / Light: tracks pointer, opens wider on shrink/dispersion
        const rect = svg.getBoundingClientRect();
        if (rect.width > 0 && pointer.active) {
          const cx = rect.left + rect.width * 0.5;
          const cy = rect.top + rect.height * 0.5;
          const dx = pointer.x - cx;
          const dy = pointer.y - cy;
          const d = Math.hypot(dx, dy) || 1;
          const maxShift = 2.8;
          const targetX = (dx / d) * Math.min(maxShift, d * 0.03);
          const targetY = (dy / d) * Math.min(maxShift, d * 0.03);
          pupilX += (targetX - pupilX) * Math.min(1, dt * 10);
          pupilY += (targetY - pupilY) * Math.min(1, dt * 10);
        } else {
          pupilX += (Math.sin(simTime * 0.9) * 1.4 - pupilX) * Math.min(1, dt * 4);
          pupilY += (Math.cos(simTime * 0.7) * 0.9 - pupilY) * Math.min(1, dt * 4);
        }

        const shrinkWake = Math.max(0, 1 - globalPulse) * 2.2;
        const eyeEnergy = Math.min(1, 0.32 + disperseAmt * 0.85 + shrinkWake + (hovered ? 0.25 : 0) + (thinking ? 0.35 : 0));
        const eyeScale = 0.82 + eyeEnergy * 0.44;
        eyeGroupEl.setAttribute('transform', `translate(${(64 + pupilX).toFixed(2)} ${(64 + pupilY).toFixed(2)}) scale(${eyeScale.toFixed(3)}) translate(-64 -64)`);
        eyeAuraEl.setAttribute('r', (11 + eyeEnergy * 15).toFixed(2));
        eyeAuraEl.setAttribute('opacity', (0.35 + eyeEnergy * 0.65).toFixed(3));
        eyeRingEl.setAttribute('r', (10 + disperseAmt * 11).toFixed(2));
        eyeRingEl.setAttribute('opacity', (disperseAmt * 0.75).toFixed(3));
        socketEl.setAttribute('fill-opacity', (0.55 + eyeEnergy * 0.4).toFixed(3));
        irisEl.setAttribute('fill', disperseAmt > 0.3 ? '#ff3ca0' : '#e61478');
      }
      // Nothing to draw (welcome hidden, or reduced motion): sleep instead of waking 60 times a second.
      if (visible && !reduced()) requestAnimationFrame(frame);
      else logoSleeping = true;
    }

    let logoSleeping = false;
    function wakeLogo() {
      if (!logoSleeping) return;
      logoSleeping = false;
      lastTs = typeof performance !== 'undefined' ? performance.now() : Date.now();
      requestAnimationFrame(frame);
    }

    // Pages without their own visibility hooks: wake when the tab comes back.
    if (!opts.isVisible) document.addEventListener('visibilitychange', () => { if (!document.hidden) wakeLogo(); });

    requestAnimationFrame(frame);
    const ctrl = {
      triggerDispersion(...args) { wakeLogo(); return triggerDispersion(...args); },
      setThinking(b) { thinking = !!b; wakeLogo(); },
      wake: wakeLogo
    };
    mounted.push(ctrl);
    return ctrl;
  }

  window.AssimilisLogo = { mount };
})();
