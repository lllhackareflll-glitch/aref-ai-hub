# AREF AI HUB — مرکز چندحسابه هوش مصنوعی

> **فارسی / Persian first.** English summary below.

**AREF AI HUB** یک فضای کاری چندحسابه برای سرویس‌های هوش مصنوعی است.
اولویت اول: **Muse Meta**، بعد Grok و ChatGPT، با معماری قابل‌توسعه برای
سرویس‌های دیگر.

هر حساب، فضای کاری مستقل خودش را دارد: نشست مرورگر جدا، کوکی و حافظه جدا،
مکالمات جدا و تنظیمات جدا. هیچ حسابی به‌اشتباه از نشست حساب دیگر استفاده نمی‌کند.

## نکته صادقانه و مهم

- **Muse Meta هیچ API عمومی برای ورود چندحسابه یا اجرای وظیفه از راه دور ندارد.**
- فضای کاری واقعی یعنی **وب‌سایت واقعی سرویس داخل WebView**، نه چت‌بات ساده.
- اگر سرویس دسترسی WebView را مسدود کند، برنامه به **مرورگر سیستمی** برمی‌گردد
  (fallback). جزئیات کامل در [`docs/PROVIDER_COMPATIBILITY.md`](docs/PROVIDER_COMPATIBILITY.md).
- هیچ رمز عبوری به‌صورت متن ساده ذخیره نمی‌شود. نشست‌ها رمزنگاری‌شده‌اند
  و هرگز در گیت‌هاب قرار نمی‌گیرند.
- این مخزن **نمونه حساب واقعی، تاریخچه مکالمه جعلی یا نتیجه تست جعلی ندارد.**
  گزارش واقعی تست در [`TEST_REPORT.md`](TEST_REPORT.md) است.

## ساختار پروژه

```
AREF-AI-HUB/
  android/        # Flutter — Android (APK)
  windows/        # Windows — Flutter Desktop + Inno Setup installer
  backend/        # Python + FastAPI + PostgreSQL + Redis
  workers/        # Redis task worker
  adapters/       # muse/ grok/ chatgpt/ generic/ (capability checks)
  frontend/       # Mission Control وب استاتیک — منوی کامل فارسی + راهنما
  deployment/     # Docker
  docs/           # معماری، امنیت، نصب، راهنما، سازگاری سرویس‌ها
  tests/
  .github/workflows/  # Android APK + Windows EXE + Backend CI
```

## راه‌اندازی سریع (Backend)

```bash
cp .env.example .env
# کلید رمزنگاری نشست را تولید کنید:
python3 -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
docker compose up --build
# یا بدون داکر:
cd backend && pip install -r requirements.txt
uvicorn app.main:app --reload
```

API docs: `http://localhost:8000/docs` — Health: `GET /health`

## راهنمای کاربر (فارسی)

راهنمای کامل در [`docs/GUIDE.md`](docs/GUIDE.md) و داخل برنامه (دکمه «راهنما»)
آمده است. منوی اصلی کاملاً فارسی و راست‌به‌چپ است.

## English summary

AREF AI HUB is a multi-account AI workspace hub. Muse Meta first, then
Grok and ChatGPT, via an extensible provider-adapter architecture. Each
account gets an isolated browser session/profile, its own workspace and
task queue. The real provider website is embedded via WebView where
permitted, with a system-browser fallback where blocked. No plaintext
passwords, no secrets in Git. See `docs/PROVIDER_COMPATIBILITY.md` and
`TEST_REPORT.md` for honest, tested limits.
