# دیپلوی AREF AI COUNCIL — راهنمای رایگان قدم‌به‌قدم

> وضعیت: ۲۰۲۶-۱۲-۰۲. بک‌اند FastAPI در همین ریپو است (`backend/app/main.py`،
> ورودی `backend.app.main:app`، پورت ۸۰۰۰). ایمیج داکر ریشه‌ای ریپو
> (`Dockerfile`) همان ایمیج بک‌اند است و همین فایل در Render و Fly.io
> استفاده می‌شود؛ هیچ سکرتی در ایمیج نیست.

## ۰. صداقت هاستینگ — پیش از هر چیز بخوانید

**سرور دستیار هاست دائمی نیست** — این با بررسی واقعی تایید شده است:

- GPU ندارد؛ RAM آزاد حدود ۱۷۸ مگابایت از ۷٫۹ گیگ است؛
- VM مرتب جایگزین می‌شود و سرویس‌ها متوقف می‌شوند؛
- bus کاربری systemd در دسترس نیست؛
- هیچ پورتی listen نمی‌کند و endpoint ورودی عمومی تضمین‌شده‌ای ندارد.

پس در هیچ کد و سندی ادعای «هاست دائمی روی سرور من» نمی‌شود. سه مسیر دیپلوی
اینجا هست و ترتیب اولویت همین است:

| # | مسیر | پایداری | هزینه |
|---|---|---|---|
| ۱ | **Render رایگان** (`render.yaml`) | سرویس وب رایگان؛ بعد از بی‌کاری sleep می‌شود | صفر |
| ۲ | **Fly.io رایگان** (`fly.toml`) | ماشین با بی‌کاری متوقف می‌شود؛ volume پایدار | صفر (داخل سهمیه رایگان) |
| ۳ | **سرور دستیار — best-effort** (`deploy/turkbot-council.service`) | با جایگزینی VM متوقف می‌شود؛ endpoint عمومی ندارد | صفر، ولی تضمینی نیست |

مسیر ۳ فقط برای تست موقت است؛ مسیر اصلی ۱ یا ۲ است. اگر هر سه از کار
افتادند، اپ به حالت Mock برمی‌گردد و هیچ پاسخ واقعی‌ای نمی‌دهد (نه پاسخ
ساختگی به‌جای واقعی).

---

## ۱. چه چیزی از کاربر لازم است

دیپلوی بدون کلیدهای رایگان ممکن نیست. کاربر باید این حساب‌های رایگان
**بدون کارت** را بسازد و کلیدها را فقط برای `.env` سرور بدهد:

| ارائه‌دهنده | کجا حساب بسازد | کلید |
|---|---|---|
| Groq (اصلی) | console.groq.com | `GROQ_API_KEY` |
| Google AI Studio / Gemini | aistudio.google.com | `GEMINI_API_KEY` (نام جایگزین: `GOOGLE_AI_STUDIO_API_KEY`) |
| OpenRouter (`:free`) | openrouter.ai | `OPENROUTER_API_KEY` |
| Cloudflare Workers AI | dash.cloudflare.com | `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` |
| Pollinations | — | کلید نمی‌خواهد (فقط fallback اضطراری) |
| Ollama Cloud | — | **فقط اختیاری و پولی** — `OLLAMA_API_KEY` + `COUNCIL_ENABLE_OLLAMA=true`؛ پیش‌فرض خاموش است و هرگز بدون دستور صریح کاربر روشن نمی‌شود |

**قانون تحویل کلید — بدون استثنا:**

- کلیدها فقط در `.env` سرور (یا داشبورد Render / سکرت Fly) نوشته می‌شوند؛
- **نه در چت، نه در اپ، نه در ریپو، نه در لاگ.**
- مقدار هیچ کلیدی در هیچ پیام، فایل یا لاگی نوشته نمی‌شود؛ فقط نام
  متغیر (مثل `GROQ_API_KEY`) ذکر می‌شود.
- اگر کلیدی لو رفت (در چت/ریپو نوشته شد)، باید در کنسول ارائه‌دهنده
  باطل و دوباره ساخته شود.

### تست دسترسی از ایران با VPN — موقع تحویل

دسترسی به همه ارائه‌دهنده‌ها از ایران باید موقع تحویل با VPN تست شود؛
به‌ویژه **Gemini (Google AI Studio)** که ممکن است از ایران مسدود باشد.
تست یعنی: یک فراخوانی واقعی کوچک به هر ارائه‌دهنده از همان شبکه‌ای که
کاربر استفاده می‌کند، و ثبت pass/fail هر کدام. اگر Gemini از ایران وصل
نشد، زنجیره خودکار به Groq → OpenRouter → Cloudflare می‌رسد و شورا
همچنان کار می‌کند؛ فقط ظرفیت روزانه کمتر می‌شود.

---

## ۲. جدول متغیرهای محیطی

| متغیر | لازم؟ | توضیح |
|---|---|---|
| `GROQ_API_KEY` | بله (اصلی) | کلید Groq؛ ۲۰۰٬۰۰۰ توکن/روز برای هر مدل |
| `GEMINI_API_KEY` (یا `GOOGLE_AI_STUDIO_API_KEY`) | بله | کلید Google AI Studio؛ tier رایگان دائمی، حدها برای هر پروژه متغیر است |
| `OPENROUTER_API_KEY` | بله | کلید OpenRouter؛ فقط مدل‌های `:free`؛ ۵۰ درخواست/روز |
| `CLOUDFLARE_API_TOKEN` | بله | توکن Cloudflare Workers AI؛ ۱۰٬۰۰۰ نورون/روز |
| `CLOUDFLARE_ACCOUNT_ID` | بله | شناسه حساب Cloudflare (نه سکرت، ولی همراه توکن نگه داشته می‌شود) |
| `OLLAMA_API_KEY` | فقط اختیاری پولی | کلید Ollama Cloud؛ فقط وقتی `COUNCIL_ENABLE_OLLAMA=true` است خوانده می‌شود |
| `COUNCIL_ENABLE_OLLAMA` | پیش‌فرض `false` | روشن‌کردن مسیر پولی Ollama؛ هرگز پیش‌فرض `true` نمی‌شود |
| `DATABASE_URL` | اختیاری | اگر نباشد SQLite محلی (`sqlite:///./aref_ai_hub.db`)؛ در production باید PostgreSQL باشد (به `backend/app/config.py` نگاه کنید) |
| `APP_SECRET_KEY` | در production لازم | رشته تصادفی بلند؛ هرگز مقدار پیش‌فرض `change-me...` نماند |
| `SESSION_ENCRYPTION_KEY` | در production لازم | کلید Fernet (base64) برای صندوق نشست‌ها |
| `REDIS_URL` | اختیاری | پیش‌فرض `redis://localhost:6379/0`؛ روی Render/Fly اگر Redis نیست، صف وظایف درون‌حافظه‌ای می‌ماند |
| `APP_ENV` | — | `production` در دیپلوی |
| `CORS_ORIGINS` | — | دامنه‌های مجاز؛ پیش‌فرض localhost است و برای اپ موبایل باید دامنه واقعی دیپلوی اضافه شود |

---

## ۳. مسیر ۱ — Render رایگان (پیشنهاد اصلی)

۱. در [dashboard.render.com](https://dashboard.render.com) حساب بسازید
   (بدون کارت).
۲. **New → Blueprint** و ریپوی `lllhackareflll-glitch/aref-ai-hub` را
   وصل کنید؛ Render فایل `render.yaml` ریشه ریپو را می‌خواند.
۳. وقتی سرویس ساخته شد، در صفحه سرویس → **Environment** این سکرت‌ها را
   وارد کنید (مقدارها فقط همان‌جا؛ در فایل نیستند):
   `APP_SECRET_KEY` ،`SESSION_ENCRYPTION_KEY` ،`GROQ_API_KEY` ،`GEMINI_API_KEY` ،`OPENROUTER_API_KEY` ،`CLOUDFLARE_API_TOKEN` ،`CLOUDFLARE_ACCOUNT_ID`.
   (`DATABASE_URL` را Render خودش از دیتابیس رایگان پر می‌کند.)
۴. **Manual Deploy → Deploy latest commit**؛ بعد از بالا آمدن،
   `https://<نام-سرویس>.onrender.com/health` را باز کنید؛ باید
   `{"status": "ok", ...}` برگردد.
۵. آدرس `https://<نام-سرویس>.onrender.com` را به‌عنوان `COUNCIL_BACKEND_URL`
   در تنظیمات شورا / کانفیگ اپ بدهید.

**محدودیت‌هایی که باید بدانید:**

- سرویس رایگان بعد از ~۱۵ دقیقه بی‌کاری sleep می‌شود؛ اولین درخواست بعد
  از خواب ~۳۰–۶۰ ثانیه طول می‌کشد. برای جلسه شورا یعنی اولین فراخوانی
  ممکن است تایم‌اوت بخورد — Orchestrator باید retry کند، نه اینکه جلسه
  را fail کند.
- دیتابیس رایگان PostgreSQL بعد از **۹۰ روز منقضی** می‌شود؛ پیش از
  انقضا export بگیرید و دیتابیس را دوباره بسازید.

---

## ۴. مسیر ۲ — Fly.io رایگان

۱. [fly.io](https://fly.io) حساب بسازید و `flyctl` را نصب کنید
   (`fly auth login`).
۲. از ریشه ریپو:
   ```sh
   fly launch --no-deploy --name turkbot-council --region fra
   # فایل fly.toml موجود در ریپو استفاده می‌شود؛ اگر launch فایل را
   # بازنویسی کرد، نسخه ریپو را برگردانید.
   fly volumes create council_data --size 1 --region fra
   fly secrets set APP_SECRET_KEY=... SESSION_ENCRYPTION_KEY=... \
     GROQ_API_KEY=... GEMINI_API_KEY=... OPENROUTER_API_KEY=... \
     CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=...
   fly deploy
   ```
۳. تست سلامت: `fly status` و `curl https://turkbot-council.fly.dev/health`
   باید `{"status": "ok", ...}` برگردد.
۴. آدرس `https://turkbot-council.fly.dev` را به‌عنوان `COUNCIL_BACKEND_URL`
   بدهید.

**محدودیت‌هایی که باید بدانید:**

- سهمیه رایگان: تا ۳ ماشین shared-cpu-1x با ۲۵۶ مگابایت RAM + تا ۳
  گیگابایت volume در مجموع. ماشین با بی‌کاری متوقف می‌شود و با درخواست
  دوباره بالا می‌آید (cold start چند ثانیه‌ای).
- دیتابیس SQLite روی volume یک‌گیگابایتی است، نه PostgreSQL مدیریت‌شده؛
  بک‌آپ منظم (`fly ssh console` + کپی `/data/aref_ai_hub.db`) لازم است.
- اگر مصرف از سهمیه رایگان رد شد، Fly صورت‌حساب می‌دهد — داشبورد
  مصرف را پیش از هر جلسه سنگین چک کنید.

---

## ۵. مسیر ۳ — سرور دستیار (فقط best-effort، موقت)

> این مسیر **هاست دائمی نیست** و فقط وقتی استفاده می‌شود که Render و
> Fly در دسترس نباشند. جایگزینی VM آن را متوقف می‌کند و endpoint ورودی
> عمومی تضمین‌شده‌ای ندارد.

۱. روی سرور، وابستگی‌ها را نصب کنید:
   ```sh
   cd ~/workspace/aref-ai-hub
   python3 -m venv .venv && .venv/bin/pip install -r backend/requirements.txt
   ```
۲. فایل `.env.council` را در ریشه ریپو بسازید (فقط روی سرور؛ هرگز
   کامیت نمی‌شود) با همه متغیرهای جدول §۲ — مقدارها فقط همان‌جا.
۳. unit را نصب و فعال کنید:
   ```sh
   sudo cp deploy/turkbot-council.service /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now turkbot-council.service
   sudo systemctl status turkbot-council.service
   curl http://127.0.0.1:8000/health
   ```
   اگر `ExecStart` به python سیستمی اشاره می‌کند و وابستگی‌ها در venv
   است، مسیر را به `/home/hatch/workspace/aref-ai-hub/.venv/bin/python`
   تغییر دهید.
۴. چون سرویس فقط روی `127.0.0.1` گوش می‌دهد، دسترسی از بیرون (اپ روی
   گوشی) بدون تانل/پروکسی جدا ممکن نیست؛ این فایل تانل نمی‌سازد.

اگر `systemctl` با خطای «bus کاربری در دسترس نیست» یا «System has not
been booted with systemd» مواجه شد، یعنی همین سرور systemd ندارد و این
مسیر روی این VM اصلاً قابل اجرا نیست — سراغ Render یا Fly بروید و این
شکست را به‌عنوان «مسیر ۳ روی این VM اجرا نشد» گزارش کنید، نه اینکه
دور بزنید.

---

## ۶. راستی‌آزمایی بعد از دیپلوی (هر مسیر)

| # | چک | pass یعنی |
|---|---|---|
| ۱ | `GET /health` | `{"status": "ok", ...}` و `config_problems: []` |
| ۲ | یک فراخوانی تست به Groq از طریق بک‌اند | پاسخ ۲۰۰ با متن غیرخالی |
| ۳ | یک فراخوانی تست به Gemini از طریق بک‌اند (با VPN از ایران) | پاسخ ۲۰۰، یا fail ثبت‌شده با دلیل |
| ۴ | قطع Groq (کلید موقت اشتباه) و فراخوانی دوباره | failover به Gemini/OpenRouter و پاسخ ۲۰۰ |
| ۵ | `GET /health` بعد از ۳۰ دقیقه بی‌کاری | سرویس بیدار می‌شود (cold start قابل قبول است، خطا نیست) |

تست ۲ تا ۴ بدون کلید واقعی ممکن نیست؛ اگر کلیدها هنوز نرسیده‌اند،
وضعیت «untested — در انتظار کلید» اعلام می‌شود، نه pass جعلی.

---

## ۷. عیب‌یابی سریع

| علامت | علت محتمل | کار |
|---|---|---|
| `/health` می‌گوید `degraded` و `SESSION_ENCRYPTION_KEY is required` | سکرت production تنظیم نشده | سکرت را در داشبورد Render / `fly secrets` بگذارید |
| `/health` می‌گوید `PostgreSQL is required` | `DATABASE_URL` هنوز SQLite است | روی Render دیتابیس Blueprint را چک کنید؛ روی Fly این هشدار برای SQLite روی volume قابل چشم‌پوشی است ولی در لاگ ثبت شود |
| اولین درخواست بعد از خواب تایم‌اوت می‌خورد | cold start سرویس رایگان | retry با backoff؛ جلسه را fail نکنید |
| ۴۲۹ از Groq | سقف ۲۰۰٬۰۰۰ توکن/روز آن مدل تمام شد | failover خودکار به مدل بعدی Groq، بعد Gemini |
| ۴۰۲ از OpenRouter | اعتبار `:free` تمام شد | failover به Cloudflare، بعد Pollinations |
| سرویس best-effort روی سرور دستیار بالا نمی‌آید | VM جایگزین شده یا systemd نیست | مسیر ۱ یا ۲؛ این شکست را گزارش کنید |
