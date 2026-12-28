// طبقة البيانات: نفس الواجهة للخادم الحقيقي (Supabase) وللوضع التجريبي
(() => {
const cfg = window.QFY_CONFIG || {};
const live = !!(cfg.url && cfg.key);
const uid = () => (crypto.randomUUID ? crypto.randomUUID() : Date.now() + '-' + Math.random().toString(16).slice(2));

/* ---------- الحسابات المحفوظة على هذا الجهاز ---------- */
const store = (k, v) => { try { if (v === undefined) return JSON.parse(localStorage.getItem(k)); localStorage.setItem(k, JSON.stringify(v)); } catch {} return null; };
const accounts = {
  list: () => store('qfy-accounts') || [],
  active: () => store('qfy-active') || '',
  remember(p) { const slot = this.active(); store('qfy-accounts', [...this.list().filter(a => a.slot !== slot && a.id !== p.id), { slot, id: p.id, username: p.username, avatar: p.avatar }]); },
  forget() { store('qfy-accounts', this.list().filter(a => a.slot !== this.active())); store('qfy-active', this.list()[0]?.slot || ''); },
  use(slot) { store('qfy-active', slot); location.reload(); },
  add() { this.use(uid().slice(0, 8)); },
  cancel() { this.use(this.list()[0]?.slot || ''); },
};

/* ---------- الخادم الحقيقي ---------- */
function liveDB() {
  let sb, onRecovery = () => {};
  const ok = r => { if (r.error) throw r.error; return r.data; };
  const where = (q, f) => {
    for (const [k, v] of Object.entries(f.eq || {})) q = q.eq(k, v);
    for (const [k, v] of Object.entries(f.in || {})) q = q.in(k, v);
    if (f.like) q = q.ilike(f.like[0], '%' + f.like[1].replace(/[\\%_]/g, '\\$&') + '%');
    if (f.has) q = q.contains(f.has[0], [f.has[1]]);
    if (f.after) q = q.gt('created_at', f.after);
    return q;
  };
  return {
    live: true,
    async init(recovery) {
      onRecovery = recovery;
      await new Promise((res, rej) => {
        const s = document.createElement('script');
        s.src = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/dist/umd/supabase.js';
        s.onload = res; s.onerror = () => rej(new Error('تعذر تحميل مكتبة الاتصال'));
        document.head.append(s);
      });
      // كل حساب محفوظ له مفتاح تخزين خاص، فيمكن التبديل دون إعادة تسجيل الدخول
      const slot = accounts.active();
      sb = window.supabase.createClient(cfg.url, cfg.key, slot ? { auth: { storageKey: 'qfy-auth-' + slot } } : undefined);
      sb.auth.onAuthStateChange(e => { if (e === 'PASSWORD_RECOVERY') setTimeout(onRecovery); });
    },
    async select(t, f = {}) {
      let q = where(sb.from(t).select('*'), f);
      if (f.order !== false) q = q.order(f.order || 'created_at', { ascending: !!f.asc });
      return ok(await q.limit(f.limit || 200));
    },
    async insert(t, row) { ok(await sb.from(t).insert(row)); },
    async update(t, match, patch) { ok(await sb.from(t).update(patch).match(match)); },
    async remove(t, match) { ok(await sb.from(t).delete().match(match)); },
    async upload(bucket, path, blob) { ok(await sb.storage.from(bucket).upload(path, blob, { contentType: blob.type.split(';')[0], cacheControl: '31536000' })); return path; },
    async removeFiles(bucket, paths) { if (paths.length) ok(await sb.storage.from(bucket).remove(paths)); },
    async upsert(t, row, onConflict, ignoreDuplicates = false) { ok(await sb.from(t).upsert(row, { onConflict, ignoreDuplicates })); },
    async rpc(fn, args) { return ok(await sb.rpc(fn, args)); },
    subscribe(me, on) {
      const ch = sb.channel('me-' + me);
      const add = (event, table, filter) => ch.on('postgres_changes', { event, schema: 'public', table, ...(filter && { filter }) }, x => on(table, x.eventType, x.new, x.old));
      add('*', 'notifications', `user_id=eq.${me}`); add('INSERT', 'messages', `recipient=eq.${me}`);
      add('UPDATE', 'messages', `sender=eq.${me}`); add('DELETE', 'messages'); add('INSERT', 'signals', `recipient=eq.${me}`);
      ch.subscribe();
      return () => sb.removeChannel(ch);
    },
    async urls(paths, bucket = 'media', seconds = 3600) {
      if (!paths.length) return {};
      const d = ok(await sb.storage.from(bucket).createSignedUrls(paths, seconds));
      return Object.fromEntries(d.map(x => [x.path, x.signedUrl]));
    },
    avatarUrl: p => p ? sb.storage.from('avatars').getPublicUrl(p).data.publicUrl : '',
    auth: {
      async user() { const { data } = await sb.auth.getSession(); const u = data.session?.user; return u ? { id: u.id, email: u.email, provider: u.app_metadata.provider } : null; },
      async google() { ok(await sb.auth.signInWithOAuth({ provider: 'google', options: { redirectTo: location.origin + location.pathname } })); },
      async signIn(email, password) { ok(await sb.auth.signInWithPassword({ email, password })); },
      async signUp(email, password) { return !!ok(await sb.auth.signUp({ email, password, options: { emailRedirectTo: location.origin + location.pathname } })).session; },
      async reset(email) { ok(await sb.auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname })); },
      async password(password) { ok(await sb.auth.updateUser({ password })); },
      async signOut(everywhere) { ok(await sb.auth.signOut({ scope: everywhere ? 'global' : 'local' })); },
      async needsCode() { const d = ok(await sb.auth.mfa.getAuthenticatorAssuranceLevel()); return d.nextLevel === 'aal2' && d.currentLevel !== 'aal2'; },
      async factor() { return ok(await sb.auth.mfa.listFactors()).totp[0] || null; },
      async enroll() {
        for (const f of ok(await sb.auth.mfa.listFactors()).all) if (f.status !== 'verified') await sb.auth.mfa.unenroll({ factorId: f.id });
        const d = ok(await sb.auth.mfa.enroll({ factorType: 'totp' }));
        return { id: d.id, qr: d.totp.qr_code, secret: d.totp.secret };
      },
      async verify(factorId, code) { ok(await sb.auth.mfa.challengeAndVerify({ factorId, code })); },
      async unenroll(factorId) { ok(await sb.auth.mfa.unenroll({ factorId })); },
      async deleteAccount() { ok(await sb.rpc('delete_account')); await sb.auth.signOut({ scope: 'local' }); },
    },
  };
}

/* ---------- الوضع التجريبي: كل شيء في ذاكرة المتصفح ---------- */
function art(a, b, label) {
  const s = `<svg xmlns="http://www.w3.org/2000/svg" width="800" height="800"><defs><linearGradient id="g" x2="1" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs><rect width="800" height="800" fill="url(#g)"/><ellipse cx="400" cy="400" rx="330" ry="130" fill="none" stroke="#fff" stroke-opacity=".5" stroke-width="10" transform="rotate(-24 400 400)"/><circle cx="560" cy="230" r="70" fill="#fff" fill-opacity=".8"/><text x="400" y="440" font-size="90" fill="#fff" text-anchor="middle" font-family="sans-serif">${label}</text></svg>`;
  return 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(s);
}
function demoDB() {
  const ago = h => new Date(Date.now() - h * 36e5).toISOString();
  const T = { profiles: [], follows: [], blocks: [], posts: [], likes: [], saves: [], comments: [], messages: [], reports: [], admins: [{ user_id: 'me' }], views: [], notifications: [], notes: [], chat_prefs: [], message_hides: [], signals: [] };
  const files = {};
  const person = (id, username, name, bio, extra) => T.profiles.push({ id, username, name, bio, link: '', avatar: '', is_private: false, comments_from: 'everyone', messages_from: 'everyone', hide_likes: false, created_at: ago(900), ...extra });
  person('u1', 'noor', 'نور', 'مصورة من بغداد');
  person('u2', 'ali.k', 'علي', 'قهوة وسفر');
  person('u3', 'sara', 'سارة', 'حساب خاص', { is_private: true });
  const post = (id, author, kind, src, caption, h, location = '') => {
    files[id] = src;
    T.posts.push({ id, author, kind, media_path: id, media_type: 'image', caption, location, look: '', tags: tagsOf(caption), comments_off: false, archived: false, view_count: 0, overlays: [], frame: {}, like_count: 3 + h, comment_count: 0, created_at: ago(h) });
  };
  post('p1', 'u1', 'post', art('#0a5bff', '#35c8ff', 'دجلة'), 'غروب على دجلة #بغداد #تصوير', 2, 'بغداد');
  post('p2', 'u2', 'post', art('#050f2e', '#7b4dff', 'قهوة'), 'صباح الخير #قهوة', 5);
  post('p3', 'u1', 'post', art('#0b7a75', '#35c8ff', 'أربيل'), 'من القلعة #أربيل #سفر', 30, 'أربيل');
  post('s1', 'u1', 'story', art('#ff6a3d', '#0a5bff', 'يومي'), '', 1);
  post('s2', 'u2', 'story', art('#0a5bff', '#050f2e', 'سفر'), '', 3);
  post('r1', 'u2', 'reel', art('#050f2e', '#0a5bff', 'مقطع'), 'ارفع أول فيديو لك من زر + #مقاطع', 4);
  const match = (r, f) =>
    Object.entries(f.eq || {}).every(([k, v]) => r[k] === v) &&
    Object.entries(f.in || {}).every(([k, v]) => v.includes(r[k])) &&
    (!f.like || String(r[f.like[0]]).toLowerCase().includes(f.like[1].toLowerCase())) &&
    (!f.has || r[f.has[0]].includes(f.has[1])) && (!f.after || r.created_at > f.after);
  const count = (t, row, d) => {
    const p = T.posts.find(x => x.id === row.post_id);
    if (p && t === 'likes') p.like_count += d;
    if (p && t === 'comments') p.comment_count += d;
  };
  let user = null;
  return {
    live: false,
    async init() {},
    async select(t, f = {}) {
      const rows = T[t].filter(r => match(r, f));
      if (f.order !== false) { const k = f.order || 'created_at'; rows.sort((a, b) => String(a[k]).localeCompare(String(b[k])) * (f.asc ? 1 : -1)); }
      return rows.slice(0, f.limit || 200).map(r => ({ ...r }));
    },
    async insert(t, row) {
      if (t === 'profiles' && T.profiles.some(p => p.username === row.username)) throw { code: '23505' };
      const base = { profiles: { bio: '', link: '', avatar: '', is_private: false, comments_from: 'everyone', messages_from: 'everyone', hide_likes: false }, posts: { archived: false, like_count: 0, comment_count: 0, view_count: 0, overlays: [], frame: {} }, messages: { kind: 'text', media_path: '', once: false, body: '' } }[t];
      T[t].push({ id: uid(), created_at: new Date().toISOString(), ...base, ...row });
      count(t, row, 1);
      if (t === 'blocks') T.follows = T.follows.filter(f => !([f.follower, f.following].includes(row.blocker) && [f.follower, f.following].includes(row.blocked)));
    },
    async update(t, m, patch) {
      if (t === 'profiles' && patch.username && T.profiles.some(p => p.username === patch.username && p.id !== m.id)) throw { code: '23505' };
      T[t].filter(r => match(r, { eq: m })).forEach(r => Object.assign(r, patch));
    },
    async remove(t, m) { T[t] = T[t].filter(r => { const hit = match(r, { eq: m }); if (hit) count(t, r, -1); return !hit; }); },
    async upload(bucket, path, blob) { files[path] = URL.createObjectURL(blob); return path; },
    async removeFiles(bucket, paths) { paths.forEach(p => delete files[p]); },
    async urls(paths) { return Object.fromEntries(paths.map(p => [p, files[p]])); },
    async upsert(t, row, on, ignore) {
      const keys = on.split(','), old = T[t].find(r => keys.every(k => r[k] === row[k]));
      if (!old) { T[t].push({ created_at: new Date().toISOString(), ...row }); if (t === 'views') { const p = T.posts.find(x => x.id === row.post_id); if (p) p.view_count++; } }
      else if (!ignore) Object.assign(old, row);
    },
    async rpc(fn, a = {}) {
      if (fn === 'suggestions') return T.profiles.filter(p => p.id !== 'me' && !T.follows.some(f => f.follower === 'me' && f.following === p.id)).map(p => ({ id: p.id, mutual: 0 }));
      if (fn === 'mark_read') T.messages.filter(m => m.recipient === 'me' && m.sender === a.other).forEach(m => m.read_at ||= new Date().toISOString());
      if (fn === 'open_once') T.messages.find(m => m.id === a.msg).opened_at = new Date().toISOString();
      if (fn === 'set_suspended') T.profiles.find(p => p.id === a.who).suspended = a.value;
    },
    subscribe() { return () => {}; },
    avatarUrl: p => files[p] || '',
    auth: {
      async user() { return user; },
      async demo() {
        user = { id: 'me', email: 'وضع تجريبي', provider: 'demo' };
        if (!T.follows.length) {
          T.follows.push({ follower: 'me', following: 'u1', status: 'active', created_at: ago(9) }, { follower: 'me', following: 'u2', status: 'active', created_at: ago(9) }, { follower: 'u3', following: 'me', status: 'pending', created_at: ago(1) });
          T.messages.push({ id: 'm1', sender: 'u1', recipient: 'me', body: 'أهلاً بك في QFY', created_at: ago(1) });
        }
      },
      async signOut() { user = null; },
      async needsCode() { return false; },
      async deleteAccount() { for (const k in T) T[k] = T[k].filter(r => !['id', 'author', 'follower', 'following', 'user_id', 'sender', 'recipient', 'blocker'].some(c => r[c] === 'me')); user = null; },
    },
  };
}

function tagsOf(text) { return [...new Set((text.match(/#[\p{L}\p{N}_]+/gu) || []).map(t => t.slice(1).toLowerCase()))].slice(0, 30); }
/* تخزين مؤقت: يمنع تكرار الطلبات، ويُبقي رابط الصورة ثابتاً فلا يُعاد تنزيلها */
function cached(raw) {
  const reads = new Map(), URL_LIFE = 6 * 36e5;
  let links = store('qfy-links') || {};
  const db = { ...raw, version: 0, clear() { reads.clear(); this.version++; } };
  db.select = (t, f = {}) => {
    const key = JSON.stringify([t, f, accounts.active()], (k, v) => k === 'after' ? v.slice(0, 15) : v);
    let hit = reads.get(key);
    if (!hit || Date.now() - hit.at > 20000) {
      hit = { at: Date.now(), data: raw.select(t, f) };
      reads.set(key, hit); hit.data.catch(() => reads.delete(key));
    }
    return hit.data.then(rows => rows.map(r => ({ ...r })));
  };
  for (const name of ['insert', 'update', 'remove', 'upsert', 'rpc', 'removeFiles']) db[name] = async (...a) => {
    try { return await raw[name](...a); } finally { if (a[0] !== 'views') db.clear(); }
  };
  db.subscribe = (me, on) => raw.subscribe(me, (...a) => { db.clear(); on(...a); });
  db.urls = async (paths, bucket = 'media', seconds) => {
    if (!raw.live || seconds) return raw.urls(paths, bucket, seconds);
    const now = Date.now(), need = paths.filter(p => !(links[bucket + p]?.until > now));
    if (need.length) {
      const fresh = await raw.urls(need, bucket, URL_LIFE / 1000 + 600);
      need.forEach(p => { if (fresh[p]) links[bucket + p] = { url: fresh[p], until: now + URL_LIFE }; });
      links = Object.fromEntries(Object.entries(links).filter(([, v]) => v.until > now).slice(-600));
      store('qfy-links', links);
    }
    return Object.fromEntries(paths.map(p => [p, links[bucket + p]?.url]));
  };
  return db;
}
window.QFY = { db: cached(live ? liveDB() : demoDB()), uid, tagsOf, accounts, ice: cfg.ice };
})();
