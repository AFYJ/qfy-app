/* تثبيت QFY كتطبيق */
if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(console.error);
let installPrompt = null;
const installed = () => matchMedia('(display-mode: standalone)').matches || navigator.standalone;
const installButton = cls => installed() ? '' : `<button class="${cls}" data-act="install">📲 تثبيت تطبيق QFY</button>`;
window.addEventListener('beforeinstallprompt', e => { e.preventDefault(); installPrompt = e; });
window.addEventListener('appinstalled', () => { installPrompt = null; toast('ثُبّت QFY'); });
actions.install = async () => {
  if (installPrompt) { installPrompt.prompt(); await installPrompt.userChoice; installPrompt = null; return; }
  sheet(`<h2>تثبيت QFY</h2><p><b>أندرويد (Chrome):</b> قائمة ⋮ ثم "إضافة إلى الشاشة الرئيسية" ثم "تثبيت".</p><p><b>آيفون (Safari):</b> زر المشاركة ثم "إضافة إلى الشاشة الرئيسية".</p><button class="btn alt" data-act="close">حسناً</button>`);
};
const authNoInstall = authScreen;
authScreen = mode => { authNoInstall(mode); $('.auth').insertAdjacentHTML('beforeend', installButton('link')); };
const settingsNoInstall = screens.settings;
screens.settings = async () => (await settingsNoInstall()) + installButton('item');
