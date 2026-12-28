/* الكاميرا ومحرر النشر: الأبعاد تلقائية، تحريك وتكبير باللمس، نصوص وملصقات */
const STICKERS = ['❤️','🔥','😂','😍','🥰','😎','😢','😮','👏','🙏','💯','✨','🎉','🌹','☕','📍','⭐','💙','👑','🎂','🌙','☀️','⚽','🎵'];
const PRESETS = { 'أصلي': [100,100,100,0], 'أزرق QFY': [102,108,115,-25], 'دافئ': [104,102,110,25], 'ساطع': [115,105,112,0], 'سينما': [92,125,80,8], 'أبيض وأسود': [105,115,0,0], 'قديم': [105,90,55,35] };
const COLORS = ['#ffffff','#000000','#35c8ff','#0a5bff','#ff3b5c','#ffd23f','#35d07f'];
const videoLook = a => `brightness(${a[0]}%) contrast(${a[1]}%) saturate(${a[2]}%) sepia(${Math.max(0, a[3])}%)`;
const clamp = (v, a, b) => Math.min(b, Math.max(a, +v || 0));
const overlaySpan = (o, i) => `<span class="ov" ${i === undefined ? '' : `data-ov="${i}"`} style="left:${clamp(o.x,0,1)*100}%;top:${clamp(o.y,0,1)*100}%;font-size:${clamp(o.s,.03,.6)*100}cqw;color:${/^#[0-9a-f]{6}$/i.test(o.c) ? o.c : '#ffffff'}">${esc(o.v)}</span>`;
let ed = null, cam = null;

/* ---------- الكاميرا ---------- */
function createMenu() { openCamera('post'); }
async function openCamera(mode, facing = 'environment') {
  stopCamera(); close();
  cam = { mode, facing, rec: null };
  layer.innerHTML = `<div class="camera"><video autoplay muted playsinline ${facing === 'user' ? 'class="mirror"' : ''}></video>
    <div class="cam-top">${btn('closeCam', 'x', 'إغلاق')}<span class="grow" id="camInfo"></span>${btn('flip', 'flip', 'تبديل الكاميرا')}</div>
    <div class="cam-bottom">
      <div class="cam-modes">${[['story','قصة'],['post','منشور'],['reel','مقطع']].map(([k,l]) => `<button data-act="camMode" data-id="${k}" class="${mode === k ? 'on' : ''}">${l}</button>`).join('')}</div>
      <div class="cam-row"><button class="gallery" data-act="gallery">${icon('image')}<small>المعرض</small></button>
      <button class="shutter ${mode === 'reel' ? 'video' : ''}" data-act="shutter" aria-label="التقاط"></button>
      <button class="gallery" data-act="recordToggle">${icon('reel')}<small>${mode === 'reel' ? 'صورة' : 'فيديو'}</small></button></div></div></div>`;
  cam.photoMode = mode !== 'reel';
  const mine = cam;
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: facing, width: { ideal: 1920 }, height: { ideal: 1080 } }, audio: true });
    if (cam !== mine) return stream.getTracks().forEach(t => t.stop());
    cam.stream = stream; $('.camera video').srcObject = stream;
  } catch { if (cam === mine) $('#camInfo').textContent = 'لم يُسمح بالكاميرا. استخدم المعرض'; }
}
function stopCamera() {
  if (!cam) return;
  clearInterval(cam.timer);
  if (cam.rec?.state === 'recording') { cam.rec.onstop = null; cam.rec.stop(); }
  cam.stream?.getTracks().forEach(t => t.stop()); cam = null;
}
function shutter() {
  if (!cam?.stream) return gallery();
  const v = $('.camera video'), mode = cam.mode;
  if (cam.photoMode) {
    const c = document.createElement('canvas'); c.width = v.videoWidth; c.height = v.videoHeight;
    const x = c.getContext('2d'); if (cam.facing === 'user') { x.translate(c.width, 0); x.scale(-1, 1); }
    x.drawImage(v, 0, 0);
    return c.toBlob(b => { stopCamera(); startEditor(mode, b); }, 'image/jpeg', .92);
  }
  if (cam.rec?.state === 'recording') return cam.rec.stop();
  const type = ['video/mp4', 'video/webm'].find(t => MediaRecorder.isTypeSupported(t));
  const chunks = []; let sec = 0;
  cam.rec = new MediaRecorder(cam.stream, { mimeType: type, videoBitsPerSecond: 2500000 });
  cam.rec.ondataavailable = e => chunks.push(e.data);
  cam.rec.onstop = () => { const blob = new Blob(chunks, { type }); stopCamera(); startEditor(mode === 'post' ? 'reel' : mode, blob); };
  cam.rec.start(); $('.shutter').classList.add('recording');
  cam.timer = setInterval(() => { $('#camInfo').textContent = `● ${++sec} / 60`; if (sec >= 60) cam.rec.stop(); }, 1000);
}
function gallery() {
  const mode = cam?.mode || 'post', i = document.createElement('input');
  i.type = 'file'; i.accept = mode === 'reel' ? 'video/*' : 'image/*,video/*';
  i.onchange = () => { if (i.files[0]) { stopCamera(); startEditor(mode, i.files[0]); } };
  i.click();
}

/* ---------- المحرر ---------- */
async function startEditor(kind, file) {
  const video = file.type.startsWith('video');
  if (file.size > 50 * 1048576) { close(); return toast('الملف أكبر من 50 ميغابايت'); }
  const url = URL.createObjectURL(file), el = document.createElement(video ? 'video' : 'img');
  el.preload = 'metadata'; el.src = url;
  const ok = await new Promise(res => { el[video ? 'onloadedmetadata' : 'onload'] = () => res(true); el.onerror = () => res(false); });
  if (!ok) { close(); return toast('تعذر فتح هذا الملف. جرّب JPG أو MP4'); }
  if (video && kind !== 'story' && el.duration !== Infinity && el.duration > 61) { close(); return toast('المقطع أطول من 60 ثانية'); }
  const nw = video ? el.videoWidth : el.naturalWidth, nh = video ? el.videoHeight : el.naturalHeight;
  const natural = (nw / nh) || 1;
  // الأبعاد التلقائية: القصة والمقطع العمودي 9:16، والمنشور بين 4:5 و 1.91:1
  const auto = kind === 'story' ? 9 / 16 : video && natural < .75 ? 9 / 16 : clamp(natural, .8, 1.91);
  ed = { kind: kind === 'post' && video ? 'reel' : kind, file, url, video, el, natural, auto, ratio: auto, fit: kind === 'story' && natural > .7 ? 'contain' : 'cover',
    zoom: 1, x: 0, y: 0, rot: 0, step: 1, panel: 'filter', preset: 'أصلي', adj: [...PRESETS['أصلي']], overlays: [], sel: -1, caption: '', location: '', comments_off: false };
  drawEditor();
}
// المعالجة على البكسلات حتى تعمل الفلاتر على آيفون أيضاً
function paint(canvas, max, withOverlays) {
  const img = ed.el, turned = ed.rot % 180 !== 0;
  const iw = turned ? img.naturalHeight : img.naturalWidth, ih = turned ? img.naturalWidth : img.naturalHeight;
  const w = Math.round(ed.ratio >= 1 ? max : max * ed.ratio), h = Math.round(ed.ratio >= 1 ? max / ed.ratio : max);
  canvas.width = w; canvas.height = h;
  const c = canvas.getContext('2d', { willReadFrequently: true });
  c.fillStyle = '#050f2e'; c.fillRect(0, 0, w, h);
  const s = (ed.fit === 'cover' ? Math.max : Math.min)(w / iw, h / ih) * ed.zoom, sw = iw * s, sh = ih * s;
  c.translate(w / 2 + ed.x / 100 * Math.abs(sw - w) / 2, h / 2 + ed.y / 100 * Math.abs(sh - h) / 2);
  c.rotate(ed.rot * Math.PI / 180);
  c.drawImage(img, -img.naturalWidth * s / 2, -img.naturalHeight * s / 2, img.naturalWidth * s, img.naturalHeight * s);
  c.setTransform(1, 0, 0, 1, 0, 0);
  const [br, co, sa, warm] = ed.adj;
  if (br !== 100 || co !== 100 || sa !== 100 || warm) {
    const d = c.getImageData(0, 0, w, h), p = d.data, b = br / 100, k = co / 100, t = sa / 100;
    for (let i = 0; i < p.length; i += 4) {
      const r = (p[i] * b - 128) * k + 128, g = (p[i + 1] * b - 128) * k + 128, bl = (p[i + 2] * b - 128) * k + 128;
      const l = .299 * r + .587 * g + .114 * bl;
      p[i] = l + (r - l) * t + warm; p[i + 1] = l + (g - l) * t; p[i + 2] = l + (bl - l) * t - warm;
    }
    c.putImageData(d, 0, 0);
  }
  if (withOverlays) for (const o of ed.overlays) {
    c.direction = 'rtl'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = o.c; c.shadowColor = '#000a'; c.shadowBlur = w / 80;
    c.font = `600 ${o.s * w}px "IBM Plex Sans Arabic",sans-serif`;
    c.fillText(o.v, o.x * w, o.y * h);
  }
}
const videoStyle = () => `filter:${videoLook(ed.adj)};object-fit:${ed.fit};object-position:${50 - ed.x / 2}% ${50 - ed.y / 2}%;transform:scale(${ed.zoom})`;
function refreshStage() {
  const frame = $('#frame'); if (!frame) return;
  frame.style.setProperty('--r', ed.ratio);
  if (ed.video) $('video', frame).style.cssText = videoStyle(); else paint($('canvas', frame), 720, false);
  frame.querySelectorAll('.ov').forEach(e => e.remove());
  frame.insertAdjacentHTML('beforeend', ed.overlays.map(overlaySpan).join(''));
  if (ed.sel >= 0) $(`[data-ov="${ed.sel}"]`, frame)?.classList.add('sel');
}
const chip = (act, id, label, on) => `<button data-act="${act}" data-id="${id}" class="${on ? 'on' : ''}">${label}</button>`;
const slider = (k, label, min, max, val) => `<label class="f">${label}<input type="range" data-edit="${k}" min="${min}" max="${max}" step="any" value="${val}"></label>`;
function drawEditor() {
  const names = { post: 'منشور', story: 'قصة', reel: 'مقطع' };
  const stage = `<div class="stage"><div class="frame edit" id="frame" style="--r:${ed.ratio};--h:52dvh">${ed.video ? `<video src="${ed.url}" autoplay muted loop playsinline></video>` : '<canvas></canvas>'}</div></div>`;
  let body;
  if (ed.step === 2) body = `<label class="f">الوصف والهاشتاكات والإشارات<textarea class="field" data-edit="caption" rows="3" maxlength="2200" placeholder="اكتب وصفاً #هاشتاك @اسم">${esc(ed.caption)}</textarea></label>
    ${ed.kind === 'story' ? '' : `<label class="f">الموقع<input class="field" data-edit="location" maxlength="60" value="${esc(ed.location)}"></label><label class="row"><input type="checkbox" data-edit="comments_off" ${ed.comments_off ? 'checked' : ''}>إيقاف التعليقات</label>`}
    <div class="row"><button class="btn alt grow" data-act="edStep" data-id="1">رجوع للتعديل</button><button class="btn grow" data-act="publish">نشر ${names[ed.kind]}</button></div>`;
  else {
    const panels = {
      filter: `<div class="chips">${Object.keys(PRESETS).map(n => chip('preset', n, n, ed.preset === n)).join('')}</div>${slider(0,'السطوع',60,140,ed.adj[0])}${slider(1,'التباين',60,150,ed.adj[1])}${slider(2,'التشبّع',0,180,ed.adj[2])}`,
      size: `<div class="chips">${[[ed.auto,'تلقائي'],[1,'1:1'],[.8,'4:5'],[16/9,'16:9'],[9/16,'9:16']].map(([v,l]) => chip('ratio', v, l, Math.abs(ed.ratio - v) < .001)).join('')}</div>
        <div class="chips">${chip('fit','cover','ملء الإطار',ed.fit==='cover')}${chip('fit','contain','إظهار كامل',ed.fit==='contain')}${ed.video ? '' : chip('rotate','','تدوير')}</div>
        ${slider('zoom','تكبير',1,3,ed.zoom)}<p class="mute">اسحب الصورة لتحريكها، وكبّرها بإصبعين</p>`,
      text: `<form class="row" data-form="addText"><input class="field grow" name="v" maxlength="80" placeholder="اكتب نصاً" required aria-label="النص"><button class="btn">إضافة</button></form>`,
      sticker: `<div class="emojis">${STICKERS.map(e => `<button data-act="addSticker" data-id="${e}">${e}</button>`).join('')}</div>`,
    };
    const o = ed.overlays[ed.sel];
    body = `<div class="chips">${[['filter','فلاتر'],['size','الأبعاد'],['text','نص'],['sticker','ملصقات']].map(([k,l]) => chip('panel', k, l, ed.panel === k)).join('')}</div>${panels[ed.panel]}
      ${o ? `<div class="chips">${COLORS.map(c => `<button class="swatch" style="background:${c}" data-act="ovColor" data-id="${c}" aria-label="لون"></button>`).join('')}<button data-act="ovDelete">حذف العنصر</button></div>${slider('ovSize','حجم العنصر',.04,.4,o.s)}` : ''}
      <button class="btn" data-act="edStep" data-id="2">التالي: المعاينة</button>`;
  }
  layer.innerHTML = `<div class="full"><div><header class="top"><h1>${ed.step === 1 ? 'تعديل' : 'معاينة'} ${names[ed.kind]}</h1>${btn('close','x','إلغاء')}</header>${stage}<div class="pad stack">${body}</div></div></div>`;
  refreshStage();
  dragStage($('#frame'));
}
let paintQueued = false;
const queueStage = () => { if (paintQueued) return; paintQueued = true; requestAnimationFrame(() => { paintQueued = false; if (ed) refreshStage(); }); };
// سحب العناصر والصورة، والتكبير بإصبعين
function dragStage(frame) {
  if (ed.step !== 1) return;
  const points = new Map(); let target = -1, start;
  frame.onpointerdown = e => {
    e.preventDefault(); frame.setPointerCapture(e.pointerId); points.set(e.pointerId, e);
    const ov = e.target.closest('[data-ov]'); target = ov ? +ov.dataset.ov : -1;
    if (ov) { ed.sel = target; frame.querySelectorAll('.ov').forEach(x => x.classList.toggle('sel', x === ov)); }
    start = { x: e.clientX, y: e.clientY, ox: target >= 0 ? ed.overlays[target].x : ed.x, oy: target >= 0 ? ed.overlays[target].y : ed.y };
  };
  frame.onpointermove = e => {
    if (!points.has(e.pointerId)) return;
    const before = [...points.values()]; points.set(e.pointerId, e);
    const after = [...points.values()], box = frame.getBoundingClientRect();
    if (after.length === 2) {
      const d = a => Math.hypot(a[0].clientX - a[1].clientX, a[0].clientY - a[1].clientY), k = d(after) / (d(before) || 1);
      if (target >= 0) ed.overlays[target].s = clamp(ed.overlays[target].s * k, .04, .4); else ed.zoom = clamp(ed.zoom * k, 1, 3);
    } else if (target >= 0) {
      ed.overlays[target].x = clamp(start.ox + (e.clientX - start.x) / box.width, 0, 1);
      ed.overlays[target].y = clamp(start.oy + (e.clientY - start.y) / box.height, 0, 1);
    } else {
      ed.x = clamp(start.ox + (e.clientX - start.x) / box.width * 200, -100, 100);
      ed.y = clamp(start.oy + (e.clientY - start.y) / box.height * 200, -100, 100);
    }
    queueStage();
  };
  frame.onpointerup = frame.onpointercancel = e => { points.delete(e.pointerId); if (!points.size && target >= 0) drawEditor(); };
}
function addOverlay(v, s) {
  if (ed.overlays.length >= 15) return toast('وصلت للحد الأقصى من العناصر');
  ed.overlays.push({ v: v.slice(0, 80), x: .5, y: .5, s, c: '#ffffff' }); ed.sel = ed.overlays.length - 1; drawEditor();
}
async function publish() {
  let blob = ed.file;
  if (!ed.video) { const c = document.createElement('canvas'); paint(c, 1350, true); blob = await new Promise(r => c.toBlob(r, 'image/jpeg', .86)); }
  const id = uid(), type = blob.type.split(';')[0], ext = ed.video ? ({ 'video/webm': 'webm', 'video/quicktime': 'mov' }[type] || 'mp4') : 'jpg';
  const path = `${me.id}/${id}.${ext}`;
  await db.upload('media', path, blob);
  try {
    await db.insert('posts', { id, author: me.id, kind: ed.kind, media_path: path, media_type: ed.video ? 'video' : 'image', caption: ed.caption.trim(), location: ed.location.trim(), look: ed.video ? videoLook(ed.adj) : '', tags: tagsOf(ed.caption), comments_off: ed.comments_off,
      overlays: ed.video ? ed.overlays : [], frame: ed.video ? { r: ed.ratio, fit: ed.fit, x: ed.x, y: ed.y, z: ed.zoom } : { r: ed.ratio } });
  } catch (e) { await db.removeFiles('media', [path]).catch(() => {}); throw e; }
  ed = null; close(); toast('تم النشر'); stack = []; view = { name: 'home' }; render();
}
Object.assign(actions, {
  create: () => openCamera('post'), camera: id => openCamera(id), closeCam: () => close(), flip: () => openCamera(cam.mode, cam.facing === 'user' ? 'environment' : 'user'),
  camMode: id => openCamera(id, cam.facing), shutter, gallery,
  recordToggle: (_, el) => { if (cam.rec?.state === 'recording') return; cam.photoMode = !cam.photoMode; $('.shutter').classList.toggle('video', !cam.photoMode); $('small', el).textContent = cam.photoMode ? 'فيديو' : 'صورة'; },
  preset: n => { ed.preset = n; ed.adj = [...PRESETS[n]]; drawEditor(); },
  panel: id => { ed.panel = id; drawEditor(); },
  ratio: v => { ed.ratio = +v; drawEditor(); },
  fit: v => { ed.fit = v; ed.x = ed.y = 0; drawEditor(); },
  rotate: () => { ed.rot = (ed.rot + 90) % 360; drawEditor(); },
  addSticker: v => addOverlay(v, .16),
  ovColor: c => { ed.overlays[ed.sel].c = c; refreshStage(); },
  ovDelete: () => { ed.overlays.splice(ed.sel, 1); ed.sel = -1; drawEditor(); },
  edStep: n => { ed.step = +n; ed.sel = -1; drawEditor(); },
  publish: async (_, el) => { el.disabled = true; el.textContent = 'جارٍ النشر…'; try { await publish(); } catch (e) { el.disabled = false; el.textContent = 'إعادة المحاولة'; throw e; } },
});
forms.addText = d => { if (d.v.trim()) addOverlay(d.v.trim(), .09); };
document.addEventListener('input', e => {
  const t = e.target, k = t.dataset.edit;
  if (k === undefined || !ed) return;
  if (/^\d$/.test(k)) ed.adj[k] = +t.value;
  else if (k === 'ovSize') ed.overlays[ed.sel].s = +t.value;
  else ed[k] = t.type === 'checkbox' ? t.checked : t.type === 'range' ? +t.value : t.value;
  if (!['caption', 'location', 'comments_off'].includes(k)) queueStage();
});
