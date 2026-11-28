// AREF AI HUB — frontend demo logic. Accounts are metadata only, kept in
// localStorage on this device. No passwords, no fake history, no real login:
// the workspace iframe loads the REAL provider website for manual login.
const PROVIDER_URLS = {
  muse: 'https://www.meta.ai/',
  grok: 'https://grok.com/',
  chatgpt: 'https://chatgpt.com/',
  generic: ''
};
const TITLES = {
  dashboard: 'مرکز فرماندهی', muse: 'حساب‌های Muse', grok: 'حساب‌های Grok',
  chatgpt: 'حساب‌های ChatGPT', other: 'سایر ایجنت‌ها', workspaces: 'فضاهای کاری فعال',
  history: 'تاریخچه وظایف', files: 'دانلودها و فایل‌ها',
  settings: 'تنظیمات', security: 'امنیت و نشست‌ها'
};
let accounts = [];
try { accounts = JSON.parse(localStorage.getItem('aref-accounts') || '[]'); } catch { accounts = []; }

const list = document.getElementById('accountList');
const frame = document.getElementById('workspaceFrame');
const fallback = document.getElementById('workspaceFallback');
const fallbackLink = document.getElementById('fallbackLink');

function render() {
  document.getElementById('statAccounts').textContent = accounts.length;
  list.innerHTML = accounts.length
    ? ''
    : '<p class="empty">هنوز حسابی اضافه نشده است.</p>';
  accounts.forEach((a, i) => {
    const b = document.createElement('button');
    b.className = 'account';
    b.innerHTML = `<b>${a.name}</b><small>${a.provider} • نیاز به ورود • US-TX</small>`;
    b.onclick = () => openWorkspace(a);
    list.appendChild(b);
  });
  localStorage.setItem('aref-accounts', JSON.stringify(accounts));
}

function openWorkspace(a) {
  const url = PROVIDER_URLS[a.provider] || '';
  if (!url) { fallback.classList.remove('hidden'); fallbackLink.href = '#'; return; }
  fallback.classList.add('hidden');
  frame.src = url;
  fallbackLink.href = url;
  // If the provider blocks framing, the iframe stays blank; the fallback link
  // lets the user open the real site in the system browser.
  setTimeout(() => {
    try {
      if (frame.contentDocument && frame.contentDocument.body &&
          frame.contentDocument.body.innerHTML.trim() === '') {
        fallback.classList.remove('hidden');
      }
    } catch { /* cross-origin: cannot inspect, which is expected */ }
  }, 4000);
}

document.getElementById('addForm').addEventListener('submit', (e) => {
  e.preventDefault();
  const provider = document.getElementById('provider').value;
  const name = document.getElementById('accName').value.trim();
  if (!name) return;
  accounts.push({ provider, name, created: Date.now() });
  document.getElementById('accName').value = '';
  render();
});

document.querySelectorAll('#menu button').forEach((b) => {
  b.addEventListener('click', () => {
    document.querySelectorAll('#menu button').forEach((x) => x.classList.remove('active'));
    b.classList.add('active');
    document.getElementById('viewTitle').textContent = TITLES[b.dataset.view] || 'مرکز فرماندهی';
  });
});
document.getElementById('guideBtn').onclick = () =>
  document.getElementById('guide').classList.toggle('hidden');
document.getElementById('guideClose').onclick = () =>
  document.getElementById('guide').classList.add('hidden');
render();
