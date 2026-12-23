/*
 * HES-GFX — Offline Max-Graphics 3D Toolkit for HES Forged Addons
 * Runs 100% locally inside the sealed WebView alongside Three.js (no CDN / no network).
 * Provides PBR scene setup, procedural CanvasTextures, 3D prefabs, spatial WebAudio synth,
 * dual mobile touch controls, and lightweight arcade/3D physics helpers.
 */
(function (global) {
  'use strict';

  function hasThree() {
    return typeof global.THREE !== 'undefined' && global.THREE;
  }

  function makeCanvasTex(size, drawFn, repeat) {
    var c = document.createElement('canvas');
    c.width = size;
    c.height = size;
    var ctx = c.getContext('2d');
    drawFn(ctx, size);
    if (!hasThree()) return c;
    var tex = new THREE.CanvasTexture(c);
    tex.wrapS = THREE.RepeatWrapping;
    tex.wrapT = THREE.RepeatWrapping;
    if (repeat) tex.repeat.set(repeat[0] || 1, repeat[1] || 1);
    tex.anisotropy = 4;
    tex.needsUpdate = true;
    return tex;
  }

  var textures = {
    asphalt: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#181b22';
        ctx.fillRect(0, 0, s, s);
        for (var i = 0; i < 4200; i++) {
          var v = 18 + ((Math.random() * 28) | 0);
          ctx.fillStyle = 'rgb(' + v + ',' + (v + 2) + ',' + (v + 6) + ')';
          ctx.fillRect((Math.random() * s) | 0, (Math.random() * s) | 0, 2, 2);
        }
        ctx.fillStyle = 'rgba(160,107,242,0.22)';
        ctx.fillRect(0, 0, 6, s);
        ctx.fillRect(s - 6, 0, 6, s);
        ctx.fillStyle = 'rgba(251,191,36,0.75)';
        ctx.fillRect(s * 0.5 - 3, 18, 6, s * 0.36);
        ctx.fillRect(s * 0.5 - 3, s * 0.58, 6, s * 0.32);
      }, rep || [1, 8]);
    },
    carbonFiber: function (rep) {
      return makeCanvasTex(128, function (ctx, s) {
        ctx.fillStyle = '#10141c';
        ctx.fillRect(0, 0, s, s);
        var step = 16;
        for (var y = 0; y < s; y += step) {
          for (var x = 0; x < s; x += step) {
            var alt = ((x + y) / step) % 2 === 0;
            var g = ctx.createLinearGradient(x, y, x + step, y + step);
            g.addColorStop(0, alt ? '#232938' : '#121620');
            g.addColorStop(1, alt ? '#11151f' : '#2a3245');
            ctx.fillStyle = g;
            ctx.fillRect(x, y, step - 1, step - 1);
          }
        }
      }, rep || [4, 4]);
    },
    brushedMetal: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        var g = ctx.createLinearGradient(0, 0, 0, s);
        g.addColorStop(0, '#5a6578');
        g.addColorStop(0.5, '#8996ab');
        g.addColorStop(1, '#4c5668');
        ctx.fillStyle = g;
        ctx.fillRect(0, 0, s, s);
        for (var y = 0; y < s; y += 2) {
          ctx.fillStyle = 'rgba(255,255,255,' + (Math.random() * 0.08).toFixed(3) + ')';
          ctx.fillRect(0, y, s, 1);
        }
      }, rep || [2, 2]);
    },
    neonGrid: function (color, rep) {
      var col = color || '#a06bf2';
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#070b14';
        ctx.fillRect(0, 0, s, s);
        ctx.strokeStyle = col;
        ctx.lineWidth = 2;
        ctx.globalAlpha = 0.65;
        ctx.strokeRect(1, 1, s - 2, s - 2);
        ctx.globalAlpha = 0.22;
        ctx.lineWidth = 1;
        for (var i = 32; i < s; i += 32) {
          ctx.beginPath(); ctx.moveTo(i, 0); ctx.lineTo(i, s); ctx.stroke();
          ctx.beginPath(); ctx.moveTo(0, i); ctx.lineTo(s, i); ctx.stroke();
        }
      }, rep || [16, 16]);
    },
    terrainNoise: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#1f3324';
        ctx.fillRect(0, 0, s, s);
        for (var i = 0; i < 3600; i++) {
          var r = 24 + ((Math.random() * 28) | 0);
          var g = 45 + ((Math.random() * 44) | 0);
          var b = 26 + ((Math.random() * 22) | 0);
          ctx.fillStyle = 'rgb(' + r + ',' + g + ',' + b + ')';
          ctx.fillRect((Math.random() * s) | 0, (Math.random() * s) | 0, 3, 3);
        }
      }, rep || [6, 6]);
    },
    waterNormal: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#0a2a4a';
        ctx.fillRect(0, 0, s, s);
        for (var y = 0; y < s; y += 8) {
          ctx.strokeStyle = 'rgba(125,211,252,0.22)';
          ctx.beginPath();
          for (var x = 0; x <= s; x += 16) {
            var yy = y + Math.sin((x / s) * Math.PI * 4 + y) * 3;
            if (x === 0) ctx.moveTo(x, yy); else ctx.lineTo(x, yy);
          }
          ctx.stroke();
        }
      }, rep || [6, 6]);
    },
    wood: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#4a2f1d';
        ctx.fillRect(0, 0, s, s);
        for (var y = 0; y < s; y += 3) {
          ctx.fillStyle = y % 6 === 0 ? 'rgba(20,10,5,0.25)' : 'rgba(160,110,70,0.12)';
          ctx.fillRect(0, y, s, 2);
        }
      }, rep || [2, 2]);
    },
    marble: function (rep) {
      return makeCanvasTex(256, function (ctx, s) {
        ctx.fillStyle = '#dde4ec';
        ctx.fillRect(0, 0, s, s);
        ctx.strokeStyle = 'rgba(80,95,120,0.22)';
        ctx.lineWidth = 2;
        for (var i = 0; i < 14; i++) {
          ctx.beginPath();
          var y = Math.random() * s;
          ctx.moveTo(0, y);
          ctx.bezierCurveTo(s * 0.3, y + (Math.random() - 0.5) * 60, s * 0.7, y + (Math.random() - 0.5) * 60, s, y + (Math.random() - 0.5) * 40);
          ctx.stroke();
        }
      }, rep || [2, 2]);
    }
  };

  function createScene(opts) {
    opts = opts || {};
    if (!hasThree()) throw new Error('Three.js runtime not loaded');
    var container = opts.container || document.body;
    var w = opts.width || container.clientWidth || window.innerWidth || 360;
    var h = opts.height || container.clientHeight || window.innerHeight || 640;

    var renderer = new THREE.WebGLRenderer({ antialias: opts.antialias !== false, powerPreference: 'high-performance', alpha: !!opts.alpha });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, opts.maxDpr || 2));
    renderer.setSize(w, h);
    renderer.shadowMap.enabled = opts.shadows !== false;
    renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    if (typeof THREE.ACESFilmicToneMapping !== 'undefined') {
      renderer.toneMapping = THREE.ACESFilmicToneMapping;
      renderer.toneMappingExposure = opts.exposure || 1.15;
    }
    if (opts.append !== false && renderer.domElement.parentNode !== container) {
      container.appendChild(renderer.domElement);
    }

    var scene = new THREE.Scene();
    var bg = opts.background !== undefined ? opts.background : 0x070a12;
    scene.background = new THREE.Color(bg);
    if (opts.fog !== false) {
      scene.fog = new THREE.FogExp2(bg, opts.fogDensity || 0.012);
    }

    var camera = new THREE.PerspectiveCamera(opts.fov || 60, w / Math.max(1, h), opts.near || 0.1, opts.far || 500);
    camera.position.set(0, 6, 14);

    var hemi = new THREE.HemisphereLight(opts.skyColor || 0xcdb2fb, opts.groundColor || 0x111827, opts.hemiIntensity || 0.7);
    scene.add(hemi);

    var sun = new THREE.DirectionalLight(opts.sunColor || 0xffffff, opts.sunIntensity || 1.25);
    sun.position.set(18, 32, 16);
    if (opts.shadows !== false) {
      sun.castShadow = true;
      sun.shadow.mapSize.width = 1024;
      sun.shadow.mapSize.height = 1024;
      sun.shadow.camera.near = 1;
      sun.shadow.camera.far = 120;
      var d = opts.shadowExtent || 35;
      sun.shadow.camera.left = -d;
      sun.shadow.camera.right = d;
      sun.shadow.camera.top = d;
      sun.shadow.camera.bottom = -d;
    }
    scene.add(sun);

    var rim = new THREE.DirectionalLight(opts.rimColor || 0xa06bf2, opts.rimIntensity || 0.45);
    rim.position.set(-16, 10, -20);
    scene.add(rim);

    // Resize listener
    function onResize() {
      var nw = container.clientWidth || window.innerWidth || 360;
      var nh = container.clientHeight || window.innerHeight || 640;
      camera.aspect = nw / Math.max(1, nh);
      camera.updateProjectionMatrix();
      renderer.setSize(nw, nh);
    }
    window.addEventListener('resize', onResize);

    var clock = new THREE.Clock();
    var running = false;
    var rafId = 0;
    var tickFn = null;

    function loop() {
      if (!running) return;
      rafId = requestAnimationFrame(loop);
      if (document.hidden) return;
      var dt = Math.min(clock.getDelta(), 0.05);
      if (tickFn) tickFn(dt, clock.elapsedTime);
      renderer.render(scene, camera);
    }

    return {
      scene: scene,
      camera: camera,
      renderer: renderer,
      sun: sun,
      hemi: hemi,
      rim: rim,
      clock: clock,
      resize: onResize,
      start: function (fn) {
        tickFn = fn || tickFn;
        if (!running) {
          running = true;
          clock.getDelta();
          loop();
        }
      },
      stop: function () {
        running = false;
        if (rafId) cancelAnimationFrame(rafId);
      }
    };
  }

  var prefabs = {
    sportsCar: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var paint = new THREE.MeshStandardMaterial({
        color: opts.color || 0xa06bf2,
        metalness: 0.72,
        roughness: 0.22,
        emissive: opts.emissive || 0x031826
      });
      var dark = new THREE.MeshStandardMaterial({ color: 0x111622, metalness: 0.4, roughness: 0.5 });
      var glass = new THREE.MeshStandardMaterial({ color: 0x0f172a, metalness: 0.9, roughness: 0.08 });
      var glow = new THREE.MeshStandardMaterial({ color: 0xcdb2fb, emissive: 0xa06bf2, emissiveIntensity: 2.0 });
      var tail = new THREE.MeshStandardMaterial({ color: 0xf87171, emissive: 0xef4444, emissiveIntensity: 2.2 });

      var body = new THREE.Mesh(new THREE.BoxGeometry(2.0, 0.55, 4.4), paint);
      body.position.y = 0.52;
      body.castShadow = true;
      g.add(body);

      var cabin = new THREE.Mesh(new THREE.BoxGeometry(1.55, 0.48, 2.0), glass);
      cabin.position.set(0, 0.98, -0.15);
      cabin.castShadow = true;
      g.add(cabin);

      var spoiler = new THREE.Mesh(new THREE.BoxGeometry(1.95, 0.08, 0.35), dark);
      spoiler.position.set(0, 0.96, 2.02);
      g.add(spoiler);

      var headL = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.12, 0.08), glow);
      headL.position.set(-0.62, 0.54, -2.21);
      var headR = headL.clone(); headR.position.x = 0.62;
      g.add(headL, headR);

      var tailBar = new THREE.Mesh(new THREE.BoxGeometry(1.76, 0.11, 0.08), tail);
      tailBar.position.set(0, 0.58, 2.21);
      g.add(tailBar);

      var wheelGeo = new THREE.CylinderGeometry(0.36, 0.36, 0.28, 16);
      wheelGeo.rotateZ(Math.PI / 2);
      var wPos = [[-1.02, 0.36, -1.35], [1.02, 0.36, -1.35], [-1.02, 0.36, 1.35], [1.02, 0.36, 1.35]];
      g.userData.wheels = [];
      wPos.forEach(function (p) {
        var w = new THREE.Mesh(wheelGeo, dark);
        w.position.set(p[0], p[1], p[2]);
        w.castShadow = true;
        g.add(w);
        g.userData.wheels.push(w);
      });
      return g;
    },
    cyberTank: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var armor = new THREE.MeshStandardMaterial({ color: opts.color || 0x334155, metalness: 0.65, roughness: 0.35 });
      var accent = new THREE.MeshStandardMaterial({ color: opts.accent || 0xa06bf2, emissive: opts.accent || 0xa06bf2, emissiveIntensity: 1.3 });
      var hull = new THREE.Mesh(new THREE.BoxGeometry(2.4, 0.75, 3.6), armor);
      hull.position.y = 0.6;
      hull.castShadow = true;
      g.add(hull);
      var turret = new THREE.Group();
      turret.position.set(0, 1.12, 0);
      var dome = new THREE.Mesh(new THREE.BoxGeometry(1.5, 0.55, 1.8), armor);
      dome.castShadow = true;
      turret.add(dome);
      var barrel = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.15, 2.6, 12), armor);
      barrel.rotation.x = Math.PI / 2;
      barrel.position.set(0, 0.05, -1.8);
      turret.add(barrel);
      var strip = new THREE.Mesh(new THREE.BoxGeometry(1.56, 0.08, 0.2), accent);
      strip.position.set(0, 0.1, -0.88);
      turret.add(strip);
      g.add(turret);
      g.userData.turret = turret;
      return g;
    },
    drone: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var bodyMat = new THREE.MeshStandardMaterial({ color: 0x1e293b, metalness: 0.7, roughness: 0.25 });
      var coreMat = new THREE.MeshStandardMaterial({ color: opts.color || 0xa06bf2, emissive: opts.color || 0xa06bf2, emissiveIntensity: 1.8 });
      g.add(new THREE.Mesh(new THREE.OctahedronGeometry(0.55, 1), bodyMat));
      var eye = new THREE.Mesh(new THREE.SphereGeometry(0.22, 12, 12), coreMat);
      eye.position.z = -0.45;
      g.add(eye);
      var ring = new THREE.Mesh(new THREE.TorusGeometry(0.95, 0.04, 8, 28), coreMat);
      ring.rotation.x = Math.PI / 2;
      g.add(ring);
      return g;
    },
    fpsWeapon: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var metal = new THREE.MeshStandardMaterial({ color: 0x1f2937, metalness: 0.8, roughness: 0.25 });
      var glow = new THREE.MeshStandardMaterial({ color: opts.color || 0xa06bf2, emissive: opts.color || 0xa06bf2, emissiveIntensity: 1.6 });
      var receiver = new THREE.Mesh(new THREE.BoxGeometry(0.14, 0.18, 0.68), metal);
      g.add(receiver);
      var barrel = new THREE.Mesh(new THREE.CylinderGeometry(0.032, 0.038, 0.45, 10), metal);
      barrel.rotation.x = Math.PI / 2;
      barrel.position.set(0, 0.03, -0.48);
      g.add(barrel);
      var rail = new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.025, 0.56), glow);
      rail.position.set(0, 0.105, -0.08);
      g.add(rail);
      g.position.set(0.28, -0.24, -0.55);
      return g;
    },
    cityBlock: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var count = opts.count || 12;
      var spread = opts.spread || 40;
      var bMat = new THREE.MeshStandardMaterial({ color: 0x0f172a, metalness: 0.55, roughness: 0.35 });
      var wMat = new THREE.MeshStandardMaterial({ color: opts.accent || 0xa06bf2, emissive: opts.accent || 0xa06bf2, emissiveIntensity: 1.4 });
      for (var i = 0; i < count; i++) {
        var bw = 2.5 + Math.random() * 4.5;
        var bd = 2.5 + Math.random() * 4.5;
        var bh = 6 + Math.random() * 22;
        var m = new THREE.Mesh(new THREE.BoxGeometry(bw, bh, bd), bMat);
        var side = i % 2 === 0 ? -1 : 1;
        m.position.set(side * (9 + Math.random() * (spread * 0.5)), bh / 2, (Math.random() - 0.5) * spread * 2);
        m.castShadow = true;
        m.receiveShadow = true;
        g.add(m);
        var roof = new THREE.Mesh(new THREE.BoxGeometry(bw + 0.12, 0.18, bd + 0.12), wMat);
        roof.position.set(m.position.x, bh + 0.1, m.position.z);
        g.add(roof);
      }
      return g;
    },
    terrainChunk: function (opts) {
      opts = opts || {};
      var size = opts.size || 120;
      var seg = opts.segments || 36;
      var amp = opts.amplitude || 3.5;
      var geo = new THREE.PlaneGeometry(size, size, seg, seg);
      geo.rotateX(-Math.PI / 2);
      var pos = geo.attributes.position;
      for (var i = 0; i < pos.count; i++) {
        var x = pos.getX(i), z = pos.getZ(i);
        pos.setY(i, (Math.sin(x * 0.08) * Math.cos(z * 0.08) + Math.sin((x + z) * 0.04) * 0.5) * amp);
      }
      geo.computeVertexNormals();
      var mat = new THREE.MeshStandardMaterial({ map: textures.terrainNoise(), roughness: 0.85, metalness: 0.05 });
      var mesh = new THREE.Mesh(geo, mat);
      mesh.receiveShadow = true;
      return mesh;
    },
    hologramRing: function (opts) {
      opts = opts || {};
      var g = new THREE.Group();
      var col = opts.color || 0xa06bf2;
      var mat = new THREE.MeshBasicMaterial({ color: col, transparent: true, opacity: 0.8, wireframe: !!opts.wireframe });
      var r1 = new THREE.Mesh(new THREE.TorusGeometry(opts.radius || 2.0, 0.035, 10, 48), mat);
      r1.rotation.x = Math.PI / 2;
      var r2 = new THREE.Mesh(new THREE.TorusGeometry((opts.radius || 2.0) * 0.72, 0.025, 8, 36), mat);
      r2.rotation.x = Math.PI / 2;
      g.add(r1, r2);
      return g;
    },
    particleEmitter: function (opts) {
      opts = opts || {};
      var count = opts.count || 120;
      var geo = new THREE.BufferGeometry();
      var pos = new Float32Array(count * 3);
      var vel = new Float32Array(count * 3);
      for (var i = 0; i < count; i++) {
        pos[i * 3] = (Math.random() - 0.5) * (opts.spread || 1);
        pos[i * 3 + 1] = Math.random() * (opts.spread || 1);
        pos[i * 3 + 2] = (Math.random() - 0.5) * (opts.spread || 1);
        vel[i * 3] = (Math.random() - 0.5) * (opts.speed || 4);
        vel[i * 3 + 1] = Math.random() * (opts.speed || 4);
        vel[i * 3 + 2] = (Math.random() - 0.5) * (opts.speed || 4);
      }
      geo.setAttribute('position', new THREE.BufferAttribute(pos, 3));
      var mat = new THREE.PointsMaterial({ color: opts.color || 0xa06bf2, size: opts.size || 0.16, transparent: true, opacity: 0.9 });
      var pts = new THREE.Points(geo, mat);
      pts.userData.update = function (dt) {
        var p = geo.attributes.position.array;
        for (var i = 0; i < count; i++) {
          p[i * 3] += vel[i * 3] * dt;
          p[i * 3 + 1] += vel[i * 3 + 1] * dt;
          p[i * 3 + 2] += vel[i * 3 + 2] * dt;
          vel[i * 3 + 1] -= (opts.gravity || 5) * dt;
        }
        geo.attributes.position.needsUpdate = true;
      };
      return pts;
    },
    muzzleFlash: function (color) {
      var mat = new THREE.MeshBasicMaterial({ color: color || 0xfbbf24, transparent: true, opacity: 0.9 });
      return new THREE.Mesh(new THREE.SphereGeometry(0.18, 8, 8), mat);
    },
    explosion: function (opts) {
      return prefabs.particleEmitter({ count: (opts && opts.count) || 90, color: (opts && opts.color) || 0xf97316, speed: 9, size: 0.24, gravity: 6 });
    }
  };

  var _ctx = null;
  function audioCtx() {
    if (!_ctx) {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (AC) _ctx = new AC();
    }
    if (_ctx && _ctx.state === 'suspended') {
      try { _ctx.resume(); } catch (_) {}
    }
    return _ctx;
  }

  var audio = {
    tone: function (freq, dur, type, vol) {
      var ac = audioCtx();
      if (!ac) return;
      var o = ac.createOscillator(), g = ac.createGain();
      o.type = type || 'sine';
      o.frequency.setValueAtTime(freq || 440, ac.currentTime);
      g.gain.setValueAtTime(vol || 0.12, ac.currentTime);
      g.gain.exponentialRampToValueAtTime(0.001, ac.currentTime + (dur || 0.15));
      o.connect(g); g.connect(ac.destination);
      o.start(); o.stop(ac.currentTime + (dur || 0.15));
    },
    laser: function () {
      var ac = audioCtx(); if (!ac) return;
      var o = ac.createOscillator(), g = ac.createGain();
      o.type = 'sawtooth';
      o.frequency.setValueAtTime(920, ac.currentTime);
      o.frequency.exponentialRampToValueAtTime(140, ac.currentTime + 0.14);
      g.gain.setValueAtTime(0.12, ac.currentTime);
      g.gain.exponentialRampToValueAtTime(0.001, ac.currentTime + 0.14);
      o.connect(g); g.connect(ac.destination);
      o.start(); o.stop(ac.currentTime + 0.15);
    },
    boom: function () {
      var ac = audioCtx(); if (!ac) return;
      var o = ac.createOscillator(), g = ac.createGain();
      o.type = 'triangle';
      o.frequency.setValueAtTime(140, ac.currentTime);
      o.frequency.exponentialRampToValueAtTime(28, ac.currentTime + 0.35);
      g.gain.setValueAtTime(0.22, ac.currentTime);
      g.gain.exponentialRampToValueAtTime(0.001, ac.currentTime + 0.35);
      o.connect(g); g.connect(ac.destination);
      o.start(); o.stop(ac.currentTime + 0.36);
    },
    hit: function () { audio.tone(240, 0.09, 'square', 0.1); },
    pickup: function () { audio.tone(587, 0.08, 'sine', 0.1); setTimeout(function () { audio.tone(880, 0.12, 'sine', 0.1); }, 70); }
  };

  var controls = {
    joystick: function (parent, opts) {
      opts = opts || {};
      var size = opts.size || 110;
      var base = document.createElement('div');
      base.style.cssText = 'position:fixed;bottom:' + (opts.bottom || 22) + 'px;' + (opts.right ? 'right:' + opts.right : 'left:' + (opts.left || 20)) +
        'px;width:' + size + 'px;height:' + size + 'px;border-radius:50%;border:2px solid rgba(160,107,242,0.45);background:rgba(11,13,18,0.45);touch-action:none;z-index:40;';
      var knob = document.createElement('div');
      knob.style.cssText = 'position:absolute;left:50%;top:50%;width:44px;height:44px;margin:-22px 0 0 -22px;border-radius:50%;background:rgba(160,107,242,0.75);pointer-events:none;';
      base.appendChild(knob);
      (parent || document.body).appendChild(base);
      var state = { x: 0, y: 0, active: false, el: base };
      var pid = null;
      function update(cx, cy) {
        var r = base.getBoundingClientRect();
        var dx = cx - (r.left + r.width / 2);
        var dy = cy - (r.top + r.height / 2);
        var max = r.width * 0.38;
        var dist = Math.hypot(dx, dy);
        if (dist > max) { dx = dx / dist * max; dy = dy / dist * max; }
        knob.style.transform = 'translate(' + dx + 'px,' + dy + 'px)';
        state.x = dx / max;
        state.y = dy / max;
      }
      base.addEventListener('pointerdown', function (e) { pid = e.pointerId; state.active = true; base.setPointerCapture(pid); update(e.clientX, e.clientY); });
      base.addEventListener('pointermove', function (e) { if (e.pointerId === pid) update(e.clientX, e.clientY); });
      function end(e) { if (e.pointerId === pid) { pid = null; state.active = false; state.x = 0; state.y = 0; knob.style.transform = 'translate(0,0)'; } }
      base.addEventListener('pointerup', end);
      base.addEventListener('pointercancel', end);
      return state;
    }
  };

  var physics = {
    aabb: function (a, b) {
      return Math.abs(a.x - b.x) * 2 < (a.w + b.w) && Math.abs(a.y - b.y) * 2 < (a.h + b.h) && Math.abs((a.z || 0) - (b.z || 0)) * 2 < ((a.d || 1) + (b.d || 1));
    },
    sphere: function (a, b, rSum) {
      var dx = a.x - b.x, dy = (a.y || 0) - (b.y || 0), dz = (a.z || 0) - (b.z || 0);
      return dx * dx + dy * dy + dz * dz <= rSum * rSum;
    },
    lerp: function (a, b, t) { return a + (b - a) * Math.max(0, Math.min(1, t)); },
    clamp: function (v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
  };

  global.HESGFX = {
    version: '1.0.0',
    createScene: createScene,
    textures: textures,
    prefabs: prefabs,
    audio: audio,
    controls: controls,
    physics: physics
  };
})(window);
