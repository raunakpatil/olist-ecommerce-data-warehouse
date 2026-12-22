// The film set. Everything in the explainer films is built from these few props, on one seamless coloured floor.
// Time comes from the narrator: L(i) is when line i starts, W(i, 'word') is when a word is spoken.
import * as THREE from 'three';
import { folk } from './assets/folk.js';

export const C = { ink: 0x0d0b2e, white: 0xffffff, go: 0x5546f5, lime: 0xc8fb5b, orange: 0xff8358, mint: 0x5fdcc0, lilac: 0xa897ff, pink: 0xff9de6, red: 0xf0405a, box: 0xffa585, grey: 0xd9d5ee };
const css = (c) => (typeof c === 'string' ? c : `#${c.toString(16).padStart(6, '0')}`), PX = 200;
export const seed = (n) => { let a = n * 1831565813 | 0; return () => { a = a + 0x6d2b79f5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; };

export function clock(times, gap = 0.42, lead = 0.7) {
  const at = []; let t = lead; times.forEach((x) => { at.push(t); t += x.d + gap; });
  return { L: (i, f = 0) => at[i] + f * times[i].d, E: (i) => at[i] + times[i].d, total: Math.ceil((t + 1.3) * 30) / 30,
    W: (i, word, nth = 0) => { const hits = times[i].w.filter(([x]) => x === word.toLowerCase()); if (!hits[nth]) throw new Error(`line ${i} has no "${word}": ${times[i].w.map((x) => x[0]).join(' ')}`); return at[i] + hits[nth][1]; } };
}

export async function shoot(id, times, ground, film) {
  await Promise.all(['800 60px Barlow', '600 40px Barlow', '600 40px "Overpass Mono"', '400 40px "Overpass Mono"'].map((f) => document.fonts.load(f, 'São Paulo 4190 ★')));
  const canvas = document.getElementById('set'), renderer = new THREE.WebGLRenderer({ canvas, antialias: true, preserveDrawingBuffer: true }), scene = new THREE.Scene(), camera = new THREE.PerspectiveCamera(30, 16 / 9, 0.1, 300);
  renderer.setPixelRatio(1); renderer.setSize(1920, 1080, false); renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  const back = new THREE.Color(ground); scene.background = back;
  const env = (() => { const s = new THREE.Scene(); s.background = new THREE.Color(0x8d86c8); const lamp = (c, k, w, h, x, y, z) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ color: new THREE.Color(c).multiplyScalar(k), side: THREE.DoubleSide })); m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m); }; lamp(0xffffff, 5, 5, 2, 0, 6, 2); lamp(0xffffff, 3, 1, 6, -6, 2, 3); lamp(0xffe3d0, 2, 2, 5, 6, 1, 2); const g = new THREE.PMREMGenerator(renderer); return g.fromScene(s, 0.03).texture; })();
  const hemi = new THREE.HemisphereLight(0xffffff, 0xcfc8ff, 1.75), sun = new THREE.DirectionalLight(0xffffff, 2.1); scene.add(hemi, sun, sun.target); sun.castShadow = true; sun.shadow.mapSize.set(4096, 4096); sun.shadow.radius = 7; sun.shadow.bias = -0.0006; sun.shadow.normalBias = 0.03; Object.assign(sun.shadow.camera, { left: -17, right: 17, top: 14, bottom: -8, near: 1, far: 60 });
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(900, 60), new THREE.ShadowMaterial({ color: 0x0d0b2e, opacity: 0.2 })); floor.rotation.x = -Math.PI / 2; floor.receiveShadow = true; scene.add(floor);

  const make = folk(THREE, env), { gloss, add, ball } = make, tl = gsap.timeline({ paused: true }), { L, E, W, total } = clock(times), acts = [], live = [];
  const plastic = (c, o) => gloss(c, { roughness: 0.42, clearcoat: c === C.ink ? 0.1 : 0.5, envMapIntensity: c === C.ink ? 0.08 : 0.55, ...o });
  const put = (o, x = 0, y = 0, z = 0, parent = scene) => { o.position.set(x, y, z); parent.add(o); return o; };
  const group = (x, y, z, parent) => put(new THREE.Group(), x, y, z, parent);

  // a painted face: paint(ctx, w, h) in pixels
  const face = (w, h, paint) => { const c = document.createElement('canvas'); c.width = Math.round(w * PX); c.height = Math.round(h * PX); const g = c.getContext('2d'), t = new THREE.CanvasTexture(c); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8; const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ map: t, transparent: true, depthWrite: false })); m.paint = (...a) => { g.clearRect(0, 0, c.width, c.height); paint(g, c.width, c.height, ...a); t.needsUpdate = true; }; m.renderOrder = 2; return m; };
  const shape = (w, h, r) => { const s = new THREE.Shape(), x = -w / 2, y = -h / 2; s.moveTo(x + r, y); s.lineTo(x + w - r, y); s.absarc(x + w - r, y + r, r, -Math.PI / 2, 0); s.lineTo(x + w, y + h - r); s.absarc(x + w - r, y + h - r, r, 0, Math.PI / 2); s.lineTo(x + r, y + h); s.absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI); s.lineTo(x, y + r); s.absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5); return s; };
  // a slab: a thick rounded card that stands up and faces the camera
  const slab = (w, h, paint, { color = C.white, d = 0.18, r = Math.min(0.16, h * 0.3), arg } = {}) => {
    const g = new THREE.Group(), b = 0.035, geo = new THREE.ExtrudeGeometry(shape(w - b * 2, h - b * 2, Math.max(0.02, r - b)), { depth: d - b * 2, bevelThickness: b, bevelSize: b, bevelSegments: 4, curveSegments: 10 }); geo.translate(0, 0, -d / 2 + b);
    const mat = plastic(color), body = new THREE.Mesh(geo, mat); body.castShadow = body.receiveShadow = true; g.add(body); g.mat = mat; g.w = w; g.h = h;
    if (paint) { const f = face(w, h, paint); f.position.z = d / 2 + 0.006; g.add(f); g.face = f; f.paint(arg); } return g;
  };
  const type = (g, s, x, y, { size = 0.34, w = 600, color = C.ink, a = 'left', mono = false, max } = {}) => { g.font = `${w} ${size * PX}px ${mono ? '"Overpass Mono"' : 'Barlow'}`; if (!mono) g.letterSpacing = `${-0.025 * size * PX}px`; else g.letterSpacing = '0px'; g.fillStyle = css(color); g.textAlign = a; g.textBaseline = 'middle'; g.fillText(String(s), x, y + size * PX * 0.04, max); };
  const card = (text, { w, h = 0.8, size = 0.42, color = C.white, ink = C.ink, mono = false, weight = 800, d } = {}) => { const lines = String(text).split('\n'); const W0 = w || Math.max(...lines.map((s) => s.length)) * size * (mono ? 0.62 : 0.5) + 0.6; return slab(W0, h, (g, cw, ch, t = text) => { const ls = String(t).split('\n'); ls.forEach((s, i) => type(g, s, cw / 2, ch / 2 + (i - (ls.length - 1) / 2) * size * PX * 1.12, { size, w: mono ? 600 : weight, color: ink, a: 'center', mono, max: cw - 30 })); }, { color, d }); };
  const row = (cells, widths, { color = C.white, h = 0.6, ink = C.ink, size = 0.35, w = 600 } = {}) => { const W0 = widths.reduce((a, b) => a + b, 0) + 0.3; return slab(W0, h, (g, cw, ch, cs = cells) => { let x = 0.22 * PX; cs.forEach((c, i) => { type(g, c, x, ch / 2, { size, mono: true, color: ink, w }); x += widths[i] * PX; }); }, { color, r: 0.12 }); };
  const table = (head, rows, widths, { x = 0, top = 4.6, gap = 0.66, z = 0, parent = scene, color = C.ink, h } = {}) => { const hd = row(head, widths, { color, h, ink: C.white, w: 600 }); put(hd, x, top, z, parent); return { head: hd, rows: rows.map((r, i) => put(row(r, widths, { h }), x, top - (i + 1) * gap, z, parent)) }; };
  const code = (lines, w = 5.6, size = 0.32) => { const lh = size * 1.75, h = lines.length * lh + 0.5, g = slab(w, h, null, { color: C.ink, r: 0.24, d: 0.24 }); const bar = slab(w - 0.3, lh * 0.94, null, { color: C.go, d: 0.06, r: 0.1 }); bar.position.z = 0.13; bar.scale.setScalar(0.0001); g.add(bar); g.bar = bar;
    g.lines = lines.map((t, i) => { const f = face(w - 0.4, lh, (c, cw, ch) => { let x = 0.12 * PX; t.split(/(\b[A-Z]{2,}\b(?: BY)?|'[^']*')/).filter(Boolean).forEach((p) => { const k = /^[A-Z]{2,}/.test(p) && p.length > 2, s = p[0] === "'"; type(c, p, x, ch / 2, { size, mono: true, w: k ? 600 : 400, color: k ? C.lime : s ? '#7fe9d2' : C.white }); x += c.measureText(p).width; }); }); f.paint(); f.position.set(0, h / 2 - 0.25 - lh * (i + 0.5), 0.175); f.renderOrder = 4; g.add(f); return f; });
    g.hot = (i, t) => { tl.to(bar.position, { y: g.lines[i].position.y, duration: 0.45, ease: 'power3.out' }, t); tl.to(bar.scale, { x: 1, y: 1, z: 1, duration: 0.35, ease: 'back.out(1.6)' }, t); g.lines.forEach((l, j) => tl.to(l.material, { opacity: i === j ? 1 : 0.4, duration: 0.3 }, t)); }; g.cool = (t) => { g.lines.forEach((l) => tl.to(l.material, { opacity: 1, duration: 0.3 }, t)); tl.to(bar.scale, { x: 0.0001, y: 0.0001, z: 0.0001, duration: 0.3 }, t); }; return g; };
  const parcel = (s = 1, label, color = C.box) => { const g = new THREE.Group(), b = slab(s * 1.2, s * 0.92, null, { color, d: s * 0.95, r: 0.06 }); g.add(b); const tape = add(new THREE.BoxGeometry(s * 0.24, s * 0.935, s * 0.965), plastic(C.lime), [0, 0, 0], g); tape.castShadow = false; if (label) { const l = card(label, { w: s * 0.8, h: s * 0.3, size: s * 0.2, d: 0.05, mono: true }); l.position.set(0, -s * 0.18, s * 0.5); g.add(l); } g.mat = b.mat; g.h = s * 0.92; return g; };
  const starGeo = (() => { const s = new THREE.Shape(); for (let i = 0; i < 10; i++) { const a = Math.PI / 2 + i * Math.PI / 5, r = i % 2 ? 0.235 : 0.5; s[i ? 'lineTo' : 'moveTo'](Math.cos(a) * r, Math.sin(a) * r); } s.closePath(); const g = new THREE.ExtrudeGeometry(s, { depth: 0.1, bevelThickness: 0.06, bevelSize: 0.06, bevelSegments: 4 }); g.translate(0, 0, -0.05); return g; })();
  const star = (on = true, s = 1, color = C.lime) => { const m = new THREE.Mesh(starGeo, plastic(on ? color : 0xb9b2de)); m.castShadow = true; m.scale.setScalar(s); m.mat = m.material; return m; };
  const stars = (n, { s = 1, gap = 1.05, color, of = 5 } = {}) => { const g = new THREE.Group(); g.all = Array.from({ length: of }, (_, i) => put(star(i < n, s, color), (i - (of - 1) / 2) * gap * s, 0, 0, g)); return g; };
  const person = (i, x, z = 0, s = 1) => { const p = make.person(i); p.g.scale.setScalar(s); put(p.g, x, 0.9 * s, z); Object.assign(p.v, { hx: 0.86, hy: 0.36, hz: 0.42 }); acts.push(p); p.s = s; return p; };
  const rod = (a, b, r = 0.045, color = C.ink) => { const A = new THREE.Vector3(...a), B = new THREE.Vector3(...b), d = B.clone().sub(A), g = new THREE.Group(), m = new THREE.Mesh(new THREE.CylinderGeometry(r, r, 1, 14).translate(0, 0.5, 0), plastic(color)); m.castShadow = true; g.position.copy(A); g.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), d.clone().normalize()); g.add(m); g.len = d.length(); m.scale.y = 0.0001; scene.add(g); g.scale.setScalar(0.0001); g.grow = (t, dur = 0.4) => tl.to(g.scale, { x: 1, y: 1, z: 1, duration: 0.01 }, t).to(m.scale, { y: g.len, duration: dur, ease: 'power2.out' }, t); g.mat = m.material; return g; };
  const drum = (color = C.go, s = 1) => { const g = new THREE.Group(); g.discs = [0, 1, 2].map((i) => { const m = add(new THREE.CylinderGeometry(1.35 * s, 1.35 * s, 0.78 * s, 64), plastic(color), [0, (0.42 + i * 0.9) * s, 0], g); return m; }); return g; };
  const badge = (ok, s = 1, c = ok ? C.lime : C.red) => { const g = new THREE.Group(); const m = add(new THREE.CylinderGeometry(0.5, 0.5, 0.16, 48), plastic(c), [0, 0, 0], g); m.rotation.x = Math.PI / 2; const p = plastic(ok ? C.ink : C.white), bar = (x, y, l, r) => { const b = add(new THREE.CapsuleGeometry(0.06, l, 6, 12), p, [x, y, 0.1], g); b.rotation.z = r; }; if (ok) { bar(-0.14, -0.06, 0.16, 0.78); bar(0.08, 0.02, 0.36, -0.62); } else { bar(0, 0, 0.4, 0.78); bar(0, 0, 0.4, -0.78); } g.scale.setScalar(s); g.s = s; return g; };
  const many = (geo, n, colors) => { const m = new THREE.InstancedMesh(geo, plastic(0xffffff), n); m.castShadow = m.receiveShadow = true; m.frustumCulled = false; const c = new THREE.Color(), M = new THREE.Matrix4(), q = new THREE.Quaternion(), e = new THREE.Euler(), p = new THREE.Vector3(), s = new THREE.Vector3(); m.color2 = (i, v) => m.setColorAt(i, c.set(v)); m.at = (i, x, y, z, k = 1, rx = 0, ry = 0, rz = 0) => m.setMatrixAt(i, M.compose(p.set(x, y, z), q.setFromEuler(e.set(rx, ry, rz)), s.set(k, k, k))); for (let i = 0; i < n; i++) m.color2(i, colors ? colors(i) : 0xffffff); scene.add(m); return m; };

  // ---- acting ----
  const lens = { x: 0, y: 3.6, z: 14.6, tx: 0, ty: 3.05, tz: 0, fov: 30 }, cam = (o, t, d = 1, ease = 'power3.inOut') => tl.to(lens, { ...o, duration: d, ease }, t);
  const look = (x, t, d = 1, o = {}) => cam({ x, tx: x, y: 3.6, z: 14.6, ty: 3.05, ...o }, t, d);
  const size = (o) => o.base ?? (o.base = o.scale.x);
  const pop = (o, t, d = 0.6, ease = 'back.out(1.7)') => { const s = size(o); o.scale.setScalar(0.0001); tl.to(o.scale, { x: s, y: s, z: s, duration: d, ease }, t); return o; };
  const gone = (o, t, d = 0.3) => tl.to(o.scale, { x: 0.0001, y: 0.0001, z: 0.0001, duration: d, ease: 'power2.in' }, t);
  const go = (o, p, t, d = 0.8, ease = 'power3.inOut') => { const pos = {}, rot = {}; for (const k in p) if ('xyz'.includes(k)) pos[k] = p[k]; else if (k[0] === 'r') rot[k[1]] = p[k]; if (Object.keys(pos).length) tl.to(o.position, { ...pos, duration: d, ease }, t); if (Object.keys(rot).length) tl.to(o.rotation, { ...rot, duration: d, ease }, t); if (p.s) tl.to(o.scale, { x: p.s, y: p.s, z: p.s, duration: d, ease }, t); };
  const drop = (o, t, h = 7, d = 0.75) => { const y = o.position.y; o.position.y = y + h; tl.to(o.position, { y, duration: d, ease: 'bounce.out' }, t); const s = size(o); o.scale.setScalar(0.0001); tl.to(o.scale, { x: s, y: s, z: s, duration: 0.08 }, t); };
  const slide = (o, from, t, d = 0.75, ease = 'power4.out') => { const p = {}; for (const k in from) { p[k] = o.position[k]; o.position[k] += from[k]; } const s = size(o); o.scale.setScalar(0.0001); tl.to(o.scale, { x: s, y: s, z: s, duration: 0.05 }, t); tl.to(o.position, { ...p, duration: d, ease }, t); };
  const arc = (o, to, t, d = 0.7, h = 1.6) => { tl.to(o.position, { x: to[0], z: to[2] ?? 0, duration: d, ease: 'sine.inOut' }, t); const a = { k: 0 }; const mid = Math.max(o.position.y, to[1]) + h; tl.to(o.position, { y: mid, duration: d * 0.48, ease: 'sine.out' }, t); tl.to(o.position, { y: to[1], duration: d * 0.52, ease: 'sine.in' }, t + d * 0.48); return a; };
  const tint = (o, c, t, d = 0.3) => { const k = new THREE.Color(c); tl.to((o.mat || o.material || o).color, { r: k.r, g: k.g, b: k.b, duration: d }, t); };
  const floorTo = (c, t, d = 0.8) => { const k = new THREE.Color(c); tl.to(back, { r: k.r, g: k.g, b: k.b, duration: d, ease: 'power2.inOut' }, t); };
  const feel = (p, o, t, d = 0.45, ease = 'power2.out') => tl.to(p.v, { ...o, duration: d, ease }, t);
  const nod = (p, t) => { tl.to(p.v, { nod: 0.2, duration: 0.16, repeat: 3, yoyo: true, ease: 'sine.inOut' }, t); }, shake = (p, t) => { tl.to(p.v, { turn: 0.3, duration: 0.14, ease: 'sine.inOut' }, t); tl.to(p.v, { turn: -0.3, duration: 0.2, repeat: 2, yoyo: true, ease: 'sine.inOut' }, t + 0.14); tl.to(p.v, { turn: 0, duration: 0.16 }, t + 0.8); }, hop = (p, t, n = 1) => tl.to(p.v, { jump: 0.45, duration: 0.2, repeat: n * 2 - 1, yoyo: true, ease: 'sine.out' }, t);
  // text that changes: value v runs from a to b, and the face is repainted when what it shows changes
  const count = (o, a, b, t, d, show = (v) => Math.round(v).toLocaleString('en-US'), ease = 'power2.out') => { const s = o.count || (o.count = { v: a, was: null }); if (s.was === null) { live.push(() => { const x = s.show(s.v); if (x !== s.was) { s.was = x; o.face.paint(x); } }); s.show = show; } tl.to(s, { v: b, duration: d, ease }, t); };
  const each = (fn) => live.push(fn);       // fn(t): anything drawn from the clock alone

  const S = { THREE, C, scene, tl, L, E, W, total, lens, cam, look, group, put, slab, face, type, card, row, table, code, parcel, star, stars, person, rod, drum, badge, many, add, ball, plastic, pop, gone, go, drop, slide, arc, tint, floorTo, feel, nod, shake, hop, count, each, hemi, sun, seed, back };
  film.scene(S);

  // titles: word by word, then dead still
  document.querySelectorAll('.t').forEach((el) => { const t = +el.dataset.start, w = el.querySelectorAll('.wd'); tl.fromTo(w, { opacity: 0, yPercent: 34, filter: 'blur(9px)' }, { opacity: 1, yPercent: 0, filter: 'blur(0px)', duration: 0.36, stagger: 0.055, ease: 'power3.out' }, t); if (t + +el.dataset.duration < total - 0.02) tl.to(w, { opacity: 0, filter: 'blur(8px)', duration: 0.2, stagger: 0.012 }, t + +el.dataset.duration - 0.34); });
  acts.forEach((p, i) => { for (let t = 0.9 + i * 0.7; t < total; t += 2.7 + (i * 0.37) % 1.3) tl.to(p.v, { lid: 0.06, duration: 0.07, repeat: 1, yoyo: true }, t); });
  tl.to({}, { duration: 0.01 }, total - 0.01);
  const draw = (t) => {
    tl.time(t); live.forEach((f) => f(t)); acts.forEach((p, i) => { p.g.position.y = 0.9 * p.s + Math.sin(t * 1.9 + i * 2) * 0.012; p.pose(); });
    camera.position.set(lens.x, lens.y, lens.z); camera.fov = lens.fov; camera.updateProjectionMatrix(); camera.lookAt(lens.tx, lens.ty, lens.tz); sun.position.set(lens.tx - 7, 15, 11); sun.target.position.set(lens.tx, 0, 0); renderer.render(scene, camera);
  };
  addEventListener('hf-seek', (e) => draw(e.detail.time)); draw(0); window.__draw = draw;
  window.__timelines = window.__timelines || {}; window.__timelines[id] = tl;
}
