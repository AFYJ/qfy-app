/* القصص والصور الشخصية والمنشورات والملف والنشاط والحسابات والإشراف */
const { accounts } = window.QFY;
Object.assign(P, {
  image: '<rect x="3" y="3" width="18" height="18" rx="5"/><circle cx="9" cy="9" r="2"/><path d="M5 19l5-6 4 4 2-2 4 4"/>',
  flip: '<path d="M4 9a8 8 0 0 1 14-3l2 2M20 4v4h-4M20 15a8 8 0 0 1-14 3l-2-2M4 20v-4h4"/>',
  eye: '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7-10-7-10-7z"/><circle cx="12" cy="12" r="3"/>',
});
let storyMap = {}, seen = new Set(), myFollows = {}, unread = { n: 0, m: 0 };

async function loadStories() {
  if (!me) return;
  const follows = await db.select('follows', { eq: { follower: me.id }, limit: 1000 });
  myFollows = Object.fromEntries(follows.map(f => [f.following, f.status]));
  const [stories, views, notes, inbox] = await Promise.all([
    posts({ eq: { kind: 'story' }, after: new Date(Date.now() - 864e5).toISOString(), asc: true }),
    db.select('views', { eq: { user_id: me.id }, after: new Date(Date.now() - 864e5).toISOString(), limit: 1000 }),
    db.select('notifications', { eq: { user_id: me.id, read: false } }).then(l => db.live ? l : l.filter(x => !x.read)),
    db.select('messages', { eq: { recipient: me.id } }),
  ]);
  seen = new Set(views.map(v => v.post_id));
  storyMap = {}; stories.forEach(s => (storyMap[s.author] ||= []).push(s));
  unread = { n: notes.length, m: inbox.filter(m => !m.read_at).length };
  people[me.id] = me;
}

/* حلقة حمراء حول الصورة في كل مكان عند وجود قصة */
const plainAv = av;
av = (p, cls = '', noStory) => {
  const list = storyMap[p.id];
  if (!list || noStory) return plainAv(p, cls);
  const done = list.every(s => seen.has(s.id));
  return `<span class="ring ${done ? 'seen' : ''}" data-act="story" data-id="${p.id}" role="button" tabindex="0" aria-label="عرض القصة">${plainAv(p, cls)}</span>`;
};

rich = s => esc(s).replace(/(^|\s)([#@])([\p{L}\p{N}_.]+)/gu, (m, a, sign, t) => {
  const word = t.replace(/\.+$/, ''), rest = t.slice(word.length);
  return `${a}<button class="tag" data-act="${sign === '#' ? 'tag' : 'mention'}" data-id="${word}">${sign}${word}</button>${rest}`;
});

const safeLook = l => /^[a-z0-9()%. -]*$/i.test(l || '') ? l || '' : '';
media = (p, cls = 'media', attrs = 'playsinline loop muted preload="metadata"') => {
  const f = p.frame || {}, r = f.r ? clamp(f.r, .3, 2.5) : 0, video = p.media_type === 'video';
  const inner = video
    ? `<video src="${esc(p.url)}" ${attrs} style="filter:${safeLook(p.look)};object-fit:${f.fit === 'contain' ? 'contain' : 'cover'};object-position:${50 - clamp(f.x, -100, 100) / 2}% ${50 - clamp(f.y, -100, 100) / 2}%;transform:scale(${clamp(f.z || 1, 1, 3)})"></video>`
    : `<img loading="lazy" decoding="async" src="${esc(p.url)}" alt="${esc(p.caption || 'صورة منشورة')}">`;
  const over = video && Array.isArray(p.overlays) ? p.overlays.slice(0, 15).map(o => overlaySpan(o)).join('') : '';
  return `<div class="frame ${cls} ${r ? '' : 'free'}" ${r ? `style="--r:${r}"` : ''}>${inner}${over}</div>`;
};

actBtns = p => `<button class="ib ${p.liked ? 'liked' : ''}" data-act="like" data-id="${p.id}" aria-label="إعجاب" aria-pressed="${p.liked}">${icon('heart')}<span>${likeText(p)}</span></button>
  <button class="ib" data-act="comments" data-id="${p.id}" aria-label="التعليقات">${icon('chat')}<span>${p.comment_count}</span></button>
  ${btn('share', 'send', 'مشاركة', `data-id="${p.id}"`)}`;
card = p => { const a = who(p.author); return `<article class="post" data-view="${p.id}">
  <div class="head row">${av(a)}<button class="row grow" data-act="user" data-id="${a.id}"><span>${uname(a)}<br><span class="mute">${esc(p.location)}</span></span></button>${btn('postMenu', 'more', 'خيارات المنشور', `data-id="${p.id}"`)}</div>
  <div class="tapzone" data-act="tap" data-id="${p.id}">${media(p)}</div>
  <div class="acts">${actBtns(p)}<span class="grow"></span>${p.view_count ? `<span class="mute row">${icon('eye')}${p.view_count}</span>` : ''}<button class="ib ${p.saved ? 'saved' : ''}" data-act="save" data-id="${p.id}" aria-label="حفظ">${icon('save')}</button></div>
  <div class="cap">${uname(a)} ${rich(p.caption)}</div>
  <div class="cap mute">${new Date(p.created_at).toLocaleDateString('ar-IQ', { day: 'numeric', month: 'long' })}</div></article>`; };
grid = list => list.length ? `<div class="grid">${list.map(p => `<button data-act="open" data-id="${p.id}" aria-label="فتح المنشور">${p.media_type === 'video' ? `<video src="${esc(p.url)}#t=0.1" muted preload="metadata"></video>` : `<img loading="lazy" decoding="async" src="${esc(p.url)}" alt="">`}<i>${p.kind === 'reel' ? '▶ ' + (p.view_count || 0) : p.media_type === 'video' ? '▶' : ''}</i></button>`).join('')}</div>` : empty('لا توجد منشورات هنا بعد');

const followBtn = p => !me || p.id === me.id ? '' : `<button class="btn small ${myFollows[p.id] ? 'alt' : ''}" data-act="follow" data-id="${p.id}">${myFollows[p.id] === 'active' ? 'تتابعه' : myFollows[p.id] === 'pending' ? 'تم الطلب' : 'متابعة'}</button>`;
userRow = (p, end = '') => `<div class="item">${av(p)}<button class="row grow" data-act="user" data-id="${p.id}"><span>${uname(p)}<br><span class="mute">${esc(p.name)}</span></span></button>${end || followBtn(p)}</div>`;

async function suggestions() {
  const list = (await db.rpc('suggestions')) || [];
  if (!list.length) return '';
  await loadPeople(list.map(x => x.id));
  return `<div class="group">اقتراحات للمتابعة</div><div class="suggest">${list.map(x => { const p = who(x.id); return `<div class="sug">${av(p, 'lg')}<button data-act="user" data-id="${p.id}">${uname(p)}</button><span class="mute">${x.mutual ? x.mutual + ' متابَع مشترك' : 'جديد على QFY'}</span>${followBtn(p)}</div>`; }).join('')}</div>`;
}
const badge = n => n ? `<span class="count">${n > 99 ? '99+' : n}</span>` : '';

screens.home = async () => {
  const ids = [...await followingIds(), me.id];
  const [feed, sug] = await Promise.all([posts({ in: { author: ids, kind: ['post', 'reel'] }, limit: 30 }), suggestions()]);
  const ring = (id, label) => `<button class="story" data-act="story" data-id="${id}"><span class="ring big ${storyMap[id] ? (storyMap[id].every(s => seen.has(s.id)) ? 'seen' : '') : 'none'}">${av(who(id), '', true)}</span><span>${label}</span></button>`;
  const cards = feed.map(card);
  cards.splice(Math.min(2, cards.length), 0, sug);
  return `<header class="top"><div class="brand"><img src="icons/icon-192.png" alt=""><b>QFY</b></div>
    <button class="ib" data-act="go" data-to="activity" aria-label="النشاط">${icon('heart')}${badge(unread.n)}</button>
    <button class="ib" data-act="go" data-to="inbox" aria-label="الرسائل">${icon('chat')}${badge(unread.m)}</button></header>
    <div class="stories">${ring(me.id, storyMap[me.id] ? 'قصتك' : 'أضف قصة')}${Object.keys(storyMap).filter(i => i !== me.id && ids.includes(i)).map(i => ring(i, `<span class="ltr">${esc(who(i).username)}</span>`)).join('')}</div>
    ${cards.join('')}${feed.length ? '' : empty('تابع أشخاصاً لتظهر منشوراتهم هنا')}`;
};

screens.profile = async () => {
  const id = view.id || me.id;
  delete people[id]; await loadPeople([id]);
  const p = who(id), mine = id === me.id;
  if (mine) me = p;
  const [followers, following, all, hidden] = await Promise.all([
    db.select('follows', { eq: { following: id, status: 'active' }, limit: 1000 }),
    db.select('follows', { eq: { follower: id, status: 'active' }, limit: 1000 }),
    db.select('posts', { eq: { author: id }, in: { kind: ['post', 'reel'] } }),
    blockedIds(),
  ]);
  const isBlocked = hidden.includes(id), state = myFollows[id];
  const locked = isBlocked || (!mine && p.is_private && state !== 'active');
  const tab = view.tab || 'post', visible = all.filter(x => !x.archived);
  const list = locked ? [] : await hydrate(tab === 'saved'
    ? await db.select('posts', { in: { id: (await db.select('saves', { eq: { user_id: me.id } })).map(s => s.post_id) } })
    : tab === 'reel' ? visible.filter(x => x.kind === 'reel') : visible);
  const stat = (n, l, act) => `<button ${act && !locked ? `data-act="list" data-id="${id}" data-to="${act}"` : ''}><b>${n}</b>${l}</button>`;
  const title = mine ? `<button class="ltr" data-act="accounts" aria-label="تبديل الحساب">${esc(p.username)} ▾</button>` : `<span class="ltr">${esc(p.username)}</span>`;
  const picture = storyMap[id] ? av(p, 'lg') : mine ? `<span data-act="camera" data-id="story" role="button" aria-label="أضف قصة">${av(p, 'lg')}</span>` : av(p, 'lg');
  return pageTop(title, mine ? btn('go', 'menu', 'الإعدادات', 'data-to="settings"') : btn('userMenu', 'more', 'خيارات الحساب', `data-id="${id}"`)) +
    `<div class="pad stack"><div class="row">${picture}<div class="stats">${stat(locked ? '–' : visible.length, 'منشور')}${stat(followers.length, 'متابِع', 'followers')}${stat(following.length, 'يتابع', 'following')}</div></div>
    <div><b>${esc(p.name)}</b> ${p.is_private ? '<span class="mute">حساب خاص</span>' : ''}${p.suspended ? '<span class="mute"> · حساب موقوف</span>' : ''}<div style="white-space:pre-wrap">${rich(p.bio)}</div>${/^https?:\/\//i.test(p.link) ? `<a class="ltr" href="${esc(p.link)}" target="_blank" rel="noopener noreferrer">${esc(p.link)}</a>` : ''}</div>
    <div class="row">${mine ? '<button class="btn alt grow" data-act="go" data-to="edit">تعديل الملف</button><button class="btn alt grow" data-act="share" data-id="me">مشاركة الملف</button>'
      : isBlocked ? `<button class="btn alt grow" data-act="unblock" data-id="${id}">إلغاء الحظر</button>`
      : `<button class="btn grow ${state ? 'alt' : ''}" data-act="follow" data-id="${id}">${state === 'active' ? 'إلغاء المتابعة' : state === 'pending' ? 'إلغاء الطلب' : 'متابعة'}</button><button class="btn alt grow" data-act="chatWith" data-id="${id}">مراسلة</button>`}</div></div>
    <div class="seg">${[['post', 'المنشورات'], ['reel', 'المقاطع'], ...(mine ? [['saved', 'المحفوظات']] : [])].map(([k, l]) => `<button data-act="tab" data-id="${k}" class="${tab === k ? 'on' : ''}">${l}</button>`).join('')}</div>
    ${locked ? empty(isBlocked ? 'حظرت هذا الحساب' : 'هذا الحساب خاص. تابعه لترى منشوراته') : grid(list)}`;
};

screens.reels = async () => {
  const list = await posts({ eq: { kind: 'reel' }, limit: 30 });
  return `<div class="reels">${list.map(p => `<section class="reel" data-view="${p.id}"><div class="tapzone" data-act="tap" data-id="${p.id}">${media(p, 'fill')}</div>
    <div class="info"><div class="row">${av(who(p.author))}<button data-act="user" data-id="${p.author}">${uname(who(p.author))}</button>${followBtn(who(p.author))}</div><div>${rich(p.caption)}</div></div>
    <div class="side">${actBtns(p)}<span class="ib">${icon('eye')}<span>${p.view_count || 0}</span></span>${btn('postMenu', 'more', 'خيارات', `data-id="${p.id}"`)}</div></section>`).join('') || empty('لا توجد مقاطع بعد. انشر أول مقطع من زر +')}</div>`;
};

const NOTE = { follow: 'بدأ بمتابعتك', request: 'طلب متابعتك', accepted: 'قبل طلب متابعتك', like: 'أعجب بمنشورك', comment: 'علّق', reply: 'رد على تعليقك', mention: 'أشار إليك' };
screens.activity = async () => {
  const [items, requests] = await Promise.all([db.select('notifications', { eq: { user_id: me.id }, limit: 80 }), db.select('follows', { eq: { following: me.id, status: 'pending' } })]);
  await loadPeople([...items.map(i => i.actor), ...requests.map(r => r.follower)]);
  if (unread.n) { await db.update('notifications', { user_id: me.id }, { read: true }); unread.n = 0; }
  return pageTop('النشاط') + (requests.length ? '<div class="group">طلبات المتابعة</div>' + requests.map(r => userRow(who(r.follower), `<button class="btn small" data-act="accept" data-id="${r.follower}">قبول</button><button class="btn small alt" data-act="removeFollower" data-id="${r.follower}">رفض</button>`)).join('') : '') +
    (items.filter(i => i.type !== 'request').map(i => `<div class="item ${i.read ? '' : 'new'}">${av(who(i.actor))}<button class="grow start" data-act="${i.post_id ? 'open' : 'user'}" data-id="${i.post_id || i.actor}">${uname(who(i.actor))} ${NOTE[i.type] || ''} ${i.body ? `<span class="mute">${esc(i.body)}</span>` : ''}</button></div>`).join('') || (requests.length ? '' : empty('الإعجابات والتعليقات والمتابعون الجدد يظهرون هنا')));
};

/* ---------- التعليقات والردود ---------- */
let replyTo = null;
showComments = async id => {
  const list = await db.select('comments', { eq: { post_id: id }, asc: true }), p = shown[id];
  await loadPeople(list.map(c => c.author));
  const row = (c, child) => `<div class="row comment ${child ? 'child' : ''}">${av(who(c.author))}<div class="grow"><button data-act="user" data-id="${c.author}">${uname(who(c.author))}</button> ${rich(c.body)}
    <div class="row mute"><button data-act="reply" data-id="${c.parent || c.id}" data-name="${esc(who(c.author).username)}" data-post="${id}">رد</button>${c.author === me.id || p.author === me.id ? `<button data-act="delComment" data-id="${c.id}" data-post="${id}">حذف</button>` : ''}</div></div></div>`;
  sheet(`<h2>التعليقات</h2>${list.filter(c => !c.parent).map(c => row(c) + list.filter(r => r.parent === c.id).map(r => row(r, true)).join('')).join('') || empty('كن أول من يعلّق')}
    ${p.comments_off ? '<p class="mute">التعليقات متوقفة على هذا المنشور</p>' : `<form class="row" data-form="comment" data-id="${id}"><input class="field grow" name="body" maxlength="500" placeholder="أضف تعليقاً أو @إشارة" required aria-label="تعليق"><button class="btn">نشر</button></form>`}`);
  replyTo = null;
};
forms.comment = async (d, f) => {
  const id = f.dataset.id; if (!d.body.trim()) return;
  await db.insert('comments', { post_id: id, author: me.id, body: d.body.trim(), ...(replyTo && { parent: replyTo }) });
  shown[id].comment_count++; await showComments(id);
};

/* ---------- عارض القصص ---------- */
playStory = (list, i) => {
  close();
  if (i < 0) i = 0;
  if (i >= list.length) return render(true);
  const s = list[i], a = who(s.author), mine = a.id === me.id;
  layer.innerHTML = `<div class="viewer">${media(s, 'm', 'autoplay playsinline')}
    <div class="bar">${list.map((_, n) => `<i class="${n < i ? 'done' : n === i ? 'now' : ''}"></i>`).join('')}</div>
    <div class="who row">${av(a, '', true)}<span class="grow">${uname(a)}<br>${s.caption ? `<span>${esc(s.caption)}</span>` : ''}</span>${mine ? '<button class="btn alt small" id="sdel">حذف</button>' : `<button class="btn alt small" data-act="report" data-id="${s.id}">إبلاغ</button>`}${btn('close', 'x', 'إغلاق')}</div>
    <button class="tap" style="right:0" id="prev" aria-label="السابق"></button><button class="tap" style="left:0" id="next" aria-label="التالي"></button>
    <div class="story-foot">${mine ? `<button class="ib" data-act="viewers" data-id="${s.id}">${icon('eye')}<span>${s.view_count || 0} مشاهدة</span></button>`
      : `<form class="row" data-form="storyReply" data-id="${s.id}" data-to="${a.id}"><input class="field grow" name="body" maxlength="500" placeholder="رد على القصة" required aria-label="رد"><button class="btn">${icon('send')}</button></form>`}</div></div>`;
  $('#prev').onclick = () => playStory(list, i - 1);
  $('#next').onclick = () => playStory(list, i + 1);
  if (mine) $('#sdel').onclick = () => removePost(s.id);
  else { seen.add(s.id); db.upsert('views', { post_id: s.id, user_id: me.id }, 'post_id,user_id', true).catch(console.error); }
  const v = $('.viewer video'), next = () => playStory(list, i + 1);
  if (v) v.onended = next; else storyTimer = setTimeout(next, 6000);
  // الكتابة في الرد توقف القصة
  const input = $('.viewer input'); if (input) input.onfocus = () => { clearTimeout(storyTimer); v?.pause(); $('.viewer .now')?.classList.add('paused'); };
};
forms.storyReply = async (d, f) => { await db.insert('messages', { sender: me.id, recipient: f.dataset.to, body: d.body.trim(), kind: 'post', post_id: f.dataset.id }); close(); toast('أُرسل الرد'); render(true); };

/* ---------- المشاهدات والتشغيل التلقائي ---------- */
const viewed = new Set();
let watcher;
function observe() {
  watcher?.disconnect(); reelWatch?.disconnect();
  watcher = new IntersectionObserver(es => es.forEach(e => {
    const id = e.target.dataset.view, v = $('video', e.target);
    if (!e.isIntersecting) return v?.pause();
    v?.play().catch(() => {});
    if (shown[id] && shown[id].author !== me.id && !viewed.has(id)) { viewed.add(id); db.upsert('views', { post_id: id, user_id: me.id }, 'post_id,user_id', true).catch(() => viewed.delete(id)); }
  }), { threshold: .6 });
  app.querySelectorAll('[data-view]').forEach(el => watcher.observe(el));
}
const baseRender = render;
let storiesAt = 0, storiesVersion = -1, storiesUser;
async function refreshStories() {
  const must = storiesUser !== me?.id || storiesVersion !== db.version;
  if (!must && Date.now() - storiesAt < 30000) return;
  storiesAt = Date.now(); storiesVersion = db.version; storiesUser = me?.id;
  await loadStories().catch(console.error);
}
render = async keep => {
  document.body.classList.toggle('chatting', view.name === 'chat');
  document.body.classList.add('loading');
  const saved = !keep && view.name !== 'chat' && snapshots.get(viewKey());
  if (saved) { app.innerHTML = saved; app.dataset.page = saved; scrollTo(0, 0); }
  try { await refreshStories(); await baseRender(keep || !!saved); observe(); }
  finally { document.body.classList.remove('loading'); }
};
const baseClose = close;
close = () => { stopCamera(); baseClose(); };

/* ---------- الحسابات ---------- */
const baseAuth = authScreen;
authScreen = mode => {
  baseAuth(mode);
  if (db.live && accounts.list().some(a => a.slot !== accounts.active())) $('.auth').insertAdjacentHTML('beforeend', '<button class="link" data-act="cancelAdd">رجوع إلى حسابي</button>');
};
const baseStart = start;
let unsubscribe;
start = async () => {
  unsubscribe?.(); unsubscribe = null; me = null; db.clear(); snapshots.clear();
  await baseStart();
  if (me) { accounts.remember(me); unsubscribe = db.subscribe(me.id, onLive); db.select('signals', { eq: { recipient: me.id }, asc: true }).then(l => l.forEach(onSignal)).catch(() => {}); }
};

/* ---------- الإشراف ---------- */
const baseSettings = screens.settings;
screens.settings = async () => {
  const admin = (await db.select('admins', { eq: { user_id: me.id }, order: false })).length;
  return (await baseSettings()) + (admin ? '<div class="group">الإشراف</div><button class="item" data-act="go" data-to="moderation">لوحة البلاغات</button>' : '') +
    '<div class="group">الحسابات</div><button class="item" data-act="accounts">تبديل الحساب أو إضافة حساب</button>';
};
screens.moderation = async () => {
  const reports = await db.select('reports', {});
  const found = await hydrate(await db.select('posts', { in: { id: reports.map(r => r.post_id).filter(Boolean) } }));
  await loadPeople([...reports.map(r => r.reporter), ...reports.map(r => r.user_id).filter(Boolean)]);
  const reason = { spam: 'إزعاج أو احتيال', abuse: 'إساءة أو تنمر', adult: 'محتوى غير لائق', child: 'خطر على طفل' };
  return pageTop('لوحة البلاغات') + (reports.map(r => {
    const p = found.find(x => x.id === r.post_id), target = p ? p.author : r.user_id;
    if (!target) return '';
    return `<div class="pad stack modcard"><b>${reason[r.reason] || esc(r.reason)}</b><span class="mute">المبلِّغ: ${esc(who(r.reporter).username)} · صاحب المحتوى: ${esc(who(target).username)}</span>
      ${p ? `<div style="max-width:220px">${media(p, '', 'controls playsinline')}</div><span>${esc(p.caption)}</span>` : `<button class="btn alt" data-act="user" data-id="${target}">فتح الحساب</button>`}
      <div class="row">${p ? `<button class="btn danger small" data-act="modDelete" data-id="${p.id}">حذف المنشور</button>` : ''}
      <button class="btn danger small" data-act="suspend" data-id="${target}">${who(target).suspended ? 'رفع الإيقاف' : 'إيقاف الحساب'}</button>
      <button class="btn alt small" data-act="dismissReport" data-id="${r.id}">تجاهل</button></div></div>`;
  }).join('') || empty('لا توجد بلاغات'));
};

const baseFollow = actions.follow;
actions.follow = async (id, el) => {
  if (view.name !== 'reels') return baseFollow(id);
  const m = { follower: me.id, following: id };
  if (myFollows[id]) { await db.remove('follows', m); delete myFollows[id]; }
  else { myFollows[id] = who(id).is_private ? 'pending' : 'active'; await db.insert('follows', { ...m, status: myFollows[id] }); }
  el.outerHTML = followBtn(who(id));
};
Object.assign(actions, {
  mention: async name => { const [p] = await db.select('profiles', { eq: { username: name.toLowerCase() }, order: false }); if (!p) return toast('لا يوجد حساب بهذا الاسم'); people[p.id] = p; actions.user(p.id); },
  story: id => {
    const list = storyMap[id];
    if (list) { const at = list.findIndex(s => !seen.has(s.id)); playStory(list, id === me.id || at < 0 ? 0 : at); }
    else if (id === me.id) openCamera('story'); else actions.user(id);
  },
  viewers: async id => {
    clearTimeout(storyTimer); $('.viewer video')?.pause();
    const list = await db.select('views', { eq: { post_id: id }, limit: 500 }); await loadPeople(list.map(v => v.user_id));
    sheet(`<h2>شاهد القصة: ${list.length}</h2>${list.map(v => userRow(who(v.user_id), ' ')).join('') || empty('لم يشاهدها أحد بعد')}<button class="btn alt" data-act="close">إغلاق</button>`);
  },
  tap: (id, el) => {
    const now = Date.now(), v = $('video', el);
    if (now - (el.lastTap || 0) < 300) {
      clearTimeout(el.single); el.lastTap = 0;
      el.insertAdjacentHTML('beforeend', `<span class="burst">${icon('heart')}</span>`); setTimeout(() => $('.burst', el)?.remove(), 700);
      const b = $('[data-act=like]', el.closest('[data-view]'));
      if (b && !shown[id].liked) return actions.like(id, b);
    } else { el.lastTap = now; el.single = setTimeout(() => { if (v) v.muted = !v.muted; }, 310); }
  },
  reply: (id, el) => { replyTo = id; const i = $('.sheet [name=body]'); if (i) { i.value = `@${el.dataset.name} `; i.focus(); } },
  userMenu: id => choice([['reportUser', 'إبلاغ عن الحساب', id, true], ['block', 'حظر الحساب', id, true]]),
  reportUser: id => choice([['sendUserReport', 'إزعاج أو احتيال', id + '|spam'], ['sendUserReport', 'إساءة أو تنمر', id + '|abuse'], ['sendUserReport', 'خطر على طفل', id + '|child']]),
  sendUserReport: async v => { const [user_id, reason] = v.split('|'); await db.insert('reports', { reporter: me.id, user_id, reason }); close(); toast('وصل بلاغك'); },
  modDelete: id => confirmBox('سيُحذف المنشور وملفه نهائياً.', 'حذف', async () => { const p = shown[id]; await db.removeFiles('media', [p.media_path]); await db.remove('posts', { id }); toast('حُذف'); render(true); }),
  suspend: async id => { await db.rpc('set_suspended', { who: id, value: !who(id).suspended }); delete people[id]; toast('تم'); await render(true); },
  dismissReport: async id => { await db.remove('reports', { id }); await render(true); },
  accounts: () => {
    if (!db.live) return toast('تعدد الحسابات يعمل في النسخة المربوطة بالخادم');
    sheet(`<h2>حساباتك</h2>${accounts.list().map(a => `<button class="item" data-act="switch" data-id="${a.slot}">${plainAv(a)}<b class="ltr grow">${esc(a.username)}</b>${a.slot === accounts.active() ? '✓' : ''}</button>`).join('')}
      <button class="btn" data-act="addAccount">إضافة حساب</button><button class="btn alt" data-act="close">إغلاق</button>`);
  },
  switch: slot => slot === accounts.active() ? close() : accounts.use(slot),
  addAccount: () => accounts.list().length >= 5 ? toast('الحد خمسة حسابات على الجهاز') : accounts.add(),
  cancelAdd: () => accounts.cancel(),
  logout: async () => { await db.auth.signOut(); if (db.live) { accounts.forget(); location.reload(); } else await start(); },
  deleteAccount: () => confirmBox('سيُحذف حسابك ومنشوراتك ورسائلك نهائياً ولا يمكن التراجع.', 'حذف الحساب', async () => {
    const mine = await db.select('posts', { eq: { author: me.id }, limit: 1000 }), sent = await db.select('messages', { eq: { sender: me.id }, limit: 1000 });
    await db.removeFiles('media', mine.map(p => p.media_path));
    await db.removeFiles('chat', sent.map(m => m.media_path).filter(Boolean));
    if (me.avatar) await db.removeFiles('avatars', [me.avatar]);
    await db.auth.deleteAccount(); if (db.live) { accounts.forget(); location.reload(); } else await start();
  }),
});
