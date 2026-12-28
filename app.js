(() => {
const { db, uid, tagsOf } = window.QFY;
const $ = (s, r = document) => r.querySelector(s);
const app = $('#app'), layer = $('#layer');
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const rich = s => esc(s).replace(/(^|\s)#([\p{L}\p{N}_]+)/gu, (m, a, t) => `${a}<button class="tag" data-act="tag" data-id="${t}">#${t}</button>`);
const P = {
  home: '<path d="M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  reel: '<rect x="3" y="3" width="18" height="18" rx="6"/><path d="M10 8.5l6 3.5-6 3.5z"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21c1-4 4-6 8-6s7 2 8 6"/>',
  heart: '<path d="M12 20s-8-5-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 9c0 6-8 11-8 11z"/>',
  chat: '<path d="M21 12a8 8 0 0 1-12 7l-5 2 2-5a8 8 0 1 1 15-4z"/>',
  send: '<path d="M21 3L3 10l7 3 3 7z"/>',
  save: '<path d="M6 3h12v18l-6-5-6 5z"/>',
  more: '<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',
  back: '<path d="M9 5l7 7-7 7"/>',
  menu: '<path d="M4 6h16M4 12h16M4 18h16"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
};
const icon = n => `<svg class="i" viewBox="0 0 24 24" aria-hidden="true">${P[n]}</svg>`;
const btn = (act, ic, label, extra = '') => `<button class="ib" data-act="${act}" aria-label="${label}" ${extra}>${icon(ic)}</button>`;
let toastTimer;
function toast(m) { $('#toast').textContent = m; clearTimeout(toastTimer); toastTimer = setTimeout(() => $('#toast').textContent = '', 3200); }
function fail(e) {
  console.error(e);
  const m = String(e?.message || '');
  toast(e?.code === '23505' ? 'هذا الاسم أو العنصر مستخدم من قبل'
    : e?.code === '42501' || /security policy/i.test(m) ? 'إعدادات الخصوصية لا تسمح بهذا'
    : /Invalid login/i.test(m) ? 'البريد أو كلمة المرور غير صحيحة'
    : /not confirmed/i.test(m) ? 'أكّد بريدك من الرسالة التي وصلتك أولاً'
    : 'لم تنجح العملية. ' + m);
}

let user = null, me = null, people = {}, shown = {}, stack = [], view = { name: 'home' };
const theme = t => { document.documentElement.dataset.theme = t; try { localStorage.setItem('qfy-theme', t); } catch {} };
try { theme(localStorage.getItem('qfy-theme') || (matchMedia('(prefers-color-scheme:dark)').matches ? 'dark' : 'light')); } catch { theme('light'); }

/* ---------- قراءة البيانات ---------- */
async function loadPeople(ids) {
  const need = [...new Set(ids)];
  if (need.length) (await db.select('profiles', { in: { id: need }, order: false })).forEach(p => people[p.id] = p);
}
const who = id => people[id] || { id, username: 'محذوف', name: '', avatar: '' };
const av = (p, cls = '') => p.avatar && db.avatarUrl(p.avatar)
  ? `<img class="av ${cls}" src="${esc(db.avatarUrl(p.avatar))}" alt="">`
  : `<span class="av ${cls}" aria-hidden="true">${esc((p.name || p.username || '?')[0].toUpperCase())}</span>`;
const uname = p => `<b class="ltr">${esc(p.username)}</b>`;

async function hydrate(posts) {
  if (!posts.length) return [];
  const ids = posts.map(p => p.id);
  const [urls, likes, saves] = await Promise.all([
    db.urls(posts.map(p => p.media_path)),
    db.select('likes', { eq: { user_id: me.id }, in: { post_id: ids }, order: false }),
    db.select('saves', { eq: { user_id: me.id }, in: { post_id: ids }, order: false }),
    loadPeople(posts.map(p => p.author)),
  ]);
  return posts.map(p => shown[p.id] = { ...p, url: urls[p.media_path] || '', liked: likes.some(l => l.post_id === p.id), saved: saves.some(s => s.post_id === p.id) });
}
const blockedIds = async () => (await db.select('blocks', { eq: { blocker: me.id }, order: false })).map(b => b.blocked);
async function posts(f) {
  const hidden = await blockedIds();
  return hydrate((await db.select('posts', f)).filter(p => !hidden.includes(p.author) && !p.archived));
}
const followingIds = async () => (await db.select('follows', { eq: { follower: me.id, status: 'active' }, order: false })).map(f => f.following);

/* ---------- عناصر العرض ---------- */
const media = (p, cls = 'media', attrs = 'controls playsinline preload="metadata"') => p.media_type === 'video'
  ? `<video class="${cls}" src="${esc(p.url)}" style="filter:${esc(p.look)}" ${attrs}></video>`
  : `<img class="${cls}" src="${esc(p.url)}" alt="${esc(p.caption || 'صورة منشورة')}">`;
const likeText = p => who(p.author).hide_likes && p.author !== me.id ? 'إعجاب' : `${p.like_count} إعجاب`;
const actBtns = p => `<button class="ib ${p.liked ? 'liked' : ''}" data-act="like" data-id="${p.id}" aria-label="إعجاب" aria-pressed="${p.liked}">${icon('heart')}<span>${likeText(p)}</span></button>
  <button class="ib" data-act="comments" data-id="${p.id}" aria-label="التعليقات">${icon('chat')}<span>${p.comment_count}</span></button>
  ${btn('share', 'send', 'مشاركة', `data-id="${p.id}"`)}`;
const card = p => { const a = who(p.author); return `<article class="post">
  <div class="head row"><button class="row grow" data-act="user" data-id="${a.id}">${av(a)}<span>${uname(a)}<br><span class="mute">${esc(p.location)}</span></span></button>${btn('postMenu', 'more', 'خيارات المنشور', `data-id="${p.id}"`)}</div>
  ${media(p)}
  <div class="acts">${actBtns(p)}<span class="grow"></span><button class="ib ${p.saved ? 'saved' : ''}" data-act="save" data-id="${p.id}" aria-label="حفظ">${icon('save')}</button></div>
  <div class="cap">${uname(a)} ${rich(p.caption)}</div>
  <div class="cap mute">${new Date(p.created_at).toLocaleDateString('ar-IQ', { day: 'numeric', month: 'long' })}</div></article>`; };
const grid = list => list.length ? `<div class="grid">${list.map(p => `<button data-act="open" data-id="${p.id}" aria-label="فتح المنشور">${media(p, '', 'muted preload="metadata"')}${p.kind === 'reel' ? '<i>▶</i>' : ''}</button>`).join('')}</div>` : '<div class="empty">لا توجد منشورات هنا بعد</div>';
const empty = t => `<div class="empty">${t}</div>`;
const top = (title, end = '') => `<header class="top">${stack.length ? btn('back', 'back', 'رجوع') : ''}<h1>${title}</h1>${end}</header>`;
const userRow = (p, end = '') => `<div class="item"><button class="row grow" data-act="user" data-id="${p.id}">${av(p)}<span>${uname(p)}<br><span class="mute">${esc(p.name)}</span></span></button>${end}</div>`;

/* ---------- الشاشات ---------- */
const screens = {
  async home() {
    const ids = [...await followingIds(), me.id];
    const [feed, stories, reqs] = await Promise.all([
      posts({ in: { author: ids, kind: ['post', 'reel'] } }),
      posts({ in: { author: ids, kind: ['story'] }, after: new Date(Date.now() - 864e5).toISOString(), asc: true }),
      db.select('follows', { eq: { following: me.id, status: 'pending' } }),
    ]);
    const by = {}; stories.forEach(s => (by[s.author] ||= []).push(s));
    const ring = (id, label) => `<button class="story" data-act="story" data-id="${id}"><span class="orbit ${by[id] ? '' : 'off'}">${av(who(id))}</span><span>${label}</span></button>`;
    people[me.id] = me;
    return `<header class="top"><div class="brand"><img src="icons/icon-192.png" alt=""><b>QFY</b></div>
      ${btn('go', 'heart', 'النشاط', 'data-to="activity"').replace('</button>', reqs.length ? '<span class="dot"></span></button>' : '</button>')}
      ${btn('go', 'chat', 'الرسائل', 'data-to="inbox"')}</header>
      <div class="stories">${ring(me.id, by[me.id] ? 'قصتك' : 'أضف قصة')}${Object.keys(by).filter(i => i !== me.id).map(i => ring(i, `<span class="ltr">${esc(who(i).username)}</span>`)).join('')}</div>
      ${feed.map(card).join('') || empty('تابع أشخاصاً من البحث لتظهر منشوراتهم هنا')}`;
  },
  async search() {
    return `<header class="top"><input class="field" id="q" type="search" placeholder="ابحث عن حساب أو #هاشتاك أو منشور" value="${esc(view.q || '')}" aria-label="بحث"></header>
      <div class="seg">${[['top', 'استكشف'], ['users', 'حسابات'], ['tags', 'هاشتاك'], ['posts', 'منشورات']].map(([k, l]) => `<button data-act="tab" data-id="${k}" class="${(view.tab || 'top') === k ? 'on' : ''}">${l}</button>`).join('')}</div>
      <div id="results">${await results()}</div>`;
  },
  async tag() { return top(`<span class="ltr">#${esc(view.id)}</span>`) + grid(await posts({ has: ['tags', view.id] })); },
  async reels() {
    const list = await posts({ eq: { kind: 'reel' }, limit: 30 });
    return `<div class="reels">${list.map(p => `<section class="reel">${media(p, '', 'loop muted playsinline data-act="mute"')}
      <div class="info"><button class="row" data-act="user" data-id="${p.author}">${av(who(p.author))}${uname(who(p.author))}</button><div>${rich(p.caption)}</div></div>
      <div class="side">${actBtns(p)}${btn('postMenu', 'more', 'خيارات', `data-id="${p.id}"`)}</div></section>`).join('') || empty('لا توجد مقاطع بعد. انشر أول مقطع من زر +')}</div>`;
  },
  async profile() {
    const id = view.id || me.id;
    delete people[id]; await loadPeople([id]);
    const p = who(id), mine = id === me.id;
    if (mine) me = p;
    const [followers, following, mineFollow, all, hidden] = await Promise.all([
      db.select('follows', { eq: { following: id, status: 'active' } }),
      db.select('follows', { eq: { follower: id, status: 'active' } }),
      db.select('follows', { eq: { follower: me.id, following: id } }),
      db.select('posts', { eq: { author: id }, in: { kind: ['post', 'reel'] } }),
      blockedIds(),
    ]);
    const isBlocked = hidden.includes(id);
    const locked = isBlocked || (!mine && p.is_private && mineFollow[0]?.status !== 'active');
    const tab = view.tab || 'post';
    const list = locked ? [] : await hydrate(tab === 'saved'
      ? await db.select('posts', { in: { id: (await db.select('saves', { eq: { user_id: me.id } })).map(s => s.post_id) } })
      : all.filter(x => x.kind === tab && !x.archived));
    const state = mineFollow[0]?.status;
    const stat = (n, l, act) => `<button ${act && !locked ? `data-act="list" data-id="${id}" data-to="${act}"` : ''}><b>${n}</b>${l}</button>`;
    return top(`<span class="ltr">${esc(p.username)}</span>`, mine ? btn('go', 'menu', 'الإعدادات', 'data-to="settings"') : btn('userMenu', 'more', 'خيارات الحساب', `data-id="${id}"`)) +
      `<div class="pad stack"><div class="row"><span class="orbit" style="width:96px;height:96px">${av(p, 'lg')}</span><div class="stats">${stat(locked ? '–' : all.filter(x => !x.archived).length, 'منشور')}${stat(followers.length, 'متابِع', 'followers')}${stat(following.length, 'يتابع', 'following')}</div></div>
      <div><b>${esc(p.name)}</b> ${p.is_private ? '<span class="mute">حساب خاص</span>' : ''}<div style="white-space:pre-wrap">${esc(p.bio)}</div>${/^https?:\/\//i.test(p.link) ? `<a class="ltr" href="${esc(p.link)}" target="_blank" rel="noopener noreferrer">${esc(p.link)}</a>` : ''}</div>
      <div class="row">${mine ? '<button class="btn alt grow" data-act="go" data-to="edit">تعديل الملف</button><button class="btn alt grow" data-act="share" data-id="me">مشاركة الملف</button>'
        : isBlocked ? `<button class="btn alt grow" data-act="unblock" data-id="${id}">إلغاء الحظر</button>`
        : `<button class="btn grow ${state ? 'alt' : ''}" data-act="follow" data-id="${id}">${state === 'active' ? 'إلغاء المتابعة' : state === 'pending' ? 'إلغاء الطلب' : 'متابعة'}</button><button class="btn alt grow" data-act="chatWith" data-id="${id}">مراسلة</button>`}</div></div>
      <div class="seg">${[['post', 'المنشورات'], ['reel', 'المقاطع'], ...(mine ? [['saved', 'المحفوظات']] : [])].map(([k, l]) => `<button data-act="tab" data-id="${k}" class="${tab === k ? 'on' : ''}">${l}</button>`).join('')}</div>
      ${locked ? empty(isBlocked ? 'حظرت هذا الحساب' : 'هذا الحساب خاص. تابعه لترى منشوراته') : grid(list)}`;
  },
  async post() {
    const [p] = await hydrate(await db.select('posts', { eq: { id: view.id } }));
    return top('المنشور') + (p ? card(p) : empty('المنشور غير متاح'));
  },
  async list() {
    const mineCol = view.to === 'followers' ? 'following' : 'follower', other = view.to === 'followers' ? 'follower' : 'following';
    const ids = (await db.select('follows', { eq: { [mineCol]: view.id, status: 'active' } })).map(f => f[other]);
    await loadPeople(ids);
    const canRemove = view.id === me.id && view.to === 'followers';
    return top(view.to === 'followers' ? 'المتابِعون' : 'يتابع') + (ids.map(i => userRow(who(i), canRemove ? `<button class="btn alt" data-act="removeFollower" data-id="${i}">إزالة</button>` : '')).join('') || empty('القائمة فارغة'));
  },
  async activity() {
    const [follows, mine] = await Promise.all([db.select('follows', { eq: { following: me.id } }), db.select('posts', { eq: { author: me.id } })]);
    const ids = mine.map(p => p.id);
    const [likes, comments] = ids.length ? await Promise.all([db.select('likes', { in: { post_id: ids }, limit: 40 }), db.select('comments', { in: { post_id: ids }, limit: 40 })]) : [[], []];
    const items = [...follows.filter(f => f.status === 'active').map(f => ({ u: f.follower, t: 'بدأ بمتابعتك', at: f.created_at })),
      ...likes.map(l => ({ u: l.user_id, t: 'أعجب بمنشورك', at: l.created_at, p: l.post_id })),
      ...comments.map(c => ({ u: c.author, t: 'علّق: ' + c.body, at: c.created_at, p: c.post_id }))].filter(x => x.u !== me.id).sort((a, b) => b.at.localeCompare(a.at));
    const reqs = follows.filter(f => f.status === 'pending');
    await loadPeople([...items.map(i => i.u), ...reqs.map(r => r.follower)]);
    return top('النشاط') + (reqs.length ? '<div class="group">طلبات المتابعة</div>' + reqs.map(r => userRow(who(r.follower), `<button class="btn" data-act="accept" data-id="${r.follower}">قبول</button><button class="btn alt" data-act="removeFollower" data-id="${r.follower}">رفض</button>`)).join('') : '') +
      (items.map(i => `<button class="item" data-act="${i.p ? 'open' : 'user'}" data-id="${i.p || i.u}">${av(who(i.u))}<span class="grow">${uname(who(i.u))} ${esc(i.t)}</span></button>`).join('') || (reqs.length ? '' : empty('الإعجابات والتعليقات والمتابعون الجدد يظهرون هنا')));
  },
  async inbox() {
    const [a, b] = await Promise.all([db.select('messages', { eq: { sender: me.id } }), db.select('messages', { eq: { recipient: me.id } })]);
    const hidden = await blockedIds(), last = {};
    [...a, ...b].sort((x, y) => y.created_at.localeCompare(x.created_at)).forEach(m => { const o = m.sender === me.id ? m.recipient : m.sender; if (!hidden.includes(o)) last[o] ||= m; });
    await loadPeople(Object.keys(last));
    return top('الرسائل') + (Object.entries(last).map(([o, m]) => `<button class="item" data-act="chatWith" data-id="${o}">${av(who(o))}<span class="grow">${uname(who(o))}<br><span class="mute">${esc(m.body.slice(0, 60))}</span></span></button>`).join('') || empty('ابدأ محادثة من زر "مراسلة" في أي ملف شخصي'));
  },
  async chat() {
    const [a, b] = await Promise.all([db.select('messages', { eq: { sender: me.id, recipient: view.id } }), db.select('messages', { eq: { sender: view.id, recipient: me.id } }), loadPeople([view.id])]);
    const all = [...a, ...b].sort((x, y) => x.created_at.localeCompare(y.created_at));
    return top(`<span class="ltr">${esc(who(view.id).username)}</span>`, btn('refresh', 'more', 'تحديث المحادثة')) +
      `<div class="pad stack">${all.map(m => `<div class="bubble ${m.sender === me.id ? 'me' : ''}">${esc(m.body)}</div>`).join('') || empty('اكتب أول رسالة')}
      <form class="row" data-form="message"><input class="field grow" name="body" maxlength="1000" placeholder="رسالة" autocomplete="off" required aria-label="رسالة"><button class="btn">إرسال</button></form></div>`;
  },
  async settings() {
    const row = (to, l, sub) => `<button class="item" data-act="go" data-to="${to}"><span class="grow">${l}<br><span class="mute">${sub}</span></span></button>`;
    return top('الإعدادات والخصوصية') +
      '<div class="group">حسابك</div>' + row('edit', 'تعديل الملف الشخصي', 'الصورة والاسم واسم المستخدم والنبذة') + row('security', 'الأمان وتسجيل الدخول', 'كلمة المرور والتحقق بخطوتين') +
      '<div class="group">من يرى ويتفاعل</div>' + row('privacy', 'الخصوصية', 'الحساب الخاص والتعليقات والرسائل') + row('blocked', 'الحسابات المحظورة', 'إدارة قائمة الحظر') + row('archive', 'الأرشيف', 'منشورات أخفيتها من ملفك') +
      '<div class="group">التطبيق والبيانات</div><button class="item" data-act="theme">الوضع الليلي / النهاري</button><button class="item" data-act="export">تنزيل نسخة من بياناتك</button>' +
      '<button class="item" data-act="logout">تسجيل الخروج</button><button class="item" data-act="deleteAccount" style="color:var(--danger)">حذف الحساب نهائياً</button>';
  },
  async edit() {
    return top('تعديل الملف الشخصي') + `<form class="pad stack" data-form="profile">
      <label class="row">${av(me, 'lg')}<span class="btn alt">تغيير الصورة</span><input type="file" accept="image/*" data-change="avatar" hidden></label>
      <label class="f">الاسم<input class="field" name="name" maxlength="50" value="${esc(me.name)}"></label>
      <label class="f">اسم المستخدم<input class="field" name="username" dir="ltr" minlength="3" maxlength="20" required value="${esc(me.username)}"></label>
      <label class="f">النبذة<textarea class="field" name="bio" maxlength="150" rows="3">${esc(me.bio)}</textarea></label>
      <label class="f">الرابط<input class="field" name="link" type="url" dir="ltr" placeholder="https://" value="${esc(me.link)}"></label>
      <button class="btn">حفظ التعديلات</button></form>`;
  },
  async privacy() {
    const check = (k, l, sub) => `<label class="item"><span class="grow">${l}<br><span class="mute">${sub}</span></span><input type="checkbox" data-change="setting" name="${k}" ${me[k] ? 'checked' : ''}></label>`;
    const pick = (k, l) => `<label class="item"><span class="grow">${l}</span><select class="field" style="width:auto" data-change="setting" name="${k}">${[['everyone', 'الجميع'], ['followers', 'متابِعوك'], ['none', 'لا أحد']].map(([v, t]) => `<option value="${v}" ${me[k] === v ? 'selected' : ''}>${t}</option>`).join('')}</select></label>`;
    return top('الخصوصية') + check('is_private', 'حساب خاص', 'المنشورات والقصص والمقاطع للمتابعين المقبولين فقط') + check('hide_likes', 'إخفاء عدد الإعجابات', 'لا يظهر العدد للآخرين داخل التطبيق') + pick('comments_from', 'من يستطيع التعليق') + pick('messages_from', 'من يستطيع مراسلتك');
  },
  async security() {
    if (!db.live) return top('الأمان') + empty('كلمة المرور والتحقق بخطوتين وتسجيل الخروج من كل الأجهزة تعمل بعد ربط التطبيق بالخادم');
    const f = await db.auth.factor();
    return top('الأمان وتسجيل الدخول') + `<div class="item">البريد<span class="grow ltr">${esc(user.email)}</span></div>
      <form class="pad stack" data-form="password"><label class="f">كلمة مرور جديدة<input class="field" type="password" name="password" minlength="8" autocomplete="new-password" required></label><button class="btn">تغيير كلمة المرور</button></form>
      <button class="item" data-act="${f ? 'mfaOff' : 'mfaOn'}">${f ? 'إيقاف التحقق بخطوتين' : 'تفعيل التحقق بخطوتين (تطبيق المصادقة)'}</button>
      <button class="item" data-act="logoutAll">تسجيل الخروج من كل الأجهزة</button>`;
  },
  async blocked() {
    const ids = await blockedIds(); await loadPeople(ids);
    return top('الحسابات المحظورة') + (ids.map(i => userRow(who(i), `<button class="btn alt" data-act="unblock" data-id="${i}">إلغاء الحظر</button>`)).join('') || empty('لم تحظر أي حساب'));
  },
  async archive() { return top('الأرشيف') + grid(await hydrate(await db.select('posts', { eq: { author: me.id, archived: true } }))); },
};

async function results() {
  const tab = view.tab || 'top', q = (view.q || '').trim().toLowerCase().replace(/^[#@]/, '');
  if (tab === 'top' && !q) return grid(await posts({ in: { kind: ['post', 'reel'] }, limit: 60 }));
  const hidden = await blockedIds();
  let out = '';
  if (tab === 'top' || tab === 'users') {
    const found = q ? [...await db.select('profiles', { like: ['username', q], limit: 20 }), ...await db.select('profiles', { like: ['name', q], limit: 20 })] : await db.select('profiles', { limit: 20 });
    const uniq = [...new Map(found.map(p => [p.id, p])).values()].filter(p => p.id !== me.id && !hidden.includes(p.id));
    uniq.forEach(p => people[p.id] = p);
    out += uniq.map(p => userRow(p)).join('');
  }
  if (tab === 'tags') {
    const n = {};
    (await db.select('posts', { in: { kind: ['post', 'reel'] }, limit: 500 })).forEach(p => p.tags.forEach(t => { if (t.includes(q)) n[t] = (n[t] || 0) + 1; }));
    out += Object.entries(n).sort((a, b) => b[1] - a[1]).map(([t, c]) => `<button class="item" data-act="tag" data-id="${esc(t)}"><b class="grow">#${esc(t)}</b><span class="mute">${c} منشور</span></button>`).join('');
  }
  if ((tab === 'top' || tab === 'posts') && q) { const l = await posts({ like: ['caption', q], in: { kind: ['post', 'reel'] } }); if (l.length) out += grid(l); }
  if (tab === 'posts' && !q) out = grid(await posts({ in: { kind: ['post', 'reel'] } }));
  return out || empty('لا توجد نتائج. جرّب كلمة أخرى');
}

/* ---------- التنقل ---------- */
let renderSeq = 0, reelWatch;
async function render(keepScroll) {
  const seq = ++renderSeq, y = scrollY;
  try {
    const html = await screens[view.name]();
    if (seq !== renderSeq) return;
    const tabs = [['home', 'home', 'الرئيسية'], ['search', 'search', 'البحث'], ['create', 'plus', 'نشر'], ['reels', 'reel', 'المقاطع'], ['profile', 'user', 'ملفك']];
    app.innerHTML = `<main>${html}</main><nav class="tabs">${tabs.map(([n, i, l]) => n === 'create' ? btn('create', i, l).replace('class="ib"', 'class="ib plus"') : `<button class="ib ${view.name === n && !view.id ? 'on' : ''}" data-act="tabnav" data-id="${n}" aria-label="${l}">${icon(i)}</button>`).join('')}</nav>`;
    scrollTo(0, keepScroll ? y : 0);
    reelWatch?.disconnect();
    if (view.name === 'reels') {
      reelWatch = new IntersectionObserver(es => es.forEach(e => e.isIntersecting ? e.target.play().catch(() => {}) : e.target.pause()), { threshold: .6 });
      app.querySelectorAll('.reel video').forEach(v => reelWatch.observe(v));
    }
  } catch (e) { fail(e); }
}
function go(name, extra = {}) { stack.push(view); view = { name, ...extra }; close(); render(); }
let storyTimer;
function close() { clearTimeout(storyTimer); layer.innerHTML = ''; }
const sheet = html => layer.innerHTML = `<div class="sheet-bg" data-act="dismiss"><div class="sheet" role="dialog">${html}</div></div>`;
const choice = (items) => sheet(items.map(([act, label, id, danger]) => `<button class="btn ${danger ? 'danger' : 'alt'}" data-act="${act}" data-id="${id}">${label}</button>`).join('') + '<button class="btn alt" data-act="close">إلغاء</button>');
function confirmBox(text, label, fn) { sheet(`<p>${text}</p><button class="btn danger" id="yes">${label}</button><button class="btn alt" data-act="close">إلغاء</button>`); $('#yes').onclick = async () => { close(); try { await fn(); } catch (e) { fail(e); } }; }

async function showComments(id) {
  const list = await db.select('comments', { eq: { post_id: id }, asc: true }), p = shown[id];
  await loadPeople(list.map(c => c.author));
  sheet(`<h2>التعليقات</h2>${list.map(c => `<div class="row">${av(who(c.author))}<span class="grow">${uname(who(c.author))} ${esc(c.body)}</span>${c.author === me.id || p.author === me.id ? `<button class="mute" data-act="delComment" data-id="${c.id}" data-post="${id}">حذف</button>` : ''}</div>`).join('') || empty('كن أول من يعلّق')}
    ${p.comments_off ? '<p class="mute">التعليقات متوقفة على هذا المنشور</p>' : `<form class="row" data-form="comment" data-id="${id}"><input class="field grow" name="body" maxlength="500" placeholder="أضف تعليقاً" required aria-label="تعليق"><button class="btn">نشر</button></form>`}`);
}

/* ---------- عارض القصص ---------- */
function playStory(list, i) {
  close();
  if (i < 0) i = 0;
  if (i >= list.length) return render(true);
  const s = list[i], a = who(s.author);
  layer.innerHTML = `<div class="viewer">${media(s, 'm', 'autoplay playsinline')}
    <div class="bar">${list.map((_, n) => `<i class="${n < i ? 'done' : n === i ? 'now' : ''}"></i>`).join('')}</div>
    <div class="who row">${av(a)}<span class="grow">${uname(a)}</span>${a.id === me.id ? '<button class="btn alt" id="sdel">حذف</button>' : `<button class="btn alt" data-act="report" data-id="${s.id}">إبلاغ</button>`}${btn('close', 'x', 'إغلاق')}</div>
    <button class="tap" style="right:0" id="prev" aria-label="السابق"></button><button class="tap" style="left:0" id="next" aria-label="التالي"></button></div>`;
  $('#prev').onclick = () => playStory(list, i - 1);
  $('#next').onclick = () => playStory(list, i + 1);
  if ($('#sdel')) $('#sdel').onclick = () => removePost(s.id);
  const v = $('.viewer video');
  if (v) v.onended = () => playStory(list, i + 1);
  else storyTimer = setTimeout(() => playStory(list, i + 1), 6000);
}
async function removePost(id) {
  confirmBox('سيُحذف المنشور نهائياً.', 'حذف', async () => {
    const p = shown[id];
    await db.remove('posts', { id }); await db.removeFiles('media', [p.media_path]);
    toast('تم الحذف'); if (view.name === 'post') { view = stack.pop() || { name: 'home' }; } render();
  });
}

/* ---------- محرر النشر ---------- */
const PRESETS = { 'أصلي': [100, 100, 100, 0, 0], 'أزرق QFY': [102, 108, 115, -25, 0], 'دافئ': [104, 102, 110, 25, 0], 'ساطع': [115, 105, 112, 0, 0], 'سينما': [92, 125, 80, 8, 0], 'أبيض وأسود': [105, 115, 0, 0, 0], 'قديم': [105, 90, 55, 35, 0] };
let ed = null;
function createMenu() { choice([['pick', 'منشور (صورة أو فيديو)', 'post'], ['pick', 'قصة تختفي بعد 24 ساعة', 'story'], ['pick', 'مقطع قصير (حتى 60 ثانية)', 'reel']]); }
function pick(kind) {
  close();
  const i = document.createElement('input');
  i.type = 'file'; i.accept = kind === 'reel' ? 'video/*' : 'image/*,video/*';
  i.onchange = () => i.files[0] && startEditor(kind, i.files[0]);
  i.click();
}
async function startEditor(kind, file) {
  const video = file.type.startsWith('video');
  if (file.size > 50 * 1048576) return toast('الملف أكبر من 50 ميغابايت');
  const url = URL.createObjectURL(file);
  ed = { kind: kind === 'post' && video ? 'reel' : kind, file, url, video, step: 1, preset: 'أصلي', adj: [...PRESETS['أصلي']], ratio: kind === 'story' ? 9 / 16 : 0, zoom: 1, x: 0, y: 0, rot: 0, text: '', textY: 80, caption: '', location: '', comments_off: false };
  const el = document.createElement(video ? 'video' : 'img');
  el.src = url; ed.el = el;
  await new Promise((res, rej) => { el[video ? 'onloadedmetadata' : 'onload'] = res; el.onerror = rej; }).catch(() => ed = null);
  if (!ed) return toast('تعذر فتح هذا الملف. جرّب JPG أو MP4');
  if (video && ed.kind === 'reel' && el.duration > 61) return toast('المقطع أطول من 60 ثانية');
  drawEditor();
}
const videoLook = a => `brightness(${a[0]}%) contrast(${a[1]}%) saturate(${a[2]}%) sepia(${Math.max(0, a[3])}%)`;
// المعالجة على البكسلات مباشرة حتى تعمل على آيفون أيضاً
function paint(canvas, max) {
  const img = ed.el, turned = ed.rot % 180 !== 0;
  const iw = turned ? img.naturalHeight : img.naturalWidth, ih = turned ? img.naturalWidth : img.naturalHeight;
  const ratio = ed.ratio || iw / ih;
  const w = Math.round(ratio >= 1 ? max : max * ratio), h = Math.round(ratio >= 1 ? max / ratio : max);
  canvas.width = w; canvas.height = h;
  const c = canvas.getContext('2d', { willReadFrequently: true });
  const s = Math.max(w / iw, h / ih) * ed.zoom, sw = iw * s, sh = ih * s;
  c.translate(w / 2 + ed.x / 100 * (sw - w) / 2, h / 2 + ed.y / 100 * (sh - h) / 2);
  c.rotate(ed.rot * Math.PI / 180);
  c.drawImage(img, -img.naturalWidth * s / 2, -img.naturalHeight * s / 2, img.naturalWidth * s, img.naturalHeight * s);
  c.setTransform(1, 0, 0, 1, 0, 0);
  const [br, co, sa, warm] = ed.adj, d = c.getImageData(0, 0, w, h), p = d.data, b = br / 100, k = co / 100, t = sa / 100;
  for (let i = 0; i < p.length; i += 4) {
    let r = (p[i] * b - 128) * k + 128, g = (p[i + 1] * b - 128) * k + 128, bl = (p[i + 2] * b - 128) * k + 128;
    const l = .299 * r + .587 * g + .114 * bl;
    p[i] = l + (r - l) * t + warm; p[i + 1] = l + (g - l) * t; p[i + 2] = l + (bl - l) * t - warm;
  }
  c.putImageData(d, 0, 0);
  if (ed.text) {
    c.direction = 'rtl'; c.textAlign = 'center'; c.fillStyle = '#fff'; c.shadowColor = '#000c'; c.shadowBlur = w / 60;
    let size = w / 12; c.font = `600 ${size}px "IBM Plex Sans Arabic",sans-serif`;
    const tw = c.measureText(ed.text).width; if (tw > w * .9) { size *= w * .9 / tw; c.font = `600 ${size}px "IBM Plex Sans Arabic",sans-serif`; }
    c.fillText(ed.text, w / 2, h * ed.textY / 100);
  }
}
const slider = (k, label, min, max, val) => `<label class="f">${label}<input type="range" data-ed="${k}" min="${min}" max="${max}" step="any" value="${val}"></label>`;
function drawEditor() {
  const names = { post: 'منشور', story: 'قصة', reel: 'مقطع' };
  const stage = ed.video ? `<video src="${ed.url}" autoplay muted loop playsinline style="filter:${videoLook(ed.adj)}"></video>` : '<canvas></canvas>';
  const tools = ed.step === 1 ? `
    <div class="chips">${Object.keys(PRESETS).map(n => `<button data-act="preset" data-id="${n}" class="${ed.preset === n ? 'on' : ''}">${n}</button>`).join('')}</div>
    ${slider(0, 'السطوع', 60, 140, ed.adj[0])}${slider(1, 'التباين', 60, 150, ed.adj[1])}${slider(2, 'التشبّع', 0, 180, ed.adj[2])}
    ${ed.video ? '' : `<div class="chips">${[[0, 'الأصلي'], [1, 'مربع'], [4 / 5, '4:5'], [9 / 16, '9:16']].map(([v, l]) => `<button data-act="ratio" data-id="${v}" class="${ed.ratio === v ? 'on' : ''}">${l}</button>`).join('')}<button data-act="rotate">تدوير</button></div>
    ${slider('zoom', 'تكبير', 1, 3, ed.zoom)}${slider('x', 'تحريك أفقي', -100, 100, ed.x)}${slider('y', 'تحريك عمودي', -100, 100, ed.y)}
    <label class="f">نص على الصورة<input class="field" data-ed="text" maxlength="60" value="${esc(ed.text)}"></label>${slider('textY', 'موضع النص', 10, 95, ed.textY)}`}
    <button class="btn" data-act="step" data-id="2">التالي: المعاينة</button>` : `
    <label class="f">الوصف والهاشتاكات<textarea class="field" data-ed="caption" rows="3" maxlength="2200" placeholder="اكتب وصفاً #هاشتاك">${esc(ed.caption)}</textarea></label>
    ${ed.kind === 'story' ? '' : `<label class="f">الموقع<input class="field" data-ed="location" maxlength="60" value="${esc(ed.location)}"></label>
    <label class="row"><input type="checkbox" data-ed="comments_off" ${ed.comments_off ? 'checked' : ''}>إيقاف التعليقات</label>`}
    <div class="row"><button class="btn alt grow" data-act="step" data-id="1">رجوع للتعديل</button><button class="btn grow" data-act="publish">نشر ${names[ed.kind]}</button></div>`;
  layer.innerHTML = `<div class="full"><div><header class="top"><h1>${ed.step === 1 ? 'تعديل' : 'معاينة'} ${names[ed.kind]}</h1>${btn('close', 'x', 'إلغاء')}</header><div class="stage">${stage}</div><div class="pad stack">${tools}</div></div></div>`;
  if (!ed.video) paint($('.stage canvas'), 640);
}
let paintQueued = false;
function onEdit(el) {
  const k = el.dataset.ed;
  if (/^\d$/.test(k)) ed.adj[k] = +el.value;
  else ed[k] = el.type === 'checkbox' ? el.checked : el.type === 'range' ? +el.value : el.value;
  if (['caption', 'location', 'comments_off'].includes(k)) return;
  if (ed.video) $('.stage video').style.filter = videoLook(ed.adj);
  else if (!paintQueued) { paintQueued = true; requestAnimationFrame(() => { paintQueued = false; if (ed && $('.stage canvas')) paint($('.stage canvas'), 640); }); }
}
async function publish() {
  let blob = ed.file;
  if (!ed.video) { const c = document.createElement('canvas'); paint(c, 1350); blob = await new Promise(r => c.toBlob(r, 'image/jpeg', .86)); }
  const id = uid(), ext = ed.video ? ({ 'video/webm': 'webm', 'video/quicktime': 'mov' }[blob.type] || 'mp4') : 'jpg';
  const path = `${me.id}/${id}.${ext}`;
  await db.upload('media', path, blob);
  try {
    await db.insert('posts', { id, author: me.id, kind: ed.kind, media_path: path, media_type: ed.video ? 'video' : 'image', caption: ed.caption.trim(), location: ed.location.trim(), look: ed.video ? videoLook(ed.adj) : '', tags: tagsOf(ed.caption), comments_off: ed.comments_off });
  } catch (e) { await db.removeFiles('media', [path]).catch(() => {}); throw e; }
  ed = null; close(); toast('تم النشر'); stack = []; view = { name: 'home' }; render();
}

/* ---------- الدخول والتسجيل ---------- */
function authScreen(mode = 'in') {
  close();
  app.innerHTML = `<div class="auth"><img class="logo" src="icons/icon-512.png" alt="QFY">
  <p>شارك لحظتك، واختر من يراها</p>
  ${db.live ? `<form class="stack" data-form="auth" data-id="${mode}">
    <input class="field" type="email" name="email" placeholder="البريد الإلكتروني" autocomplete="email" required aria-label="البريد الإلكتروني">
    <input class="field" type="password" name="password" placeholder="كلمة المرور (8 أحرف على الأقل)" minlength="8" autocomplete="${mode === 'in' ? 'current' : 'new'}-password" required aria-label="كلمة المرور">
    <button class="btn">${mode === 'in' ? 'تسجيل الدخول' : 'إنشاء حساب'}</button></form>
    <button class="btn alt" data-act="google">المتابعة باستخدام Google</button>
    <button class="link" data-act="authMode" data-id="${mode === 'in' ? 'up' : 'in'}">${mode === 'in' ? 'ليس لديك حساب؟ أنشئ واحداً' : 'لديك حساب؟ سجّل الدخول'}</button>
    ${mode === 'in' ? '<button class="link" data-act="forgot">نسيت كلمة المرور؟</button>' : ''}`
  : `<button class="btn" data-act="demo">تجربة التطبيق</button><p style="font-size:13px;color:#c3d0f5">هذه نسخة تجريبية: لا تطلب أي بيانات دخول، وما تنشره يبقى على جهازك ويختفي عند إغلاق الصفحة. دخول Google والبريد يعملان بعد ربط الخادم.</p>`}<a href="privacy.html">سياسة الخصوصية</a></div>`;
}
function usernameScreen() {
  app.innerHTML = `<div class="auth"><img class="logo" src="icons/icon-192.png" alt="" style="width:90px;height:90px"><h1>اختر اسم المستخدم</h1><p>يعرفك به الناس ويبحثون عنك. لا يمكن لشخصين استخدام الاسم نفسه.</p>
  <form class="stack" data-form="register"><input class="field" name="username" dir="ltr" placeholder="username" minlength="3" maxlength="20" autocomplete="off" required data-change="check" aria-label="اسم المستخدم"><p id="avail" style="font-size:13px">من 3 إلى 20: حروف إنجليزية وأرقام ونقطة وشرطة سفلية</p>
  <input class="field" name="name" placeholder="اسمك الظاهر" maxlength="50" aria-label="الاسم"><button class="btn">إنشاء الملف الشخصي</button></form></div>`;
}
function codeScreen() {
  app.innerHTML = `<div class="auth"><h1>التحقق بخطوتين</h1><p>أدخل الرمز من تطبيق المصادقة</p><form class="stack" data-form="code"><input class="field" name="code" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" required aria-label="الرمز"><button class="btn">تأكيد</button></form><button class="link" data-act="logout">تسجيل الخروج</button></div>`;
}
const clean = u => u.trim().toLowerCase();
const validName = u => /^[a-z0-9_.]{3,20}$/.test(u);
async function start() {
  people = {}; shown = {}; stack = []; view = { name: 'home' };
  user = await db.auth.user();
  if (!user) return authScreen();
  if (await db.auth.needsCode()) return codeScreen();
  me = (await db.select('profiles', { eq: { id: user.id }, order: false }))[0];
  if (!me) return usernameScreen();
  people[me.id] = me; render();
}

/* ---------- الأحداث ---------- */
const actions = {
  demo: async () => { await db.auth.demo(); await start(); },
  google: () => db.auth.google(),
  authMode: id => authScreen(id),
  forgot: async () => { const e = $('[name=email]').value; if (!e) return toast('اكتب بريدك في الحقل أولاً'); await db.auth.reset(e); toast('إن كان البريد مسجلاً فستصلك رسالة'); },
  tabnav: id => { stack = []; view = { name: id }; render(); },
  go: (_, el) => go(el.dataset.to),
  back: () => { view = stack.pop() || { name: 'home' }; render(); },
  close: () => { const story = $('.viewer'); ed = null; close(); if (story) render(true); },
  dismiss: (_, el, ev) => { if (ev.target === el) close(); },
  tab: async id => { view.tab = id; await render(true); },
  user: id => id === me.id ? go('profile') : go('profile', { id }),
  tag: id => go('tag', { id }),
  open: id => go('post', { id }),
  list: (id, el) => go('list', { id, to: el.dataset.to }),
  chatWith: id => go('chat', { id }),
  refresh: () => render(),
  create: createMenu,
  pick,
  preset: n => { ed.preset = n; ed.adj = [...PRESETS[n]]; drawEditor(); },
  ratio: v => { ed.ratio = +v; drawEditor(); },
  rotate: () => { ed.rot = (ed.rot + 90) % 360; drawEditor(); },
  step: n => { ed.step = +n; drawEditor(); },
  publish: async (_, el) => { el.disabled = true; el.textContent = 'جارٍ النشر…'; try { await publish(); } catch (e) { el.disabled = false; el.textContent = 'إعادة المحاولة'; throw e; } },
  mute: (_, el) => { el.muted = !el.muted; },
  like: async (id, el) => {
    const p = shown[id], on = !p.liked;
    if (on) await db.insert('likes', { post_id: id, user_id: me.id }); else await db.remove('likes', { post_id: id, user_id: me.id });
    p.liked = on; p.like_count += on ? 1 : -1; el.classList.toggle('liked', on); el.setAttribute('aria-pressed', on); $('span', el).textContent = likeText(p);
  },
  save: async (id, el) => {
    const p = shown[id], on = !p.saved;
    if (on) await db.insert('saves', { post_id: id, user_id: me.id }); else await db.remove('saves', { post_id: id, user_id: me.id });
    p.saved = on; el.classList.toggle('saved', on); toast(on ? 'تم الحفظ' : 'أُزيل من المحفوظات');
  },
  comments: id => showComments(id),
  delComment: async (id, el) => { await db.remove('comments', { id }); shown[el.dataset.post].comment_count--; await showComments(el.dataset.post); },
  share: async id => {
    const text = id === 'me' ? `تابعني على QFY: @${me.username}` : `منشور من @${who(shown[id].author).username} على QFY`;
    if (navigator.share) return navigator.share({ text, url: location.href }).catch(() => {});
    try { await navigator.clipboard.writeText(text + ' ' + location.href); toast('نُسخ الرابط'); } catch { toast(text); }
  },
  story: id => {
    const list = Object.values(shown).filter(p => p.kind === 'story' && p.author === id && Date.now() - new Date(p.created_at) < 864e5).sort((a, b) => a.created_at.localeCompare(b.created_at));
    if (list.length) playStory(list, 0); else if (id === me.id) pick('story');
  },
  postMenu: id => shown[id].author === me.id
    ? choice([['editPost', 'تعديل الوصف', id], ['archive', shown[id].archived ? 'إعادة إلى الملف' : 'أرشفة', id], ['delPost', 'حذف', id, true]])
    : choice([['report', 'إبلاغ عن المنشور', id, true], ['block', 'حظر صاحب المنشور', shown[id].author, true]]),
  editPost: id => { const p = shown[id]; sheet(`<form class="stack" data-form="editPost" data-id="${id}"><textarea class="field" name="caption" rows="4" maxlength="2200" aria-label="الوصف">${esc(p.caption)}</textarea><input class="field" name="location" placeholder="الموقع" value="${esc(p.location)}" aria-label="الموقع"><label class="row"><input type="checkbox" name="off" ${p.comments_off ? 'checked' : ''}>إيقاف التعليقات</label><button class="btn">حفظ التعديلات</button></form>`); },
  archive: async id => { const on = !shown[id].archived; await db.update('posts', { id }, { archived: on }); close(); toast(on ? 'نُقل إلى الأرشيف' : 'عاد إلى ملفك'); render(); },
  delPost: id => removePost(id),
  report: id => { clearTimeout(storyTimer); choice([['sendReport', 'محتوى مزعج أو احتيال', id + '|spam'], ['sendReport', 'إساءة أو تنمر', id + '|abuse'], ['sendReport', 'محتوى غير لائق', id + '|adult'], ['sendReport', 'خطر على طفل', id + '|child']]); },
  sendReport: async v => { const [post_id, reason] = v.split('|'); await db.insert('reports', { reporter: me.id, post_id, reason }); close(); toast('وصل بلاغك'); },
  userMenu: id => choice([['block', 'حظر الحساب', id, true]]),
  block: id => confirmBox('لن يرى منشوراتك أو يراسلك، وتُلغى المتابعة بينكما.', 'حظر', async () => { await db.insert('blocks', { blocker: me.id, blocked: id }); toast('تم الحظر'); render(); }),
  unblock: async id => { await db.remove('blocks', { blocker: me.id, blocked: id }); toast('أُلغي الحظر'); render(); },
  follow: async id => {
    const m = { follower: me.id, following: id };
    if ((await db.select('follows', { eq: m })).length) await db.remove('follows', m);
    else await db.insert('follows', { ...m, status: who(id).is_private ? 'pending' : 'active' });
    await render(true);
  },
  accept: async id => { await db.update('follows', { follower: id, following: me.id }, { status: 'active' }); await render(true); },
  removeFollower: async id => { await db.remove('follows', { follower: id, following: me.id }); await render(true); },
  theme: () => theme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'),
  logout: async () => { await db.auth.signOut(); await start(); },
  logoutAll: async () => { await db.auth.signOut(true); await start(); },
  mfaOn: async () => { const f = await db.auth.enroll(); sheet(`<h2>امسح الرمز بتطبيق المصادقة</h2><img src="${esc(f.qr)}" alt="رمز QR" style="width:200px;margin:auto;background:#fff"><p class="mute">أو أدخل المفتاح يدوياً: <span class="ltr">${esc(f.secret)}</span></p><form class="stack" data-form="enroll" data-id="${f.id}"><input class="field" name="code" inputmode="numeric" maxlength="6" required placeholder="الرمز المكون من 6 أرقام" aria-label="الرمز"><button class="btn">تفعيل</button></form>`); },
  mfaOff: () => confirmBox('سيصبح الدخول بكلمة المرور أو Google فقط.', 'إيقاف التحقق', async () => { await db.auth.unenroll((await db.auth.factor()).id); render(); }),
  export: async () => {
    if (!db.live) return toast('تنزيل البيانات يعمل بعد ربط الخادم');
    const q = (t, c) => db.select(t, { eq: { [c]: me.id }, order: false, limit: 1000 });
    const data = { profile: me, posts: await q('posts', 'author'), comments: await q('comments', 'author'), likes: await q('likes', 'user_id'), saves: await q('saves', 'user_id'), following: await q('follows', 'follower'), followers: await q('follows', 'following'), sent: await q('messages', 'sender'), received: await q('messages', 'recipient') };
    const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' })); a.download = 'qfy-data.json'; a.click();
  },
  deleteAccount: () => confirmBox('سيُحذف حسابك ومنشوراتك ورسائلك نهائياً ولا يمكن التراجع.', 'حذف الحساب', async () => {
    const mine = await db.select('posts', { eq: { author: me.id }, limit: 1000 });
    await db.removeFiles('media', mine.map(p => p.media_path));
    if (me.avatar) await db.removeFiles('avatars', [me.avatar]);
    await db.auth.deleteAccount(); await start();
  }),
};
const forms = {
  auth: async (d, f) => {
    if (f.dataset.id === 'in') { await db.auth.signIn(d.email, d.password); return start(); }
    if (await db.auth.signUp(d.email, d.password)) return start();
    authScreen(); toast('أرسلنا رابط تأكيد إلى بريدك');
  },
  register: async d => {
    const username = clean(d.username);
    if (!validName(username)) return toast('اسم المستخدم: 3 أحرف إنجليزية على الأقل دون مسافات');
    await db.insert('profiles', { id: user.id, username, name: d.name.trim() }); await start();
  },
  code: async d => { await db.auth.verify((await db.auth.factor()).id, d.code); await start(); },
  enroll: async (d, f) => { await db.auth.verify(f.dataset.id, d.code); close(); toast('فُعّل التحقق بخطوتين'); render(); },
  password: async (d, f) => { await db.auth.password(d.password); f.reset(); close(); toast('تغيرت كلمة المرور'); },
  profile: async d => {
    const username = clean(d.username);
    if (!validName(username)) return toast('اسم المستخدم: 3 أحرف إنجليزية على الأقل دون مسافات');
    await db.update('profiles', { id: me.id }, { username, name: d.name.trim(), bio: d.bio.trim(), link: d.link.trim() });
    toast('حُفظت التعديلات'); view = stack.pop() || { name: 'profile' }; delete people[me.id]; await loadPeople([me.id]); me = people[me.id]; render();
  },
  comment: async (d, f) => { const id = f.dataset.id; if (!d.body.trim()) return; await db.insert('comments', { post_id: id, author: me.id, body: d.body.trim() }); shown[id].comment_count++; await showComments(id); },
  message: async d => { if (!d.body.trim()) return; await db.insert('messages', { sender: me.id, recipient: view.id, body: d.body.trim() }); await render(); scrollTo(0, document.body.scrollHeight); },
  editPost: async (d, f) => { await db.update('posts', { id: f.dataset.id }, { caption: d.caption.trim(), location: d.location.trim(), tags: tagsOf(d.caption), comments_off: !!d.off }); close(); toast('حُفظت التعديلات'); render(true); },
};
document.addEventListener('click', async e => {
  const el = e.target.closest('[data-act]'); if (!el || el.disabled) return;
  try { await actions[el.dataset.act](el.dataset.id, el, e); } catch (x) { fail(x); }
});
document.addEventListener('submit', async e => {
  e.preventDefault();
  const f = e.target, b = $('button:not([type=button])', f);
  if (b) b.disabled = true;
  try { await forms[f.dataset.form](Object.fromEntries(new FormData(f)), f); } catch (x) { fail(x); }
  if (b) b.disabled = false;
});
let typing, checking;
document.addEventListener('input', e => {
  const t = e.target;
  if (t.dataset.ed !== undefined && ed) return onEdit(t);
  if (t.id === 'q') { view.q = t.value; clearTimeout(typing); typing = setTimeout(async () => { const q = t.value, html = await results(); if ($('#results') && view.q === q) $('#results').innerHTML = html; }, 250); }
  if (t.dataset.change === 'check') {
    clearTimeout(checking);
    checking = setTimeout(async () => {
      const u = clean(t.value), out = $('#avail'); if (!out) return;
      if (!validName(u)) return out.textContent = '3 أحرف على الأقل: إنجليزية وأرقام ونقطة وشرطة سفلية';
      const taken = (await db.select('profiles', { eq: { username: u }, order: false })).length;
      if (clean(t.value) === u) out.textContent = taken ? `${u} مستخدم، اختر اسماً آخر` : `${u} متاح`;
    }, 300);
  }
});
document.addEventListener('change', async e => {
  const t = e.target;
  try {
    if (t.dataset.change === 'setting') {
      const v = t.type === 'checkbox' ? t.checked : t.value;
      await db.update('profiles', { id: me.id }, { [t.name]: v }); me[t.name] = v; toast('حُفظ');
    }
    if (t.dataset.change === 'avatar' && t.files[0]) {
      const img = new Image(); img.src = URL.createObjectURL(t.files[0]); await img.decode();
      const c = document.createElement('canvas'); c.width = c.height = 400;
      const s = Math.min(img.naturalWidth, img.naturalHeight);
      c.getContext('2d').drawImage(img, (img.naturalWidth - s) / 2, (img.naturalHeight - s) / 2, s, s, 0, 0, 400, 400);
      const blob = await new Promise(r => c.toBlob(r, 'image/jpeg', .85)), old = me.avatar, path = `${me.id}/${uid()}.jpg`;
      await db.upload('avatars', path, blob); await db.update('profiles', { id: me.id }, { avatar: path }); me.avatar = path; people[me.id] = me;
      if (old) await db.removeFiles('avatars', [old]);
      render(true);
    }
  } catch (x) { fail(x); }
});

(async () => {
  try {
    await db.init(() => sheet('<h2>كلمة مرور جديدة</h2><form class="stack" data-form="password"><input class="field" type="password" name="password" minlength="8" autocomplete="new-password" required aria-label="كلمة المرور الجديدة"><button class="btn">حفظ كلمة المرور</button></form>'));
    await start();
  } catch (e) { authScreen(); fail(e); }
})();
})();
