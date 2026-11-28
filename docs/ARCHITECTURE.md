# معماری AREF AI HUB

## نمای کلی (Hybrid)

```
Android (Flutter) ─┐
Windows (Flutter) ─┤──▶ Backend (FastAPI) ──▶ PostgreSQL
Local worker ──────┘        │                    Redis (queue)
                            └──▶ Adapters (muse / grok / chatgpt / generic)
```

- **Cloud (US-Texas):** احراز هویت مرکزی، متادیتای حساب‌ها، مدیریت وظیفه،
  همگام‌سازی، پیکربندی، تاریخچه. سرور آمریکا **آی‌پی یا GPS دستگاه محلی را
  تغییر نمی‌دهد**؛ مسیریابی شبکه و موقعیت دستگاه دو ویژگی جداگانه‌اند.
- **Local Windows worker:** فضای کاری مرورگر، پروفایل جدا برای هر حساب،
  پردازش فایل محلی، ارتباط امن با بک‌اند.
- **Android client:** مدیریت از راه دور، انتخاب حساب، ارسال وظیفه، مشاهده
  نشست‌ها، اعلان‌ها، تاریخچه.

## جداسازی حساب‌ها

هر حساب یک `profile_key` یکتا دارد. Worker برای هر `profile_key` یک
Playwright browser context جدا باز می‌کند. کوکی و storage هر حساب جدا
می‌ماند و هیچ حسابی از نشست حساب دیگر استفاده نمی‌کند.

## آداپتورها

هر سرویس یک آداپتور دارد (`adapters/<slug>/`) با `capabilities.json`
که وضعیت واقعی را اعلام می‌کند: `webview_embed`، `official_api`،
`manual_login`، `file_upload`. مقدار پیش‌فرض همه `untested` است تا وقتی
با حساب واقعی تست نشده باشد.
