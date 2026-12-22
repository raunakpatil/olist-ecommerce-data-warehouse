// The problem: one late parcel, and the question behind the whole project.
export default {
  titles: (T) => [['A customer orders online', 0.35, T.W(0, 'shop') - 0.1], ['Promised: 11 January', T.W(0, 'shop'), T.E(0)], ['20 days late', T.W(2, 'twenty'), T.E(2)], ['Bad luck, or a pattern?', T.L(3), T.E(3)], ['9 files, 1.5 million lines', T.W(4, 'nine'), T.E(4) + 0.2], ['Follow order 4190', T.W(5, 'follow'), T.total - 0.3]],
  sfx: (T) => [['click-soft', T.W(0, 'orders')], ['pop', T.W(0, 'shop')], ['whoosh-short', T.W(1, 'eleventh')], ['impact-bass-1', T.W(2, 'arrives') + 0.55, 0.3], ['pop', T.W(2, 'one')], ['error', T.W(2, 'one') + 0.35, 0.16], ['whoosh', T.L(4), 0.25], ['pop', T.L(4) + 0.4], ['sparkle', T.W(5, 'ask'), 0.2], ['pop', T.W(5, 'follow')]],
  scene(S) {
    const { L, E, W, tl } = S;
    // 1. the customer and the promise
    const p = S.person(0, -3.7, 0, 1.22); S.feel(p, { smile: 1.2, lx: 0.5 }, 0.3);
    const phone = S.slab(1.45, 2.3, (g, w, h) => { S.type(g, 'Order', w / 2, 120, { size: 0.26, w: 800, a: 'center' }); S.type(g, '4190', w / 2, 205, { size: 0.4, mono: true, a: 'center' }); g.fillStyle = '#5546f5'; g.beginPath(); g.roundRect(30, 310, w - 60, 92, 24); g.fill(); S.type(g, 'Buy', w / 2, 356, { size: 0.32, w: 800, color: '#fff', a: 'center' }); }, { r: 0.2, d: 0.16 });
    S.put(phone, -1, 2, 0.8); phone.rotation.y = -0.18; S.slide(phone, { y: -4 }, 0.15); tl.to(phone.scale, { x: 0.9, y: 0.9, z: 0.9, duration: 0.09, repeat: 1, yoyo: true }, W(0, 'orders')); S.hop(p, W(0, 'orders') + 0.1);
    const cal = S.slab(3.5, 3.7, (g, w, h, n = 3) => { g.fillStyle = '#5546f5'; g.beginPath(); g.roundRect(0, 0, w, 160, [32, 32, 0, 0]); g.fill(); S.type(g, 'January', w / 2, 82, { size: 0.42, w: 800, color: '#fff', a: 'center' }); S.type(g, n, w / 2, 450, { size: 1.9, w: 800, color: n > 11 ? '#d32a46' : '#0d0b2e', a: 'center' }); }, { r: 0.22, d: 0.3, arg: 3 });
    S.put(cal, 3.1, 1.86, 0); S.drop(cal, W(0, 'shop') - 0.2); S.count(cal, 3, 11, W(0, 'eleventh') - 0.6, 0.7);
    // 2. nothing comes
    const gap = S.parcel(1.25, null, 0xbcb3ff); S.put(gap, 0.3, 0.6, 1.6); S.gone(phone, L(1)); S.feel(p, { lx: 1, smile: 0.2, brow: 0.05 }, L(1)); S.pop(gap, W(1, 'parcel')); gap.traverse((m) => { if (m.material) { m.material.transparent = true; m.material.opacity = 0.28; m.castShadow = false; } });
    S.feel(p, { smile: -0.35, brow: -0.05, ly: -0.5, lx: 0.4 }, W(1, "doesn't")); S.shake(p, W(1, "doesn't"));
    // 3. twenty days later, one star
    S.count(cal, 11, 31, L(2), W(2, 'late') - L(2), undefined, 'none'); S.gone(gap, W(2, 'arrives') - 0.1, 0.12);
    const box = S.parcel(1.5, '4190'); S.put(box, 0.2, 0.7, 1.4); S.drop(box, W(2, 'arrives'), 6, 0.8); S.feel(p, { smile: -0.5, lx: 0.5, ly: -0.6 }, W(2, 'arrives') + 0.4);
    const st = S.stars(1, { s: 0.95 }); S.put(st, 0.35, 4.5, 0.6); st.all.forEach((m, i) => S.pop(m, W(2, 'gives') + i * 0.09)); S.shake(p, W(2, 'one') + 0.1); S.look(0.1, L(2), 0.9, { z: 13.4, ty: 2.9 });
    // 4. one, or many?
    const N = 60, r = S.seed(4), crowd = S.many(new S.THREE.BoxGeometry(1.05, 0.82, 0.86), N, () => S.C.box), spots = Array.from({ length: N }, (_, i) => [(i % 12 - 5.5) * 1.55 + (r() - 0.5) * 0.4, 0.41, -2.2 - Math.floor(i / 12) * 1.7 + (r() - 0.5) * 0.3, r() * 0.5, r()]);
    S.each((t) => { spots.forEach(([x, y, z, ry, w], i) => { const k = Math.min(1, Math.max(0, (t - W(3, 'or') - w * 1.1) / 0.5)), b = k < 1 ? Math.abs(Math.cos(k * Math.PI * 1.5)) * (1 - k) * 5 : 0; crowd.at(i, x, y + b, z, k > 0 ? 1 : 0.0001, 0, ry); }); crowd.instanceMatrix.needsUpdate = true; });
    S.gone(st, L(3), 0.25); S.feel(p, { smile: 0, brow: 0.07, lx: 0.2, ly: 0.2 }, L(3)); S.cam({ x: 0, y: 5.6, z: 17.5, tx: 0, ty: 2.1, tz: -2 }, W(3, 'or') - 0.2, 1.4);
    // 5. nine files, in the next room
    const names = ['orders', 'customers', 'items', 'payments', 'reviews', 'products', 'sellers', 'map points', 'names'], n = ['99,441', '99,441', '112,650', '103,886', '99,224', '32,951', '3,095', '1,000,163', '71'], cols = [S.C.orange, S.C.mint, S.C.lilac, S.C.pink, S.C.lime, S.C.white, S.C.orange, S.C.mint, S.C.lilac];
    S.look(24, L(4) - 0.25, 1.15); const files = names.map((t, i) => { const f = S.slab(1.95, 1.55, (g, w, h) => { S.type(g, t, 34, 62, { size: 0.3, w: 800 }); g.fillStyle = 'rgba(13,11,46,.16)'; [112, 142, 172].forEach((y, j) => g.fillRect(34, y, w - 68 - j * 60, 11)); S.type(g, n[i], 34, 248, { size: 0.29, mono: true }); }, { color: cols[i] }); S.put(f, 24 + (i % 5 - (i < 5 ? 2 : 1.5)) * 2.6, i < 5 ? 3.95 : 1.65, i < 5 ? -0.3 : 0.3); f.scale.setScalar(1.16); f.rotation.z = (S.seed(i + 9)() - 0.5) * 0.22; S.drop(f, L(4) - 0.1 + i * 0.13, 6, 0.6); return f; });
    // load, clean, ask
    files.forEach((f, i) => { S.go(f, { x: 19.9, y: 0.8 + i * 0.36, z: 0, rz: 0, rx: -1.2, s: 1.35 }, W(5, 'load') + i * 0.025, 0.6); S.tint(f, S.C.white, W(5, 'clean') + i * 0.03, 0.2); });
    const db = S.drum(S.C.lime, 1.45); S.put(db, 24, 0, 0); db.discs.forEach((d, i) => S.drop(d, W(5, 'clean') + i * 0.12, 5, 0.5)); const q = S.card('?', { w: 2.6, h: 2.6, size: 2, color: S.C.ink, ink: S.C.lime }); S.put(q, 28.3, 1.9, 0.3); S.pop(q, W(5, 'ask'));
    const hero = S.parcel(2.9, '4190'); S.put(hero, 48.6, 1.34, 0); hero.rotation.y = -0.42; S.look(48, W(5, 'follow') - 0.35, 1, { z: 12.4, ty: 2.6, y: 3.3 }); S.drop(hero, W(5, 'follow') - 0.1, 5, 0.8); const guide = S.person(3, 44.7, 0.2, 1.05); guide.v.lx = 0.8; S.feel(guide, { smile: 1.3 }, W(5, 'follow')); S.hop(guide, W(5, 'learn'), 2); S.go(hero, { ry: 0.3 }, W(5, 'follow') + 0.7, 3, 'sine.inOut');
  },
};
