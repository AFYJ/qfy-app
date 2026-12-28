/* المحادثات والنوتات والمشاركة والمكالمات */
Object.assign(P, {
  phone: '<path d="M5 3h4l2 5-3 2a12 12 0 0 0 6 6l2-3 5 2v4a2 2 0 0 1-2 2A17 17 0 0 1 3 5a2 2 0 0 1 2-2z"/>',
  video: '<rect x="2" y="6" width="13" height="12" rx="3"/><path d="M15 11l7-4v10l-7-4z"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/>',
  sticker: '<circle cx="12" cy="12" r="9"/><path d="M8 14a5 5 0 0 0 8 0M9 9h.01M15 9h.01"/>',
});
const mediaUrls = {};
let replying = null, chatMsgs = [], recorder = null;
const other = m => m.sender === me.id ? m.recipient : m.sender;
const timeOf = m => new Date(m.created_at).toLocaleTimeString('ar-IQ', { hour: 'numeric', minute: '2-digit' });
const preview = m => ({ image: '📷 صورة', video: '🎬 فيديو', audio: '🎤 رسالة صوتية', sticker: m.body, post: m.body || '↗ منشور', call: '📞 ' + m.body }[m.kind] || m.body);

async function conversations() {
  const [a, b, prefs, hides, blocked] = await Promise.all([
    db.select('messages', { eq: { sender: me.id }, limit: 500 }), db.select('messages', { eq: { recipient: me.id }, limit: 500 }),
    db.select('chat_prefs', { eq: { user_id: me.id }, order: false }), db.select('message_hides', { eq: { user_id: me.id }, order: false, limit: 1000 }), blockedIds(),
  ]);
  const hidden = new Set(hides.map(h => h.message_id)), byUser = Object.fromEntries(prefs.map(p => [p.other_id, p])), list = {};
  [...a, ...b].sort((x, y) => y.created_at.localeCompare(x.created_at)).forEach(m => {
    const o = other(m), pref = byUser[o] || {};
    if (blocked.includes(o) || hidden.has(m.id) || (pref.cleared_at && Date.parse(m.created_at) <= Date.parse(pref.cleared_at))) return;
    list[o] ||= { id: o, last: m, unread: 0, pinned: !!pref.pinned, archived: !!pref.archived };
    if (m.recipient === me.id && !m.read_at) list[o].unread++;
  });
  await loadPeople(Object.keys(list));
  return Object.values(list).sort((x, y) => y.pinned - x.pinned || y.last.created_at.localeCompare(x.last.created_at));
}
const convRow = c => `<div class="item">${av(who(c.id))}<button class="grow start" data-act="chatWith" data-id="${c.id}">${c.pinned ? '📌 ' : ''}${uname(who(c.id))}<br><span class="${c.unread ? 'strong' : 'mute'}">${esc(String(preview(c.last)).slice(0, 50))}</span></button>${c.unread ? `<span class="count inline">${c.unread}</span>` : ''}${btn('convMenu', 'more', 'خيارات المحادثة', `data-id="${c.id}" data-pinned="${c.pinned ? 1 : ''}" data-archived="${c.archived ? 1 : ''}"`)}</div>`;
screens.inbox = async () => {
  const [list, notes] = await Promise.all([conversations(), db.select('notes', { after: new Date(Date.now() - 864e5).toISOString() })]);
  await loadPeople(notes.map(n => n.user_id));
  const mine = notes.find(n => n.user_id === me.id);
  const note = (p, body, act) => `<div class="note"><button class="bubble-note" data-act="${act}" data-id="${p.id}">${esc(body)}</button>${av(p, '')}<span class="ltr">${p.id === me.id ? 'نوتك' : esc(p.username)}</span></div>`;
  const archived = list.filter(c => c.archived).length;
  return pageTop('الرسائل', btn('accounts', 'user', 'تبديل الحساب')) +
    `<div class="notes">${note(me, mine?.body || '+ أضف نوت', 'editNote')}${notes.filter(n => n.user_id !== me.id).map(n => note(who(n.user_id), n.body, 'chatWith')).join('')}</div>` +
    (list.filter(c => !c.archived).map(convRow).join('') || empty('ابدأ محادثة من زر "مراسلة" في أي ملف شخصي')) +
    (archived ? `<button class="item mute" data-act="go" data-to="archivedChats">المحادثات المؤرشفة (${archived})</button>` : '');
};
screens.archivedChats = async () => pageTop('المؤرشفة') + ((await conversations()).filter(c => c.archived).map(convRow).join('') || empty('لا توجد محادثات مؤرشفة'));

async function messagesHTML(peer) {
  const [a, b, hides, prefs] = await Promise.all([
    db.select('messages', { eq: { sender: me.id, recipient: peer }, limit: 300 }), db.select('messages', { eq: { sender: peer, recipient: me.id }, limit: 300 }),
    db.select('message_hides', { eq: { user_id: me.id }, order: false, limit: 1000 }), db.select('chat_prefs', { eq: { user_id: me.id, other_id: peer }, order: false }),
  ]);
  const hidden = new Set(hides.map(h => h.message_id)), cleared = prefs[0]?.cleared_at ? Date.parse(prefs[0].cleared_at) : 0;
  chatMsgs = [...a, ...b].filter(m => !hidden.has(m.id) && Date.parse(m.created_at) > cleared).sort((x, y) => x.created_at.localeCompare(y.created_at));
  const need = chatMsgs.filter(m => m.media_path && !m.once && !mediaUrls[m.media_path]).map(m => m.media_path);
  if (need.length) Object.assign(mediaUrls, await db.urls(need, 'chat'));
  const ids = chatMsgs.map(m => m.post_id).filter(Boolean);
  const shared = ids.length ? await hydrate(await db.select('posts', { in: { id: ids } })) : [];
  if (b.some(m => !m.read_at)) await db.rpc('mark_read', { other: peer });
  return chatMsgs.map(m => {
    const mine = m.sender === me.id, q = m.reply_to && chatMsgs.find(x => x.id === m.reply_to), url = esc(mediaUrls[m.media_path] || '');
    let body;
    if (m.once) body = mine ? `<span>${m.kind === 'video' ? 'فيديو' : 'صورة'} مؤقتة · ${m.opened_at ? 'فُتحت' : 'لم تُفتح بعد'}</span>`
      : m.opened_at ? '<span class="mute">وسائط مؤقتة تم فتحها</span>' : `<button class="btn small" data-act="openOnce" data-id="${m.id}">👁 عرض ${m.kind === 'video' ? 'الفيديو' : 'الصورة'} مرة واحدة</button>`;
    else if (m.kind === 'image') body = `<img loading="lazy" decoding="async" src="${url}" alt="صورة مرسلة">`;
    else if (m.kind === 'video') body = `<video src="${url}" controls playsinline preload="metadata"></video>`;
    else if (m.kind === 'audio') body = `<audio src="${url}" controls preload="metadata"></audio>`;
    else if (m.kind === 'sticker') body = `<span class="big-sticker">${esc(m.body)}</span>`;
    else if (m.kind === 'post') { const p = shared.find(x => x.id === m.post_id); body = (p ? `<button class="shared" data-act="${p.kind === 'story' ? 'openStory' : 'open'}" data-id="${p.id}">${p.media_type === 'video' ? `<video src="${esc(p.url)}#t=0.1" muted preload="metadata"></video>` : `<img loading="lazy" decoding="async" src="${esc(p.url)}" alt="">`}<span class="ltr">${esc(who(p.author).username)}</span></button>` : '<span class="mute">المنشور غير متاح</span>') + (m.body ? `<div>${esc(m.body)}</div>` : ''); }
    else if (m.kind === 'call') body = `<span>📞 ${esc(m.body)}</span>`;
    else body = esc(m.body);
    return `<div class="bubble ${mine ? 'me' : ''} ${m.kind}" data-act="msgMenu" data-id="${m.id}">${q ? `<div class="quote">${esc(String(preview(q)).slice(0, 60))}</div>` : ''}${body}<small>${timeOf(m)}${mine && m.read_at ? ' · شوهدت' : ''}</small></div>`;
  }).join('') || empty('اكتب أول رسالة');
}
screens.chat = async () => {
  const peer = view.id; delete people[peer]; await loadPeople([peer]);
  const p = who(peer);
  return `<header class="top">${btn('back', 'back', 'رجوع')}${av(p)}<button class="grow start" data-act="user" data-id="${peer}"><b>${esc(p.name || p.username)}</b><br><span class="mute ltr">${esc(p.username)}</span></button>
    ${btn('call', 'phone', 'مكالمة صوتية', `data-id="${peer}"`)}${btn('videoCall', 'video', 'مكالمة فيديو', `data-id="${peer}"`)}</header>
    <div class="msgs" id="msgs">${await messagesHTML(peer)}</div>
    <div class="composer"><div id="replybar"></div><form class="row" data-form="message">${btn('attach', 'image', 'إرفاق صورة أو فيديو', 'type="button"')}${btn('stickers', 'sticker', 'ملصقات', 'type="button"')}
    <input class="field grow" name="body" maxlength="1000" placeholder="رسالة" autocomplete="off" aria-label="رسالة">${btn('record', 'mic', 'رسالة صوتية', 'type="button"')}<button class="btn" aria-label="إرسال">${icon('send')}</button></form></div>`;
};
const toBottom = () => scrollTo(0, document.documentElement.scrollHeight);
const baseGo = actions.chatWith;
actions.chatWith = async id => { replying = null; baseGo(id); setTimeout(toBottom, 350); };
async function refreshChat() {
  if (view.name !== 'chat' || !$('#msgs')) return;
  const peer = view.id, html = await messagesHTML(peer);
  if (view.name === 'chat' && view.id === peer && $('#msgs').innerHTML !== html) { $('#msgs').innerHTML = html; toBottom(); }
}
async function send(row, peer = view.id) {
  await db.insert('messages', { sender: me.id, recipient: peer, ...(replying && peer === view.id && { reply_to: replying }), ...row });
  replying = null; if ($('#replybar')) $('#replybar').innerHTML = ''; await refreshChat();
}
forms.note = async d => { if (!d.body.trim()) return; await db.upsert('notes', { user_id: me.id, body: d.body.trim(), created_at: new Date().toISOString() }, 'user_id'); close(); render(true); };
forms.message = async (d, f) => { if (!d.body.trim()) return; await send({ body: d.body.trim() }); f.reset(); };

async function sendFile(blob, kind, once, peer) {
  const type = blob.type.split(';')[0], ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'video/mp4': 'mp4', 'video/webm': 'webm', 'video/quicktime': 'mov', 'audio/webm': 'webm', 'audio/mp4': 'm4a', 'audio/ogg': 'ogg', 'audio/mpeg': 'mp3' }[type];
  if (!ext) return toast('نوع الملف غير مدعوم');
  if (blob.size > 25 * 1048576) return toast('الملف أكبر من 25 ميغابايت');
  const path = `${me.id}/${uid()}.${ext}`;
  toast('جارٍ الإرسال…');
  await db.upload('chat', path, blob);
  await send({ kind, media_path: path, once }, peer);
}
async function shrink(file) {
  const img = new Image(); img.src = URL.createObjectURL(file); await img.decode();
  const k = Math.min(1, 1600 / Math.max(img.naturalWidth, img.naturalHeight)), c = document.createElement('canvas');
  c.width = img.naturalWidth * k; c.height = img.naturalHeight * k; c.getContext('2d').drawImage(img, 0, 0, c.width, c.height);
  return new Promise(r => c.toBlob(r, 'image/jpeg', .85));
}
let pending = null;
function stopRecording(sendIt) {
  if (!recorder) return;
  const r = recorder; recorder = null; r.keep = sendIt; r.stop(); $('#replybar') && ($('#replybar').innerHTML = '');
}

/* ---------- المكالمات (WebRTC) ---------- */
const ICE = window.QFY.ice || [{ urls: ['stun:stun.l.google.com:19302', 'stun:stun.cloudflare.com:3478'] }];
let call = null, waitingIce = {};
const signal = (to, type, data = {}) => db.insert('signals', { sender: me.id, recipient: to, type, data });
function callUI(status) {
  let box = $('#call');
  if (!box) { box = document.createElement('div'); box.id = 'call'; document.body.append(box); }
  const p = who(call.peer);
  if (!box.dataset.peer) {
    box.dataset.peer = call.peer;
    box.innerHTML = `<video id="remote" autoplay playsinline></video><video id="local" autoplay muted playsinline class="mirror"></video><div class="call-head">${plainAv(p, 'lg')}<b class="ltr">${esc(p.username)}</b><span id="callStatus"></span></div><div class="call-foot" id="callBtns"></div>`;
  }
  $('#callStatus').textContent = status;
  $('#callBtns').innerHTML = call.incoming ? '<button class="btn" data-act="accept_call">رد</button><button class="btn danger" data-act="hangup">رفض</button>'
    : `<button class="btn alt" data-act="muteCall">${call.muted ? 'تشغيل المايك' : 'كتم'}</button>${call.video ? '<button class="btn alt" data-act="camCall">الكاميرا</button>' : ''}<button class="btn danger" data-act="hangup">إنهاء</button>`;
  box.classList.toggle('video', call.video);
}
async function peerConnection() {
  const c = call;
  c.stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: c.video ? { facingMode: 'user' } : false });
  if (call !== c) { c.stream.getTracks().forEach(t => t.stop()); throw new Error('انتهت المكالمة'); }
  c.pc = new RTCPeerConnection({ iceServers: ICE });
  c.stream.getTracks().forEach(t => c.pc.addTrack(t, c.stream));
  c.pc.onicecandidate = e => e.candidate && signal(c.peer, 'ice', e.candidate.toJSON()).catch(console.error);
  c.pc.ontrack = e => { $('#remote').srcObject = e.streams[0]; };
  c.pc.onconnectionstatechange = () => {
    if (call !== c) return;
    if (c.pc.connectionState === 'connected' && !c.started) { c.started = Date.now(); clearTimeout(c.ring); callUI('متصل'); c.clock = setInterval(() => { $('#callStatus').textContent = duration(c); }, 1000); }
    if (c.pc.connectionState === 'failed') { toast('تعذر الاتصال بين الشبكتين'); endCall(true); }
  };
  $('#local').srcObject = c.video ? c.stream : null;
}
const duration = c => { const s = Math.floor((Date.now() - c.started) / 1000); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; };
async function startCall(peer, video) {
  if (!db.live && !window.QFY.testCalls) return toast('المكالمات تعمل في النسخة المربوطة بالخادم');
  if (call) return;
  await loadPeople([peer]);
  call = { peer, video, caller: true }; callUI('جارٍ الاتصال…');
  try {
    await peerConnection();
    const offer = await call.pc.createOffer(); await call.pc.setLocalDescription(offer);
    await signal(peer, 'offer', { sdp: offer.sdp, video });
    call.ring = setTimeout(() => endCall(true), 45000);
  } catch (e) { endCall(false); toast(e.name === 'NotAllowedError' ? 'اسمح بالمايك والكاميرا لإجراء المكالمة' : 'تعذر بدء المكالمة'); }
}
function endCall(tell) {
  const c = call; if (!c) return; call = null;
  clearTimeout(c.ring); clearInterval(c.clock);
  c.stream?.getTracks().forEach(t => t.stop()); c.pc?.close(); $('#call')?.remove();
  if (tell) signal(c.peer, 'end').catch(console.error);
  if (c.caller && c.pc) send({ kind: 'call', body: `${c.video ? 'مكالمة فيديو' : 'مكالمة صوتية'} · ${c.started ? duration(c) : 'لم يُرد عليها'}` }, c.peer).catch(console.error);
}
async function addIce(list) { for (const x of list) await call.pc.addIceCandidate(x).catch(console.error); }
async function handleSignal(s) {
  db.remove('signals', { id: s.id }).catch(() => {});
  if (Date.now() - Date.parse(s.created_at || new Date()) > 60000) return;
  const mine = call && call.peer === s.sender;
  if (s.type === 'offer') {
    if (call) return signal(s.sender, 'busy');
    await loadPeople([s.sender]);
    call = { peer: s.sender, video: !!s.data.video, incoming: true, offer: s.data.sdp };
    callUI(call.video ? 'مكالمة فيديو واردة' : 'مكالمة صوتية واردة'); navigator.vibrate?.([300, 200, 300]);
    call.ring = setTimeout(() => endCall(false), 45000);
  } else if (s.type === 'ice') {
    if (mine && call.pc?.remoteDescription) await addIce([s.data]); else (waitingIce[s.sender] ||= []).push(s.data);
  } else if (!mine) return;
  else if (s.type === 'answer') { await call.pc.setRemoteDescription({ type: 'answer', sdp: s.data.sdp }); await addIce(waitingIce[s.sender] || []); delete waitingIce[s.sender]; }
  else { if (s.type === 'busy') toast('المستخدم في مكالمة أخرى'); delete waitingIce[s.sender]; endCall(false); }
}
let signalQueue = Promise.resolve();
function onSignal(s) { signalQueue = signalQueue.then(() => handleSignal(s)).catch(console.error); }

/* ---------- التحديث الفوري ---------- */
let badgeTimer;
function onLive(table, type, row, old) {
  if (table === 'signals') return onSignal(row);
  if (table === 'messages') {
    if (view.name === 'chat' && (type === 'DELETE' ? chatMsgs.some(m => m.id === old.id) : other(row) === view.id)) return refreshChat().catch(console.error);
    if (type === 'DELETE' && view.name !== 'inbox') return;
    if (type === 'INSERT') toast('رسالة جديدة');
  }
  if (table === 'notifications' && type === 'INSERT') toast('لديك إشعار جديد');
  clearTimeout(badgeTimer);
  badgeTimer = setTimeout(() => { if (['home', 'inbox', 'activity'].includes(view.name) && !layer.innerHTML) render(true); }, 500);
}

Object.assign(actions, {
  call: id => startCall(id, false), videoCall: id => startCall(id, true), hangup: () => endCall(true),
  accept_call: async () => {
    const c = call; c.incoming = false; clearTimeout(c.ring); callUI('جارٍ الاتصال…');
    try {
      await peerConnection();
      await c.pc.setRemoteDescription({ type: 'offer', sdp: c.offer });
      const answer = await c.pc.createAnswer(); await c.pc.setLocalDescription(answer);
      await signal(c.peer, 'answer', { sdp: answer.sdp });
      await addIce(waitingIce[c.peer] || []); delete waitingIce[c.peer];
    } catch (e) { endCall(true); toast('تعذر الرد. اسمح بالمايك والكاميرا'); }
  },
  muteCall: () => { call.muted = !call.muted; call.stream?.getAudioTracks().forEach(t => t.enabled = !call.muted); $('[data-act=muteCall]').textContent = call.muted ? 'تشغيل المايك' : 'كتم'; },
  camCall: () => call.stream?.getVideoTracks().forEach(t => t.enabled = !t.enabled),
  editNote: async () => { const [n] = await db.select('notes', { eq: { user_id: me.id }, order: false }); sheet(`<h2>نوتك</h2><p class="mute">تظهر لمتابعيك 24 ساعة</p><form class="stack" data-form="note"><input class="field" name="body" maxlength="60" value="${esc(n?.body || '')}" placeholder="بماذا تفكر؟" aria-label="النوت"><button class="btn">نشر النوت</button></form>${n ? '<button class="btn alt" data-act="delNote">حذف النوت</button>' : ''}`); },
  delNote: async () => { await db.remove('notes', { user_id: me.id }); close(); render(true); },
  convMenu: (id, el) => choice([['pin', el.dataset.pinned ? 'إلغاء التثبيت' : 'تثبيت', id + '|' + (el.dataset.pinned ? '' : 1)], ['archiveChat', el.dataset.archived ? 'إلغاء الأرشفة' : 'أرشفة', id + '|' + (el.dataset.archived ? '' : 1)], ['clearChat', 'مسح المحادثة', id, true]]),
  pin: async v => { const [id, on] = v.split('|'); await db.upsert('chat_prefs', { user_id: me.id, other_id: id, pinned: !!on }, 'user_id,other_id'); close(); render(true); },
  archiveChat: async v => { const [id, on] = v.split('|'); await db.upsert('chat_prefs', { user_id: me.id, other_id: id, archived: !!on }, 'user_id,other_id'); close(); render(true); },
  clearChat: id => confirmBox('تُمسح المحادثة من عندك فقط، وتبقى عند الطرف الآخر.', 'مسح', async () => { await db.upsert('chat_prefs', { user_id: me.id, other_id: id, cleared_at: new Date().toISOString() }, 'user_id,other_id'); render(true); }),
  msgMenu: (id, el, ev) => {
    if (ev.target.closest('audio,video,img')) return;
    const m = chatMsgs.find(x => x.id === id); if (!m) return;
    choice([['replyMsg', 'رد', id], ...(m.kind === 'text' ? [['copyMsg', 'نسخ', id]] : []), ['hideMsg', 'حذف من عندي', id, true], ...(m.sender === me.id ? [['unsend', 'حذف عند الجميع', id, true]] : [])]);
  },
  replyMsg: id => { close(); replying = id; const m = chatMsgs.find(x => x.id === id); $('#replybar').innerHTML = `<div class="row"><span class="quote grow">رد على: ${esc(String(preview(m)).slice(0, 60))}</span>${btn('noReply', 'x', 'إلغاء الرد')}</div>`; $('.composer [name=body]').focus(); },
  noReply: () => { replying = null; $('#replybar').innerHTML = ''; },
  copyMsg: async id => { close(); await navigator.clipboard.writeText(chatMsgs.find(x => x.id === id).body); toast('نُسخ'); },
  hideMsg: async id => { await db.upsert('message_hides', { user_id: me.id, message_id: id }, 'user_id,message_id', true); close(); await refreshChat(); },
  unsend: async id => { const m = chatMsgs.find(x => x.id === id); if (m.media_path) await db.removeFiles('chat', [m.media_path]); await db.remove('messages', { id }); close(); await refreshChat(); },
  stickers: () => sheet(`<div class="emojis">${STICKERS.map(e => `<button data-act="sendSticker" data-id="${e}">${e}</button>`).join('')}</div>`),
  sendSticker: async v => { close(); await send({ kind: 'sticker', body: v }); },
  attach: () => {
    const i = document.createElement('input'), peer = view.id; i.type = 'file'; i.accept = 'image/*,video/*';
    i.onchange = () => { if (!i.files[0]) return; pending = { file: i.files[0], peer }; choice([['sendMedia', 'إرسال', ''], ['sendMedia', 'مؤقتة: تُعرض مرة واحدة', 'once']]); };
    i.click();
  },
  sendMedia: async v => { const { file, peer } = pending; close(); const video = file.type.startsWith('video'); await sendFile(video ? file : await shrink(file), video ? 'video' : 'image', v === 'once', peer); },
  record: async () => {
    if (recorder) return stopRecording(true);
    const peer = view.id, stream = await navigator.mediaDevices.getUserMedia({ audio: true }).catch(() => null);
    if (!stream) return toast('اسمح بالمايك لتسجيل رسالة صوتية');
    const type = ['audio/mp4', 'audio/webm'].find(t => MediaRecorder.isTypeSupported(t)), chunks = [], r = new MediaRecorder(stream, { mimeType: type });
    r.ondataavailable = e => chunks.push(e.data);
    r.onstop = () => { stream.getTracks().forEach(t => t.stop()); clearTimeout(r.limit); if (r.keep) sendFile(new Blob(chunks, { type }), 'audio', false, peer).catch(fail); };
    r.limit = setTimeout(() => stopRecording(true), 120000);
    recorder = r; r.start();
    $('#replybar').innerHTML = '<div class="row"><span class="grow rec">● جارٍ التسجيل، اضغط المايك للإرسال</span><button class="btn alt small" data-act="cancelRec">إلغاء</button></div>';
  },
  cancelRec: () => stopRecording(false),
  openOnce: async id => {
    const m = chatMsgs.find(x => x.id === id);
    await db.rpc('open_once', { msg: id });
    const url = (await db.urls([m.media_path], 'chat', 60))[m.media_path];
    layer.innerHTML = `<div class="viewer">${m.kind === 'video' ? `<video class="m" src="${esc(url)}" autoplay playsinline controls controlslist="nodownload"></video>` : `<img class="m" src="${esc(url)}" alt="صورة مؤقتة">`}<div class="who row"><span class="grow">تُعرض مرة واحدة</span>${btn('closeOnce', 'x', 'إغلاق')}</div></div>`;
  },
  closeOnce: async () => { close(); await refreshChat(); },
  openStory: id => { const p = shown[id]; if (Date.now() - Date.parse(p.created_at) < 864e5) playStory([p], 0); else toast('انتهت هذه القصة'); },
  share: async id => {
    if (id === 'me') return shareOut(`تابعني على QFY: @${me.username}`);
    const chats = (await conversations()).map(c => c.id), ids = [...new Set([...chats, ...await followingIds()])].slice(0, 30);
    await loadPeople(ids);
    sheet(`<h2>إرسال إلى</h2>${ids.map(u => `<div class="item">${plainAv(who(u))}<span class="grow">${uname(who(u))}</span><button class="btn small" data-act="sendPost" data-id="${id}" data-to="${u}">إرسال</button></div>`).join('') || empty('تابع أشخاصاً لترسل إليهم')}<button class="btn alt" data-act="shareOut" data-id="${id}">مشاركة خارج QFY</button>`);
  },
  sendPost: async (id, el) => { el.disabled = true; await db.insert('messages', { sender: me.id, recipient: el.dataset.to, kind: 'post', post_id: id }); el.textContent = 'أُرسل'; },
  shareOut: id => shareOut(`منشور من @${who(shown[id].author).username} على QFY`),
});
async function shareOut(text) {
  const url = location.origin + location.pathname;
  if (navigator.share) return navigator.share({ text, url }).catch(() => {});
  try { await navigator.clipboard.writeText(text + ' ' + url); toast('نُسخ الرابط'); } catch { toast(text); }
}
window.addEventListener('pagehide', () => endCall(true));
