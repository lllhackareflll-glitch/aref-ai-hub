# معماری AREF AI COUNCIL — سند فاز ۱ (بررسی و طراحی)

> وضعیت: **فقط بررسی و طراحی.** هیچ کدی در این فاز نوشته نشده و هیچ فایلی جز همین سند تغییر نکرده است.
> مبنا: سورس محلی `~/workspace/aref-ai-hub` + ریپوی واقعی `lllhackareflll-glitch/aref-ai-hub`، شاخه `main`، HEAD تاییدشده **`0adaea0`** (بررسی‌شده با GitHub CLI در ۲۰۲۶-۱۲-۰۲؛ کامیت «Fix: free plan is a wall-clock window…»).
> تطابق محلی/ریپو: فایل `android/lib/models/account.dart` محلی با نسخه ریپو بایت‌به‌بایت یکسان است (md5 یکسان: `5fd804956519d8ab71cc3c4df279b4de`). بقیه فایل‌ها از روی سورس محلی خوانده شده‌اند که با همین HEAD هم‌خوان است.
> قرارداد API متا در ۲۰۲۶-۱۲-۰۲ با مستندات عمومی `dev.meta.ai` راستی‌آزمایی شد (پاسخ‌ها/Responses و Chat Completions).

---

## ۱. نمای کلی سیستم فعلی (زمینه‌ای که شورا روی آن می‌نشیند)

اپ **TurkBot** (نام نمایشی AREF AI HUB) یک اپ Flutter تک‌کدبیس برای اندروید و ویندوز است:

- **ورودی:** `android/lib/main.dart` → `main()` → `ArefAiHubApp` → `_RootGate` → `MessengerScreen` یا `LicenseScreen`.
- **مدل کاری:** حساب‌ها فضای کاری وب‌سایت واقعی هر سرویس‌اند (WebView با پروفایل جدا برای هر حساب)؛ اپ هیچ API استنتاجی را امروز صدا نمی‌زند و هیچ پاسخی تولید نمی‌کند. **شورا اولین جایی است که اپ مستقیم با یک API مدل حرف می‌زند** — این یک تغییر معماری واقعی است، نه یک صفحه جدید.
- **مدیریت state:** هیچ `provider` / `riverpod` / `bloc`ای نیست؛ همه‌چیز `setState` + سرویس‌های static/instance روی `FlutterSecureStorage` است. شورا هم باید همین الگو را دنبال کند (بدون وابستگی جدید).
- **ذخیره‌سازی:** هیچ سرویس ذخیره عمومی/مشترک نیست. **هر سرویس نمونه `FlutterSecureStorage` خودش و کلیدهای خودش را دارد** (جدول کامل در §۴).
- **تم و زبان:** فارسی RTL، تم تاریک (`scaffoldBackgroundColor: 0xFF05070F`، سطح `0xFF0E1526`، طلایی `0xFFD4AF37`) — تعریف‌شده در `main.dart` و `screens/purple_style.dart`. دکمه‌ها بالا یا پایین صفحه، نه وسط؛ هیچ دکمه نمایشی بدون عملکرد.

### ۱.۱ ساختار `android/lib/`

```
android/lib/
├── main.dart                  # نقطه شروع، RootGate (۵۱۱ خط)
├── models/
│   ├── account.dart           # AgentAccount (۳۴۰ خط)
│   └── conference.dart        # ConferenceRoom + DiscussionTurn — کنفرانس محلی (Mission Control)
├── screens/                   # ۲۶ فایل
│   ├── messenger_screen.dart  # داشبورد/سایدبار مسنجر (۲۹۶۵ خط) — ورودی اصلی شورا اینجاست
│   ├── conference_screen.dart # کنفرانس محلی (۲۴۵۱ خط) — دست نخورده می‌ماند
│   ├── settings_screen.dart   # تنظیمات ۱۲ بخشه (۲۶۲۱ خط)
│   ├── license_screen.dart    # (۶۴۶ خط) — onActivated اجباری
│   ├── notifications_screen.dart  # مرکز اعلان (۳۴۳ خط)
│   ├── agent_chat_screen.dart # چت تک‌ایجنت
│   └── ... (account_dialogs, apps, departments, devices, extensions,
│       geo_settings, guide, model_picker, profile, team_map, ...)
├── services/                  # ۲۷ فایل
│   ├── api_client.dart        # حساب‌ها + کنفرانس‌های محلی (SecureStorage + بک‌اند اختیاری)
│   ├── notification_service.dart
│   ├── remote_config_service.dart
│   ├── license_service.dart / trial_service.dart
│   ├── settings_service.dart / department_service.dart
│   ├── thread_service.dart    # رشته‌های چت محلی
│   ├── vault_service.dart     # صندوق کلیدها (VaultStore)
│   ├── workspace_capture_service.dart
│   └── ... (activity, brief, browser_choice/launcher, computer_assistant,
│       extension, geo_spoof, import_export, profile_browser, provider_urls,
│       proxy, reminder, safe_decode, safe_io, vpn_guard)
└── widgets/                   # خالی است
```

### ۱.۲ `android/pubspec.yaml` — وابستگی‌های مرتبط

| وابستگی | نسخه | نقش برای شورا |
|---|---|---|
| `http` | `^1.2.2` | **موجود** — فراخوانی Meta Model API با همین انجام می‌شود؛ وابستگی جدید لازم نیست |
| `flutter_secure_storage` | `^9.2.2` | **موجود** — کلید API و داده شورا |
| `webview_all` | `1.5.2` | پروفایل مرورگر جدا برای هر حساب (شورا به آن دست نمی‌زند) |
| `file_picker` | `^8.1.0` | **موجود** — انتخاب عکس پروفایل (بدون `image_picker`؛ لازم هم نیست) |
| `open_filex` | `^4.0.0` | باز کردن فایل با برنامه پیش‌فرض |
| `path_provider` | `^2.1.0` | مسیر documents برای کپی عکس پروفایل |
| `flutter_test` + `flutter_lints` | dev | تست‌ها (وضعیت در §۲) |

**نتیجه:** برای فاز ۲ هیچ وابستگی جدیدی لازم نیست. `http`، `flutter_secure_storage`، `file_picker` و `path_provider` هر چهارتا از قبل در `pubspec.yaml` هستند.

### ۱.۳ تست‌ها — `android/test/`

فقط **۲ فایل، ۲۴۲ خط، تست واحد خالص با `flutter_test`**؛ هیچ widget test و هیچ integration testای نیست:

- `profile_test.dart` (۱۱۲ خط): `profileName` (نام پروفایل WebView پایدار و معتبر ۱ تا ۶۴ کاراکتری)، `resolveExternalBrowser`.
- `lenient_and_defaults_test.dart` (۱۳۰ خط): دیکد lenient مدل‌ها (فیلد بدتایپ → مقدار پیش‌فرض، نه throw)، پیش‌فرض‌های تنظیمات، `ChatMessage`، رشته‌ها، یادآورها. از `flutter/services.dart` برای mock کانال پلتفرم استفاده می‌کند.

**پیامد برای شورا:** تست‌های فاز ۲ باید همین سبک را ادامه دهند — تست واحد خالص برای مدل‌ها (round-trip JSON)، Orchestrator با Mock Provider (بدون شبکه)، و Store با mock کانال SecureStorage. تست واقعی API بدون کلید ممکن نیست (§۹).

---

## ۲. مدل فعلی حساب — `AgentAccount` (`models/account.dart`)

فیلدها (همه `final`، کلاس immutable با `copyWith`):

| فیلد | نوع | توضیح |
|---|---|---|
| `id` | `String` | اجباری؛ تنها فیلدی که خالی بودنش throw می‌کند |
| `providerSlug` | `String` | مثل `muse`، `grok`، `generic` |
| `displayName` | `String` | |
| `status` | `String` | `needs_login \| connected \| paused \| expired`، پیش‌فرض `needs_login` |
| `region` | `String` | پیش‌فرض `US-TX` |
| `lastActivityAt` | `DateTime?` | |
| `websiteUrl` | `String?` | ایجنت دستی (generic) |
| `browser` | `String` | پیش‌فرض `auto` |
| `requireVpn` | `bool` | پیش‌فرض `false` |
| `blockWebRtc` | `bool` | پیش‌فرض `true` |
| `model` | `String?` | فقط نام نمایشی مدل، برای UI سرویس |
| `departmentId` | `String?` | |
| `pinned` / `hidden` / `unread` | `bool` | پیش‌فرض `false` |
| `avatarColor` | `int?` | رنگ پس‌زمینه آواتار؛ null = رنگ قطعی مشتق از `id` (پالت ۸ رنگ در `avatarColorValue`) |
| `instructions` | `String?` | شرح شغل ایجنت، فقط محلی |
| `geoPreset` | `String?` | لوکیشن فیک هر حساب |

Getterهای کمکی: `profileName` (نام پروفایل WebView: `acc_` + id پاک‌سازی‌شده، حداکثر ۶۴ کاراکتر)، `avatarColorValue`، `avatarLetter` (حرف اول نام، یا `؟`).

**آواتار امروز فقط حرف + رنگ است؛ هیچ `avatarPath`ای نیست** (جست‌وجو در کل `lib/` صفر نتیجه داد). مصرف‌کننده‌ها: `messenger_screen.dart` (خطوط ~۸۰۴، ~۲۰۱۳)، `agent_chat_screen.dart` (~۱۱۰۹)، `notifications_screen.dart` (~۱۲۰)، `account_dialogs.dart` (انتخاب رنگ، خطوط ۲۸، ۴۱۱، ۵۳۶–۵۷۰، ۶۵۹–۶۶۰).

### تغییر لازم در فاز ۲ (برای `AgentAccount`)

```dart
final String? avatarPath; // مسیر فایل عکس پروفایل، داخل documents اپ؛ null = حرف+رنگ فعلی
```

- سازنده: پارامتر اختیاری `this.avatarPath`.
- `copyWith`: پارامتر `String? avatarPath` + پرچم `bool clearAvatarPath = false` (الگوی موجود برای `clearModel` / `clearAvatarColor` / `clearGeoPreset`).
- `fromJson`: کلید `'avatar_path'` با `safeStrOrNull` (lenient — نبودنش یعنی null، نه خطا).
- `toJson`: کلید `'avatar_path': avatarPath`.
- **قانون فایل:** مقدار فقط مسیر فایلی باشد که اپ خودش در documents کپی کرده (الگوی `thread_service.dart` D34 برای پیوست‌ها)؛ هرگز مسیر خام گالری/دانلود ذخیره نشود، چون بعد از جابه‌جایی فایل می‌شکند. انتخاب فایل با `file_picker` (وابستگی موجود).
- نمایش: اگر `avatarPath != null` و فایل موجود است → `Image.file` دایره‌ای؛ در غیر این صورت دقیقاً رفتار فعلی (حرف + `avatarColorValue`). هیچ صفحه‌ای نباید به‌خاطر عکس خراب شود (از `errorBuilder` استفاده شود).

---

## ۳. اجزای سیستم شورا و محل آن‌ها

همه کد جدید زیر `android/lib/council/` می‌نشیند؛ هیچ فایل جدیدی در `lib/models/` یا `lib/screens/` برای منطق شورا ساخته نمی‌شود (فقط صفحه‌های UI شورا در `council/screens/` هستند تا از کنفرانس محلی جدا بمانند).

```
android/lib/council/
├── models/
│   ├── council_agent.dart      # CouncilAgent — شخصیت شورا (ای‌پی‌آی‌محور، نه حساب وب)
│   ├── council_session.dart    # CouncilSession — یک جلسه شورا (موضوع، اعضا، دورها، رأی‌ها، جمع‌بندی)
│   ├── council_message.dart    # CouncilMessage — یک پیام در باس (نقش، دور، استدلال)
│   └── council_memory.dart     # CouncilMemory — حافظه هر ایجنت + حافظه مشترک
├── council_store.dart          # ذخیره JSON محلی جلسات/ایجنت‌ها/حافظه (SecureStorage)
├── council_key_store.dart      # کلید Meta Model API (فقط SecureStorage، جدا از Vault)
├── provider_manager.dart       # ProviderManager — MetaProvider واقعی + MockProvider (تست)
├── message_bus.dart            # Message Bus — صف پیام‌ها، پخش به اعضا، ترتیب دورها
├── orchestrator.dart           # Orchestrator — چرخه کامل جلسه (دورها، رأی، ناظر، جمع‌بندی)
├── screens/
│   ├── council_home_screen.dart    # فهرست جلسات + ساخت جلسه + وضعیت کلید API
│   ├── council_session_screen.dart # اتاق جلسه: پیام‌ها، دورها، رأی‌گیری، جمع‌بندی
│   └── council_agent_screen.dart   # ساخت/ویرایش ایجنت شورا (نقش، مدل، عکس پروفایل)
└── widgets/
    └── council_avatar.dart     # آواتار مشترک (عکس فایل یا حرف+رنگ)
```

### نقش هر جزء

| جزء | مسئولیت | وابستگی |
|---|---|---|
| `CouncilAgent` | هویت یک عضو شورا: id، نام، نقش، مدل متا، system prompt، `avatarPath?`، `accountId?` (اختیاری: پیوند به یک `AgentAccount` واقعی برای اجرای نهایی در فضای کاری) | `AgentAccount.avatarPath` (فقط خواندن) |
| `CouncilSession` | یک جلسه: موضوع، `memberIds`، دور جاری، پیام‌ها، رأی‌ها، نقش‌های مجری/ناظر/رئیس، وضعیت، جمع‌بندی مدیر | `CouncilMessage` |
| `CouncilMessage` | یک پیام: id، `sessionId`، `agentId` (یا `user` / `system` / `manager`)، `round`، `text`، `reasoning?` (استدلال رأی)، `createdAt` | — |
| `CouncilMemory` | حافظه اختصاصی هر ایجنت (`sessionId + agentId`) + حافظه مشترک شورا (`sessionId + shared`)؛ فقط خلاصه‌های متنی کوتاه، نه کل تاریخچه خام | `CouncilStore` |
| `CouncilStore` | خواندن/نوشتن JSON جلسات و ایجنت‌ها؛ الگوی ApiClient: نوشتن دومرحله‌ای (`.tmp` → اعتبارسنجی → اصلی) + بک‌آپ `.bak` | `FlutterSecureStorage` |
| `CouncilKeyStore` | کلید Meta API: `write` / `read` / `delete` / `hasKey`؛ کلید هرگز لاگ، نمایش کامل، یا ذخیره در جای دیگر نمی‌شود | `FlutterSecureStorage` |
| `ProviderManager` | انتخاب Provider فعال؛ `MetaProvider` (واقعی) یا `MockProvider` (فقط تست، با برچسب واضح در UI)؛ نگاشت مدل → endpoint | `http` |
| `MessageBus` | صف پیام‌های یک جلسه؛ `broadcast` پیام کاربر به همه اعضا؛ تحویل پاسخ‌ها به ترتیب دور؛ جلوگیری از پخش دوباره | `CouncilStore` |
| `Orchestrator` | موتور چرخه جلسه (§۵)؛ سقف دور/توکن/زمان را اعمال می‌کند؛ رأی را جمع می‌کند؛ جمع‌بندی ۸بخشی مدیر را می‌سازد | Bus + ProviderManager + Store |
| UI | سه صفحه بالا + آواتار مشترک؛ فارسی RTL، تم تاریک شیشه‌ای طلایی؛ دکمه‌ها بالا/پایین صفحه | `Orchestrator` |

**تفکیک مهم:** ایجنت شورا (`CouncilAgent`) با حساب وب (`AgentAccount`) یکی نیست. ایجنت شورا یک شخصیت استنتاجی روی Meta Model API است و نشست وب ندارد؛ فقط وقتی نقش «مجری» انتخاب شد، نتیجه نهایی به فضای کاری یک `AgentAccount` واقعی (در صورت پیوند) تحویل داده می‌شود — و آن تحویل هم مثل کنفرانس محلی، دستی/نیمه‌خودکار است، نه خودکارسازی سایت.

---

## ۴. سیستم ذخیره‌سازی فعلی — کلیدها و الگو

**هیچ سرویس ذخیره عمومی/مشترک نیست.** هر سرویس نمونه `FlutterSecureStorage` خودش را دارد (معمولاً `static const _storage`) و کلید/کلیدهای خودش را. الگوی غالب (از `ApiClient`، `VaultStore`، `NotificationService`): یک JSON blob برای هر لیست + کلید `.bak` برای آخرین نسخه سالم + (در ApiClient) کلید `.tmp` برای نوشتن دومرحله‌ای با اعتبارسنجی قبل از جایگزینی. دیکد همیشه lenient است (`safe_decode.dart`: `safeStr`، `safeBool`، `safeIntOrNull`، `safeDate`، `newId(prefix)`) — یک ورودی خراب، کل لیست را نمی‌کشد.

### جدول کلیدهای فعلی (کامل، از روی سورس)

| کلید | صاحب | محتوا |
|---|---|---|
| `aref_ai_hub_accounts` (+`.bak`، `.tmp`) | `ApiClient` | لیست `AgentAccount` (JSON) |
| `turkbot_conferences` (+`.bak`، `.tmp`) | `ApiClient` | لیست `ConferenceRoom` محلی |
| `turkbot_deleted_account_ids` | `ApiClient` | tombstone حساب‌های حذف‌شده |
| `turkbot_license_key` | `LicenseService` (+`ImportExportService` همان کلید را می‌خواند) | کلید لایسنس |
| `turkbot_trial_start`، `turkbot_trial_used_date`، `turkbot_trial_used_seconds` | `TrialService` | پلن رایگان قدیمی (ثانیه‌ای) |
| `turkbot_trial_window_start`، `turkbot_trial_window_date` | `TrialService` | پنجره ۳۰ دقیقه‌ای wall-clock (بیلد 0adaea0) |
| `turkbot_trial_ended_notified` | `TrialService` | تاریخ آخرین اعلان پایان پلن |
| `turkbot_trial_active_cached` | `main.dart` `_RootGate` | پرچم کش پلن برای تایم‌اوت |
| `turkbot_notifications` | `NotificationService` | لیست `AppNotification` (سقف ۱۰۰) |
| `turkbot_vault` (+`.bak`) | `VaultStore` | صندوق کلیدها (`VaultEntry`: id، name، key) |
| `turkbot_threads`، `turkbot_thread_models` | `ThreadStore` | رشته‌های چت هر ایجنت |
| `turkbot_settings_blob` (+`.bak`) + ~۱۵ کلید تکی `turkbot_*` | `SettingsService` | تنظیمات؛ blob اصلی + کلیدهای تکی قدیمی (`turkbot_browser_choice`، `turkbot_advanced_mode`، `turkbot_auto_send_to_members`، …) |
| `turkbot_departments` | `DepartmentService` | دپارتمان‌ها |
| `turkbot_activity` (+`.bak`) | `ActivityService` | فعالیت‌ها |
| `turkbot_reminders` | `ReminderService` | یادآورها |
| `turkbot_user_extensions` (+`.bak`) | `ExtensionService` | افزونه‌های JS خود اپ |
| `turkbot_announcement_cache`، `turkbot_announcement_cache_at` | `RemoteConfigService` | کش اعلان (TTL یک ساعت) |
| `turkbot_announcement_dismissed` | `messenger_screen.dart` + `announcements_screen.dart` | id آخرین اعلان ردشده |
| `turkbot_geo_enabled` / `_lat` / `_lng` | `GeoSpoofService` | لوکیشن فیک سراسری |
| `turkbot_published` | `published_apps_screen.dart` | اپ‌های منتشرشده |

### کلیدهای جدید شورا (پیشنهاد فاز ۲ — هیچ‌کدام هنوز ساخته نشده‌اند)

| کلید | صاحب | محتوا |
|---|---|---|
| `turkbot_council_api_key` | `CouncilKeyStore` | **کلید Meta Model API — فقط همین‌جا، هرگز در کد/ریپو/APK/EXE** |
| `turkbot_council_agents` (+`.bak`) | `CouncilStore` | لیست `CouncilAgent` |
| `turkbot_council_sessions` (+`.bak`، `.tmp`) | `CouncilStore` | لیست `CouncilSession` (با پیام‌ها و رأی‌ها) |
| `turkbot_council_memory` | `CouncilStore` | حافظه‌ها، کلید `sessionId:agentId` و `sessionId:shared` |

**تصمیم:** کلید API در `VaultStore` (`turkbot_vault`) ذخیره **نمی‌شود** — صندوق برای کلیدهای عمومی کاربر است و ورودی‌اش نام دارد؛ کلید شورا باید کلید جدا با دسترسی محدود به `CouncilKeyStore` باشد تا در export/import تنظیمات یا نمایش صندوق لو نرود. (`ImportExportService` باید در فاز ۲ بررسی شود که کلید شورا را export نکند.)

---

## ۵. جریان داده چرخه کامل کنفرانس شورا

```
کاربر (پیام + انتخاب اعضا و سقف دور)
  │  CouncilHomeScreen / CouncilSessionScreen
  ▼
Orchestrator.startSession()
  │  ۱. اعتبارسنجی: کلید API ثبت شده؟ (نه → «کلید ثبت نشده»، هیچ فراخوانی‌ای انجام نمی‌شود)
  │     اعضا ≥ ۲؟ موضوع خالی نیست؟
  ▼
MessageBus.broadcast(userMessage, round=1)
  │  پیام کاربر به‌عنوان CouncilMessage(role=user) ذخیره می‌شود؛
  │  به همه اعضا «پخش» می‌شود = برای هر عضو یک فراخوانی جدا به ProviderManager
  ▼
پاسخ اولیه (دور ۱) — موازی، با سقف هم‌زمانی ۳ و تایم‌اوت هر فراخوانی
  │  هر عضو: systemPrompt نقش + موضوع + پیام کاربر → MetaProvider.complete()
  │  پاسخ هر عضو به‌عنوان CouncilMessage(role=agent, round=1) ذخیره می‌شود؛
  │  خطای یک عضو، جلسه را نمی‌کشد (پیام خطا به‌صورت «پاسخ نگرفت» ثبت می‌شود)
  ▼
دورهای بحث (دور ۲ تا N، پیش‌فرض N=5، قابل تنظیم ۱ تا ۵)
  │  هر دور: خلاصه فشرده دور قبل (+ حافظه مشترک) + پیام جدید کاربر (اگر داد)
  │  → پخش به همه اعضا → پاسخ‌ها ذخیره می‌شوند
  │  پایان زودتر: اگر همه اعضا در پایان یک دور «اجماع» اعلام کنند (فیلد consensus در
  │  پاسخ ساخت‌یافته)، دورها متوقف می‌شوند. اختلاف‌نظر حفظ می‌شود و حذف نمی‌شود.
  ▼
رأی‌گیری — هر عضو با استدلال رأی می‌دهد
  │  هر عضو: «بهترین نتیجه مال کیست و چرا؟» → CouncilMessage(vote + reasoning)
  │  رأی به خود مجاز نیست. رأی‌ها شمرده می‌شوند؛ تساوی → رئیس شورا تصمیم می‌گیرد.
  ▼
بررسی ناظر (ناظر ارشد)
  │  ناظر نتیجه برنده را با چک‌لیست می‌سنجد (کامل بودن، تناقض، ریسک، هزینه)
  │  → گزارش «تأیید / تأیید با اصلاح / رد با دلیل»؛ رد یعنی برگشت به یک دور بحث اضافه
  │  (حداکثر یک دور اضافه، بعد از آن مدیر تصمیم نهایی را می‌گیرد)
  ▼
جمع‌بندی مدیر (مدیر کل) — ۸ بخش ثابت
  │  ۱) تصمیم نهایی ۲) استدلال ۳) گزینه‌های ردشده و چرا ۴) اختلاف‌نظرهای باقی‌مانده
  │  ۵) ریسک‌ها ۶) گام‌های اجرا ۷) مجری و ناظر و رئیس ۸) موارد نیازمند تصمیم کاربر
  ▼
ذخیره + اعلان
   • جلسه کامل (همه دورها، رأی‌ها، جمع‌بندی) در CouncilStore ذخیره می‌شود
   • اعلان پایان جلسه ساخته می‌شود (قانون جدید اعلان در §۷)
   • اگر مجری به AgentAccount پیوند خورده باشد: دکمه «باز کردن فضای کاری مجری»
     در صفحه جلسه (باز کردن دستی، مثل کنفرانس محلی — هرگز ارسال خودکار به سایت)
```

**نکته معماری:** `previous_response_id` در Responses API یعنی تاریخچه جلسه روی سرور متا می‌ماند. برای شورا **پیش‌فرض، replay stateless است** (هر دور، خلاصه فشرده + پیام جدید فرستاده می‌شود و `store: false`) تا متن کامل بحث کاربر روی سرور نماند؛ `previous_response_id` فقط وقتی استفاده می‌شود که کاربر صریح در تنظیمات شورا آن را روشن کند. این تصمیم در فاز ۲ باید در UI تنظیمات شورا قابل مشاهده باشد.

---

## ۶. مدل داده دقیق موجودیت‌های شورا

### `CouncilAgent`

```dart
class CouncilAgent {
  final String id;              // newId('council-agent')
  final String name;            // نام نمایشی فارسی
  final String role;            // chief | supervisor | researcher | analyst | specialist | manager
  final String model;           // 'muse-spark-1.3' | 'muse-wonder-1.0' | 'muse-ember-1.0'
  final String systemPrompt;    // دستور نقش (فارسی)، فرستاده‌شده به‌عنوان instructions
  final String? avatarPath;     // مثل AgentAccount.avatarPath؛ null = حرف+رنگ
  final int? avatarColor;       // مثل AgentAccount.avatarColor
  final String? accountId;      // پیوند اختیاری به AgentAccount برای اجرای نهایی
  final DateTime createdAt;
  // fromJson lenient (safe_decode) + toJson + copyWith (+clearAvatarPath / clearAccountId)
}
```

نقش‌های پیش‌فرض (قابل ویرایش/حذف/افزودن توسط کاربر؛ مدیر کل همیشه هست و قابل حذف نیست):

| نقش | `role` | مدل پیش‌فرض | وظیفه |
|---|---|---|---|
| مدیر کل | `manager` | `muse-wonder-1.0` | جمع‌بندی نهایی ۸بخشی، تصمیم در بن‌بست |
| رئیس شورا | `chief` | `muse-spark-1.3` | رأی نهایی در تساوی، تأیید جمع‌بندی |
| ناظر ارشد | `supervisor` | `muse-spark-1.3` | بررسی برنده با چک‌لیست، گزارش تأیید/رد |
| پژوهشگر | `researcher` | `muse-spark-1.3` | گردآوری زاویه‌ها و گزینه‌ها |
| تحلیلگر | `analyst` | `muse-ember-1.0` | تحلیل هزینه/ریسک/مقایسه گزینه‌ها |
| عضو متخصص | `specialist` | `muse-ember-1.0` | نظر تخصصی در حوزه موضوع |

### `CouncilMessage`

```dart
class CouncilMessage {
  final String id;
  final String sessionId;
  final String agentId;    // id ایجنت، یا 'user' | 'manager' | 'system'
  final int round;         // دور بحث (۱ = پاسخ اولیه)
  final String kind;       // 'message' | 'vote' | 'review' | 'summary' | 'error'
  final String text;
  final String? reasoning; // استدلال (برای رأی و بررسی ناظر)
  final String? voteFor;   // در kind=votes: id نامزد
  final bool? consensus;   // اعلام اجماع توسط ایجنت در پایان دور
  final DateTime createdAt;
}
```

### `CouncilSession`

```dart
class CouncilSession {
  final String id;
  final String title;              // از موضوع، کوتاه‌شده
  final String topic;              // پیام/موضوع اصلی کاربر
  final List<String> memberIds;    // idهای CouncilAgent (۲ تا ۸ عضو)
  final int maxRounds;             // پیش‌فرض ۵، بازه ۱ تا ۵
  final int currentRound;
  final String status;             // 'active' | 'voting' | 'review' | 'done' | 'failed' | 'no_key'
  final String? executorId;        // مجری — از رأی
  final String? supervisorId;      // ناظر — از رأی/پیش‌فرض
  final String? chiefId;           // رئیس — از رأی/پیش‌فرض
  final List<CouncilMessage> messages;
  final Map<String, String> votes; // voterId -> candidateId
  final String? managerSummary;    // جمع‌بندی ۸بخشی مدیر (متن کامل)
  final DateTime createdAt;
  final DateTime? finishedAt;
}
```

### `CouncilMemory`

```dart
class CouncilMemory {
  final String sessionId;
  final String agentId;   // id ایجنت، یا 'shared' برای حافظه مشترک شورا
  final String summary;   // خلاصه متنی کوتاه (سقف ~۲۰۰۰ کاراکتر)، بازنویسی هر دور
  final DateTime updatedAt;
}
// کلید ذخیره: '$sessionId:$agentId' در map داخل turkbot_council_memory
```

### قرارداد Provider (داخلی)

```dart
abstract class CouncilProvider {
  String get label;        // 'Meta Model API' یا 'Mock (تست)'
  bool get isMock;
  Future<CouncilCompletion> complete({
    required String model,
    required String instructions, // system prompt نقش
    required String input,        // خلاصه + پیام (replay stateless)
    int maxTokens = 2048,
    Duration timeout = const Duration(seconds: 60),
  });
}
class CouncilCompletion {
  final String text;
  final int? inputTokens;
  final int? outputTokens;
  final String? responseId; // id پاسخ متا (فقط برای زنجیره، در صورت فعال‌بودن)
}
```

---

## ۷. قرارداد API با Meta Model API

> **فقط استنتاج مدل.** هیچ اتصالی به ایجنت‌ها، حافظه یا کنفرانس‌های داخلی Muse وجود ندارد و هیچ خودکارسازی‌ای روی `muse.ai` انجام نمی‌شود (خلاف Terms متا، ریسک بن حساب). شورا یک کلاینت HTTP معمولی به `api.meta.ai` است.

- **Base URL:** `https://api.meta.ai/v1` (تأییدشده در مستندات `dev.meta.ai`).
- **احراز هویت:** `Authorization: Bearer <MODEL_API_KEY>` — کلید از `dev.meta.ai` گرفته می‌شود و **فقط** در `turkbot_council_api_key` (SecureStorage) می‌ماند.
- **Endpoint اصلی — Responses API:** `POST /v1/responses`
  ```json
  {
    "model": "muse-spark-1.3",
    "instructions": "<system prompt نقش ایجنت، فارسی>",
    "input": "<خلاصه فشرده دورهای قبل + پیام جاری>",
    "store": false,
    "max_output_tokens": 2048
  }
  ```
  پاسخ: `id` + خروجی متنی (در `output[]` با `output_text`). ادامه زنجیره با `previous_response_id` فقط در صورت فعال‌بودن صریح توسط کاربر (§۵).
- **Fallback — Chat Completions:** `POST /v1/chat/completions` (سازگار با OpenAI)
  ```json
  {
    "model": "muse-spark-1.3",
    "messages": [
      {"role": "system", "content": "<system prompt نقش>"},
      {"role": "user", "content": "<خلاصه + پیام>"}
    ],
    "max_tokens": 2048
  }
  ```
  Fallback وقتی استفاده می‌شود که Responses با خطای ۴۰۴/۴۰۰ (مدل یا endpoint پشتیبانی نمی‌شود) برگردد؛ خطای ۴۰۱ (کلید نامعتبر) و ۴۲۹ (سهمیه) fallback نمی‌خورند و مستقیم به کاربر گزارش می‌شوند.
- **مدل‌ها (طبق دستور کاربر):** پیش‌فرض `muse-spark-1.3`، جایگزین‌ها `muse-wonder-1.0` و `muse-ember-1.0`.
  ⚠️ **نکته باز:** در مستندات عمومی `dev.meta.ai` نام خانواده‌ها (Muse Spark / Wonder / Ember) و `muse-wonder-1.0` تأیید شد، اما رشته دقیق `muse-spark-1.3` و `muse-ember-1.0` در خلاصه مستندات دیده نشد. **در فاز ۲ پیش از hardcode، رشته‌های دقیق از صفحه model availability در `dev.meta.ai` خوانده و در `ProviderManager` به‌عنوان ثابت با کامنت منبع ثبت شوند.** اگر رشته‌ای عوض شده باشد، خطای ۴۰۴ مدل باید در UI به‌صورت «مدل در دسترس نیست» نشان داده شود، نه سقوط.
- **سقف‌ها (پیش‌فرض):** تایم‌اوت هر فراخوانی ۶۰ ثانیه؛ `max_output_tokens` ۲۰۴۸ برای پاسخ عضو، ۴۰۹۶ برای جمع‌بندی مدیر؛ حداکثر ۳ فراخوانی هم‌زمان؛ حداکثر ۵ دور بحث + حداکثر ۱ دور اضافه پس از رد ناظر؛ بودجه جلسه (قابل تنظیم در تنظیمات شورا): پیش‌فرض ۶۰٬۰۰۰ توکن ورودی+خروجی برای کل جلسه — با عبور از ۸۰٪ بودجه، هشدار در صفحه جلسه؛ با رسیدن به ۱۰۰٪، جلسه متوقف و با وضعیت `done` ناقص ذخیره می‌شود (هرگز بی‌صدا ادامه نمی‌یابد).
- **خطاها (همه به فارسی، بدون اصطلاحات خام):** بدون کلید → «کلید ثبت نشده»؛ ۴۰۱ → «کلید معتبر نیست»؛ ۴۲۹ → «سهمیه تمام شد، بعداً تلاش کنید»؛ تایم‌اوت/شبکه → «ارتباط برقرار نشد» + دکمه تلاش دوباره برای همان دور.

---

## ۸. ناوبری و منوی اصلی — ورودی «AREF AI COUNCIL» کجاست؟

### ساختار فعلی سایدبار (`screens/messenger_screen.dart`)

`_sidebar()` (خط ~۱۴۹۵) ستون اصلی است:

- `_sidebarHeader()` (خط ~۱۶۲۵): منوی «این گوشی / این کامپیوتر ▾» (`_onComputerSelected`: دستیار کامپیوتر، دستگاه‌ها، تنظیمات دستگاه) + دکمه طلایی `+` با `PopupMenuButton` و `_onPlusSelected` (خط ۷۵۴): `new_chat` / `new_agent` / `new_group` (کنفرانس محلی) / `new_department` / `templates` / `import`.
- بدنه `ListView` با سکشن‌های collapsible (`_sectionHeader` + `_expandedSections`):
  1. `_navRow` «خانه» (فعال وقتی هیچ ایجنت/کنفرانسی انتخاب نیست)
  2. سکشن `agents` «ایجنت‌ها» — پین‌شده‌ها، بعد دپارتمان‌ها، بعد بدون دپارتمان
  3. سکشن `groups` «گروه‌ها» — `_groupsSectionBody()` (خط ۱۹۴۰): ردیف هر `ConferenceRoom` محلی + در حالت خالی دکمه «+ ساخت کنفرانس» (`_createConference`، خط ۸۹۹)
  4. سکشن `automations` «خودکارسازی‌ها» (۱ ردیف)
  5. سکشن `apps` «اپ‌های متصل» + ردیف «همه اپ‌ها»
  6. سکشن `cloud` «فضای ابری من» (Google Drive + مدیریت اپ‌ها)
  7. ردیف «راهنمای TurkBot» (اگر `settings.showHelperAgent`)
- `_sidebarFooter()` (خط ~۱۷۱۹): منوی پروفایل `PopupMenuButton` با `_onProfileSelected` (خط ۹۷۹) و ۱۲ مورد: `profile` (شما) / `devices` / `settings` / `automations` / `team_map` / `published_apps` / `skills` / `plan` / `geo` / `notifications` / `guide` / `apps` + دکمه چرخ‌دنده تنظیمات.
  - ⚠️ نکته: مورد `notifications` در منوی پروفایل امروز `AnnouncementsScreen` (اعلان‌های تبلیغاتی) را باز می‌کند، نه `NotificationsScreen` (مرکز پیام‌ها) — نام‌گذاری گمراه‌کننده است؛ در فاز ۲ به آن دست نزنید، فقط بدانید.
- ناوبری بین صفحه‌ها با `_pushAndReload(Widget)` (خط ۶۱۶) انجام می‌شود: `Navigator.push` + `_load()` بعد از برگشت.

### تصمیم ورودی شورا (توصیه فاز ۲)

**ورودی اصلی: یک سکشن جدا در سایدبار، بین «گروه‌ها» و «خودکارسازی‌ها»:**

```dart
_sectionHeader('council', 'شورا', _councilSessions.length),  // آیکون: Icons.groups / Icons.forum
if (_sectionExpanded('council')) ...[
  _navRow(
    icon: Icons.forum,
    title: 'AREF AI COUNCIL',
    subtitle: 'جلسه شورا با هوش مصنوعی',
    onTap: () => _pushAndReload(CouncilHomeScreen()),
  ),
  // + ردیف هر جلسه فعال (اختیاری، مثل _conferenceRow)
],
```

- چرا سایدبار و نه منوی پروفایل: شورا یک فضای کاری روزانه است، نه یک تنظیم؛ سایدبار جایی است که «خانه / ایجنت‌ها / گروه‌ها» زندگی می‌کنند. منوی پروفایل ۱۲ موردی همین حالا هم شلوغ است.
- چرا جدا از «گروه‌ها»: «گروه‌ها» کنفرانس محلی (Mission Control) است — اعضای آن حساب‌های وب واقعی‌اند و پیام‌ها با دست ثبت می‌شوند. شورا اعضایی از جنس API دارد و چرخه‌اش خودکار است. **خلط این دو، هم کاربر و هم کد را گمراه می‌کند.**
- ورودی دوم (اختیاری، کم‌هزینه): مورد `council` در منوی پروفایل (`_onProfileSelected`) با همان مقصد — فقط اگر در فاز ۲ کاربر بخواهد؛ پیش‌فرض سایدبار کافی است.
- **ورودی در تنظیمات لازم نیست** (شورا تنظیمات خودش را داخل `CouncilHomeScreen` دارد: کلید API، سقف دور/توکن، مدل پیش‌فرض). بخش `ai` تنظیمات (`settings_screen.dart` خط ۱۲۷۷، `_aiSection`) فقط فهرست ارائه‌دهنده‌های وب است و نباید میزبان شورا شود — مگر برای یک ردیف «کلید Meta Model API» که در فاز ۲ تصمیم گرفته می‌شود؛ توصیه: کلید فقط در صفحه شورا مدیریت شود تا از `Vault` و export جدا بماند.

---

## ۹. اعلان‌ها — وضعیت فعلی و قانون جدید

### سیستم فعلی (`services/notification_service.dart` + `screens/notifications_screen.dart`)

- مدل `AppNotification`: `id`، `accountId`، `accountName`، `body`، `createdAt`، `read`.
- کلید `turkbot_notifications`؛ سقف ۱۰۰؛ مرتب‌سازی جدیدترین اول؛ dedupe دقیق (همان حساب + همان متن در ۱ دقیقه).
- خوانده‌شدن: `markRead(id)`، `markAllReadForAccount` (با باز شدن چت آن حساب)، `markAllRead()`؛ حذف: فقط `clearRead()` — **خوانده‌نشده‌ها هرگز خودشان پاک نمی‌شوند** و تا خوانده نشوند می‌مانند (حتی بعد از ری‌استارت).
- صفحه اعلان (`NotificationsScreen`، ۳۴۳ خط): گروه‌بندی زیر هر اپ، سوایپ = خوانده‌شدن (`Dismissible` → `markRead`)، ضربه = باز شدن چت حساب.
- اعلان نوع system: `TrialService.recordTrialEndedNotification()` (خطوط ~۲۱۷–۲۴۵ در `trial_service.dart`) — `accountId = 'system'` (ثابت عمومی `endedNotificationAccountId`)، `accountName = 'TurkBot'`، `id = 'trial-ended-<today>'`، روزی یک‌بار (کلید `turkbot_trial_ended_notified`). در `NotificationsScreen._open`، ضربه روی اعلان system به‌جای چت، `LicenseScreen(onActivated: ...)` را باز می‌کند.

### بنر اعلان (`screens/messenger_screen.dart` — بیلد 0adaea0)

- `_loadAnnouncement()` (خط ۳۷۲): `RemoteConfigService.fetchAnnouncement()`؛ اگر `settings.showAnnouncements` خاموش باشد، اصلاً لود نمی‌شود؛ اگر id با `turkbot_announcement_dismissed` یکی باشد، نمایش داده نمی‌شود.
- **تایمر ۱ دقیقه‌ای (خطوط ۳۸۵–۳۸۷؛ از ۲۰۲۶-۱۲-۰۳ به‌جای ۲ دقیقه):** بعد از نمایش، `Timer(const Duration(minutes: 1), () => _dismissAnnouncement())`؛ `_dismissAnnouncement()` (خط ۳۹۶) تایمر را cancel می‌کند، id را در `turkbot_announcement_dismissed` می‌نویسد و بنر را با `setState` برمی‌دارد. تایمر در `dispose()` (خط ۲۰۱) هم cancel می‌شود.
- بنر `_announcementBanner()` (خط ۲۵۰۴): کارت گرادیان بنفش/طلایی؛ **ضربه روی بدنه = باز کردن لینک** (`_openAnnouncementLink`، خط ۴۰۹)؛ ضربه روی × = رد کردن + ثبت id. بنر بالای صفحه خانه، زیر کارت پلن نمایش داده می‌شود (خط ~۲۲۷۹).
- بنر جداگانه شمارش معکوس پلن رایگان (`_trialTimer`، هر ۵ ثانیه، خط ۲۲۱) ربطی به این تایمر ندارد.

### قانون جدید اعلان (دستور ۲۰۲۶-۱۲-۰۲ — جایگزین قانون قبلی)

> «اعلان/پیام تبلیغ بعد از ۱ دقیقه **یا بعد از خوانده شدن به‌کلی محو شود.**» (از ۲۰۲۶-۱۲-۰۳ به‌جای ۲ دقیقه)

این قانون، قانون بیلد 0adaea0 («بنر ۲ دقیقه بعد محو می‌شود» ولی در `NotificationsScreen` می‌ماند) را **جایگزین** می‌کند:

- **برای شورا:** اعلان پایان جلسه (`accountId = 'council'`، `accountName = 'AREF AI COUNCIL'`) باید بعد از خوانده شدن **حذف** شود، نه فقط `markRead` — یعنی `NotificationService` به یک متد `delete(id)` نیاز دارد (در فاز ۲ اضافه شود؛ `clearRead` فعلی فقط خوانده‌ها را پاک می‌کند و خوانده‌نشده‌ها را نگه می‌دارد). همچنین اگر اعلان شورا ۱ دقیقه دیده شد و خوانده نشد، بنر/ردیف آن محو شود (تایمر در صفحه جلسه، مثل `_announcementTimer`).
- **برای اعلان تبلیغاتی موجود:** تغییر رفتار `turkbot_announcement_dismissed` و `NotificationsScreen` خارج از scope شورا است و در فاز ۲ انجام نمی‌شود؛ فقط ثبت می‌شود که قانون جدید با رفتار فعلی مرکز اعلان (نگه‌داشتن خوانده‌نشده تا خوانده شدن) در تعارض است و یک تصمیم جداگانه می‌خواهد.

---

## ۱۰. پیکربندی از راه دور (`services/remote_config_service.dart`)

- **قیمت‌ها:** `https://raw.githubusercontent.com/lllhackareflll-glitch/turkbot-config/main/prices.json` — با cache-buster (`?t=<millis>`)، تایم‌اوت ۶ ثانیه؛ در هر خطایی fallback هاردکدشده از `LicenseService.licensePrices` برمی‌گردد (باید همه ۵ پلن `planOrder = ['1','2','6','3','9']` حاضر باشند، وگرنه کل fallback).
- **اعلان‌ها:** `https://raw.githubusercontent.com/lllhackareflll-glitch/turkbot-config/main/announcements.json` — کش ۱ ساعته در `turkbot_announcement_cache` (+`_at`)؛ آفلاین، نسخه کهنه برگردانده می‌شود و با `lastAnnouncementStale` برچسب می‌خورد؛ `refresh(force: true)` کش را دور می‌زند.
- **پیامد برای شورا:** شورا هیچ Remote Configای ندارد و نباید داشته باشد — کلید API، مدل‌ها و سقف‌ها فقط محلی‌اند و از هیچ ریپوی عمومی خوانده نمی‌شوند. `RemoteConfigService` در فاز ۲ لمس نمی‌شود.

---

## ۱۱. کنفرانس محلی فعلی (Mission Control) — چه چیزی هست و چرا دست نمی‌خورد

| فایل | نقش |
|---|---|
| `models/conference.dart` | `ConferenceRoom` (id، title، brief، `memberIds`، `conclusions`، `executorId`/`supervisorId`/`chiefId`، `status: open\|decided\|done`، `stage: discussion\|voting\|running\|done`، `turns`، `votes`، `finalConclusion`، `currentRound`، `pendingMessage`، `collectSinceIso`) + `DiscussionTurn` (فقط متنی که کاربر تایپ/پیست کرده — هرگز تولیدشده توسط اپ نیست) |
| `screens/conference_screen.dart` (۲۴۵۱ خط) | `showCreateConferenceDialog` (خط ۲۴) + `ConferenceDetailScreen` (خط ۳۶۰): ارسال پیام (`_sendMessage` خط ۸۲۳)، ارسال خودکار به اعضا (`_autoSendToAllMembers` خط ۸۸۴ — با کلید `autoSendToMembers` در تنظیمات، پیش‌فرض `true`)، جمع‌آوری پاسخ از رشته (`_autoRegisterFromThread` خط ۱۰۱۰)، ثبت دستی پاسخ (`_registerTurn` خط ۱۰۴۲)، رأی‌گیری (`_startVoting` / `_saveVotes` خطوط ۱۱۰۴–۱۱۱۶)، جمع‌بندی نهایی (`_saveFinalConclusion` خط ۱۱۶۸)، باز کردن فضای کاری مجری (`_openControlRoom` خط ۱۱۸۷)، شروع اجرا (`_startExecution` خط ۱۲۰۱) |
| `services/api_client.dart` | ذخیره کنفرانس‌ها: `turkbot_conferences` (+`.bak`، `.tmp` دومرحله‌ای) |
| `services/settings_service.dart` | `autoSendToMembers` (پیش‌فرض `true`، کلید `turkbot_auto_send_to_members`) — فقط برای کنفرانس محلی |
| `screens/messenger_screen.dart` | سکشن «گروه‌ها» + `_createConference` (خط ۸۹۹) + `_selectConference` (خط ۷۳۱) |

**شورا از هیچ‌کدام از این‌ها استفاده نمی‌کند و هیچ‌کدام را تغییر نمی‌دهد.** به‌ویژه: `ConferenceRoom`/`DiscussionTurn` بازاستفاده نمی‌شوند (مدل شورا جداست)؛ `autoSendToMembers` به شورا سرایت نمی‌کند (شورا اصلاً به فضای کاری وب پیام نمی‌فرستد)؛ `_openControlRoom` فقط به‌عنوان الگوی «باز کردن دستی فضای کاری مجری» مرجع است.

---

## ۱۲. `LicenseScreen` و `main.dart` — نقاط اتصال فاز ۲

### `LicenseScreen` (`screens/license_screen.dart`، ۶۴۶ خط)

```dart
const LicenseScreen({super.key, required this.onActivated, this.onBack});
final VoidCallback onActivated;  // اجباری — بعد از فعال‌سازی لایسنس صدا زده می‌شود
final VoidCallback? onBack;      // اختیاری — برگشت به پلن رایگان (فقط وقتی پلن فعال است)
```

Call siteهای فعلی: `main.dart` (`_RootGate`، `onActivated: _check`)؛ `messenger_screen.dart` خط ~۱۰۰۶ (منوی پروفایل → پلن) و خط ~۲۶۱۷ (بنر پلن)؛ `notifications_screen.dart` (`_open` اعلان system). **هر call site جدید در فاز ۲ (مثلاً از صفحه شورا، اگر لازم شد) باید `onActivated` بدهد** — معمولاً `() => _load()` یا رفرش صفحه شورا.

### `main.dart` (۵۱۱ خط)

- `main()`: `WidgetsFlutterBinding.ensureInitialized()` → `ProxyService.applyToWebView2()` با سقف ۵ ثانیه (قبل از ساخت هر WebView) → `runZonedGuarded` با fallback صفحه خطای راه‌اندازی (قبل از اولین فریم، صفحه خطا؛ بعد از آن SnackBar).
- `ArefAiHubApp`: `MaterialApp` با `locale: fa`، تم تاریک طلایی (`0xFF05070F` / `0xFFD4AF37`)، `home: _RootGate()`.
- `_RootGate`: بررسی لایسنس (`LicenseService.hasValidLicense`، تایم‌اوت ۱۰ ثانیه، یک retry) → در صورت نبود لایسنس، `TrialService.startTrialIfNeeded()` + `isTrialActive` → `MessengerScreen` (عادی یا `trialMode: true` با `onTrialExpired: _check` و `onGoToLicense`) یا `LicenseScreen`. پرچم کش `turkbot_trial_active_cached` برای تایم‌اوت.
- **مقداردهی سرویس‌های جدید شورا:** لازم نیست چیزی در `main()` اضافه شود — همه سرویس‌های فعلی stateless و lazy هستند (نمونه `FlutterSecureStorage` ثابت، بدون `init`). `CouncilStore` / `CouncilKeyStore` / `ProviderManager` هم همین الگو را می‌گیرند و اولین بار در `CouncilHomeScreen.initState` (لود جلسات + بررسی وجود کلید) استفاده می‌شوند. تنها استثنا: اگر در فاز ۲ تصمیم گرفته شد کلید API در شروع اپ اعتبارسنجی شود (یک فراخوانی سبک)، آن فراخوانی باید fire-and-forget با تایم‌اوت کوتاه باشد و هرگز استارتاپ را بلاک نکند (الگوی `ProxyService`).

---

## ۱۳. تصمیم‌های طراحی

1. **چرا `FlutterSecureStorage` (نه SharedPreferences، نه فایل معمولی):** کل الگوی اپ همین است؛ داده روی keystore سیستم رمز می‌شود؛ کلید API و داده جلسات با همان سطح محافظت لایسنس و صندوق نگه داشته می‌شوند. هیچ داده شورا روی دیسک plaintext نمی‌رود.
2. **چرا JSON محلی (نه SQLite، نه بک‌اند):** اپ بک‌اند ندارد (base URL پیش‌فرض `http://10.0.2.2:8000` فقط امولاتور است و `ApiClient` همیشه به local fallback می‌رسد)؛ JSON + `.bak` + `.tmp` الگوی تثبیت‌شده `ApiClient`/`VaultStore` است و دیکد lenient دارد. جلسات شورا داده کوچکی‌اند (متن + رأی).
3. **چرا `MockProvider` فقط برای تست، با برچسب واضح:** بدون کلید واقعی هیچ پاسخ واقعی‌ای وجود ندارد؛ Mock فقط برای تست Orchestrator و UI است و در UI با برچسب «Mock (تست) — پاسخ واقعی نیست» مشخص می‌شود و هرگز به‌صورت پیش‌فرض فعال نمی‌شود. **هیچ پاسخ نمایشی/ساختگی‌ای به‌عنوان پاسخ واقعی جا زده نمی‌شود.**
4. **چرا replay stateless به‌جای `previous_response_id`:** حریم خصوصی (§۵) — متن بحث روی سرور متا نمی‌ماند مگر با رضایت صریح کاربر.
5. **چرا سقف دور ۵ و بودجه توکن:** هر دور = یک فراخوانی برای هر عضو؛ بدون سقف، یک جلسه ۸ عضوی در ۵ دور ۴۰ فراخوانی پولی می‌شود. سقف‌ها در تنظیمات شورا قابل تغییرند ولی پیش‌فرض محافظه‌کارانه‌اند.
6. **چرا توافق مصنوعی ممنوع:** Orchestrator اختلاف‌نظر را در جمع‌بندی مدیر (بخش ۴) نگه می‌دارد؛ «اجماع» فقط وقتی ثبت می‌شود که همه اعضا صریح اعلام کنند؛ در غیر این صورت جلسه با «بدون اجماع — تصمیم مدیر» تمام می‌شود.
7. **چرا کاربر بالاترین دسترسی را دارد:** هیچ ایجنتی نمی‌تواند تنظیمات شورا، کلید، یا جلسات دیگر را تغییر دهد؛ Orchestrator هیچ متدی برای تغییر اختیار کاربر ندارد؛ حذف جلسه/ایجنت فقط از UI کاربر انجام می‌شود.
8. **چرا عکس پروفایل با `file_picker` + کپی در documents:** بدون وابستگی جدید؛ مسیر پایدار می‌ماند (الگوی D34 رشته‌ها)؛ نمایش با fallback به حرف+رنگ.

---

## ۱۴. فهرست پذیرش (برگرفته از دستور کاربر ۲۰۲۶-۱۲-۰۲)

وضعیت‌ها: `pass` / `fail` / `untested`. در این مرحله (فقط فاز ۱) همه موارد پیاده‌سازی `untested` هستند؛ مواردی که طراحی‌شان در همین سند کامل است با «طراحی شده» مشخص شده‌اند.

| # | مورد | وضعیت | دلیل / مرجع |
|---|---|---|---|
| ۱ | Orchestrator مرکزی + Message Bus | untested (طراحی شده) | §۳، §۵ |
| ۲ | ایجنت‌های مستقل با نقش‌های مدیر کل / رئیس شورا / ناظر ارشد / پژوهشگر / تحلیلگر / اعضای متخصص | untested (طراحی شده) | §۶ جدول نقش‌ها |
| ۳ | تا ۵ دور بحث (قابل تنظیم)، پایان زودتر با اجماع | untested (طراحی شده) | §۵، §۶ (`maxRounds`) |
| ۴ | رأی‌گیری با استدلال | untested (طراحی شده) | §۵، §۶ (`kind=votes` + `reasoning`) |
| ۵ | جمع‌بندی مدیر با ۸ بخش | untested (طراحی شده) | §۵ (فهرست ۸ بخش) |
| ۶ | حافظه اختصاصی هر ایجنت + حافظه مشترک شورا (کلید `conferenceId+agentId`) | untested (طراحی شده) | §۶ (`CouncilMemory`، کلید `sessionId:agentId`) |
| ۷ | ProviderManager با Meta Model API واقعی (فقط استنتاج، `api.meta.ai/v1`) | untested | §۷؛ نیازمند کلید واقعی — بدون آن فقط Mock |
| ۸ | Mock فقط برای تست، با برچسب واضح | untested (طراحی شده) | §۱۳ تصمیم ۳ |
| ۹ | کلید API فقط در SecureStorage، هرگز در کد/ریپو | untested (طراحی شده) | §۴ (`turkbot_council_api_key`) |
| ۱۰ | کاربر بالاترین دسترسی؛ هیچ ایجنتی اختیار او را تغییر نمی‌دهد | untested (طراحی شده) | §۱۳ تصمیم ۷ |
| ۱۱ | توافق مصنوعی ممنوع؛ اختلاف‌نظرها حفظ و گزارش شوند | untested (طراحی شده) | §۵، §۱۳ تصمیم ۶ |
| ۱۲ | عکس پروفایل برای همه ایجنت‌ها و اپ‌ها/حساب‌ها | untested (طراحی شده) | §۲ (`avatarPath`) + §۶ (`CouncilAgent.avatarPath`)؛ «اپ‌ها» = آواتار حساب‌های اپ در سایدبار که از همین `avatarPath` می‌خوانند |
| ۱۳ | اعلان/پیام تبلیغ بعد از ۱ دقیقه یا بعد از خوانده شدن به‌کلی محو شود | untested | §۹؛ نیازمند متد `delete` در `NotificationService` + تصمیم جدا برای اعلان تبلیغاتی موجود |
| ۱۴ | اتصال واقعی فقط با کلید Meta Model API از `dev.meta.ai` (سرویس پولی)؛ بدون آن فقط Mock | untested | §۷، §۱۵ — **بلاکر اصلی تست واقعی** |
| ۱۵ | هیچ قابلیت فعلی حذف/خراب نشود؛ کنفرانس محلی دست نخورده بماند | untested | §۱۱؛ فهرست عدم‌لمس در §۱۵ |
| ۱۶ | UI فارسی RTL، تم تاریک شیشه‌ای طلایی؛ دکمه‌ها بالا/پایین صفحه، نه وسط؛ هیچ دکمه بدون عملکرد | untested (طراحی شده) | §۱، §۳ |
| ۱۷ | تست واقعی جلسه با کلید حقیقی (پاسخ واقعی از هر نقش، رأی، جمع‌بندی) | untested | بدون کلید ممکن نیست (§۱۵) |

---

## ۱۵. نقشه فایل‌های فاز ۲

### فایل‌های جدید (ساخته شوند)

| فایل | نوع تغییر |
|---|---|
| `android/lib/council/models/council_agent.dart` | جدید — مدل + JSON lenient |
| `android/lib/council/models/council_session.dart` | جدید — مدل جلسه |
| `android/lib/council/models/council_message.dart` | جدید — مدل پیام/رأی |
| `android/lib/council/models/council_memory.dart` | جدید — مدل حافظه |
| `android/lib/council/council_store.dart` | جدید — Store با `.tmp`/`.bak` |
| `android/lib/council/council_key_store.dart` | جدید — کلید API |
| `android/lib/council/provider_manager.dart` | جدید — MetaProvider + MockProvider |
| `android/lib/council/message_bus.dart` | جدید — Bus |
| `android/lib/council/orchestrator.dart` | جدید — چرخه جلسه |
| `android/lib/council/screens/council_home_screen.dart` | جدید — فهرست جلسات + تنظیم کلید/سقف‌ها |
| `android/lib/council/screens/council_session_screen.dart` | جدید — اتاق جلسه |
| `android/lib/council/screens/council_agent_screen.dart` | جدید — ساخت/ویرایش ایجنت |
| `android/lib/council/widgets/council_avatar.dart` | جدید — آواتار عکس/حرف |
| `android/test/council_orchestrator_test.dart` | جدید — Orchestrator با MockProvider |
| `android/test/council_models_test.dart` | جدید — round-trip JSON مدل‌ها + Store با mock storage |

### فایل‌های موجود (ویرایش شوند)

| فایل | نوع تغییر |
|---|---|
| `android/lib/models/account.dart` | اضافه کردن `avatarPath` (سازنده، `copyWith` + `clearAvatarPath`، `fromJson`/`toJson`) — §۲ |
| `android/lib/screens/messenger_screen.dart` | سکشن «شورا» در `_sidebar()` بین «گروه‌ها» و «خودکارسازی‌ها» + (اختیاری) مورد `council` در `_onProfileSelected`؛ لود خلاصه جلسات در `_load()` |
| `android/lib/screens/account_dialogs.dart` | انتخاب عکس پروفایل در دیالوگ ساخت/ویرایش حساب (file_picker + کپی در documents) |
| `android/lib/screens/agent_chat_screen.dart` | نمایش `avatarPath` در هدر چت (با fallback) |
| `android/lib/screens/notifications_screen.dart` | نمایش `avatarPath` در کارت اعلان + مسیریابی اعلان `accountId='council'` به صفحه جلسه شورا |
| `android/lib/services/notification_service.dart` | اضافه کردن متد `delete(id)` برای قانون محو پس از خواندن (§۹) — بدون تغییر رفتار فعلی بقیه اعلان‌ها |
| `android/lib/screens/settings_screen.dart` | فقط اگر تصمیم گرفته شد کلید API از تنظیمات هم قابل مدیریت باشد (توصیه: نه — فقط صفحه شورا) |

### فایل‌هایی که نباید لمس شوند

- `android/lib/models/conference.dart` و `android/lib/screens/conference_screen.dart` — کنفرانس محلی (Mission Control)
- `android/lib/services/api_client.dart` (کلیدهای `turkbot_conferences` و `aref_ai_hub_accounts`)
- `android/lib/services/trial_service.dart`، `license_service.dart`، `remote_config_service.dart`
- `android/lib/main.dart` — مگر اینکه در فاز ۲ نیاز به init صریح ثابت شود (پیش‌فرض: هیچ تغییری لازم نیست)
- `android/pubspec.yaml` — وابستگی جدید لازم نیست
- `android/lib/services/vault_service.dart` — کلید شورا وارد صندوق نمی‌شود

---

## ۱۶. ریسک‌ها و نکات باز

1. **بلاکر اصلی — کلید Meta Model API:** اتصال واقعی فقط با کلیدی از `dev.meta.ai` ممکن است و سرویس **پولی** است. تا کاربر کلید را ثبت نکند، شورا فقط با Mock کار می‌کند و پاسخ واقعی نمی‌دهد. در فاز ۲ باید در UI صفحه شورا وضعیت «کلید ثبت نشده» صریح و دائمی دیده شود، نه اینکه جلسه با پاسخ‌های ساختگی اجرا شود.
2. **رشته دقیق مدل‌ها:** `muse-spark-1.3` و `muse-ember-1.0` باید در فاز ۲ از صفحه model availability در `dev.meta.ai` تأیید شوند (§۷). اگر رشته‌ها فرق کنند، اولین فراخوانی ۴۰۴ می‌خورد.
3. **هزینه:** هر جلسه چندده فراخوانی پولی است؛ بودجه توکن جلسه (§۷) باید پیش از اولین فراخوانی واقعی با کاربر چک شود (قیمت هر ۱M توکن هر مدل در فاز ۲ از `dev.meta.ai` خوانده شود).
4. **حریم خصوصی تاریخچه:** پیش‌فرض replay stateless است (§۵)؛ اگر کاربر `previous_response_id` را روشن کند، تاریخچه جلسه روی سرور متا ذخیره می‌شود — این باید در UI با هشدار مشخص باشد.
5. **تعارض قانون اعلان:** قانون جدید «محو کامل پس از خواندن/۱ دقیقه» با رفتار فعلی مرکز اعلان (نگه‌داشتن خوانده‌نشده‌ها) در تعارض است؛ برای شورا با متد `delete` حل می‌شود، ولی اعلان تبلیغاتی موجود نیازمند تصمیم جداگانه است (§۹).
6. **عکس پروفایل و حجم:** عکس‌ها در documents اپ کپی می‌شوند؛ سقف اندازه فایل (پیشنهاد: ۲ مگابایت، downscale در صورت نیاز) و پاک‌سازی فایل هنگام حذف حساب/ایجنت در فاز ۲ مشخص شود تا documents باد نکند.
7. **تست واقعی بدون کلید ممکن نیست:** آزمون پذیرش §۱۴ مورد ۱۷ فقط روی دستگاه واقعی با کلید حقیقی پاس می‌شود؛ CI فقط تست واحد با Mock را می‌تواند اجرا کند. موفقیت بیلد GitHub Actions به‌معنای کار کردن شورا نیست.
8. **هرگز خودکارسازی `muse.ai`:** شورا فقط `api.meta.ai` را صدا می‌زند؛ هیچ WebView، کوکی، یا خودکارسازی‌ای روی `muse.ai` در کار نیست. اجرای نهایی نتیجه در فضای کاری مجری، دستی و با تأیید کاربر است (الگوی کنفرانس محلی).
9. **نام‌گذاری `council` در برابر `conference`:** در کد، «conference» یعنی کنفرانس محلی قدیمی؛ «council» یعنی شورا. در نام فایل‌ها، کلیدها و کلاس‌ها این دو هرگز قاطی نشوند.

---

## ۱۷. واتساپ وب (دستور ۲۰۲۶-۱۲-۰۲)

### هدف

«واتساپ وب» به‌عنوان اپ/ارائه‌دهنده وب داخلی: با باز کردن آن، `https://web.whatsapp.com/` داخل `ProfileBrowserScreen` باز شود و کد QR ورود نمایش داده شود تا کاربر با اپ واتساپ گوشی‌اش (Linked Devices) اسکن کند؛ نشست در پروفایل جداگانه همان حساب بماند (مثل بقیه حساب‌ها — پروفایل `acc_<id>`).

### تغییرات فایل‌ها

| فایل | تغییر |
|---|---|
| `android/lib/models/account.dart` | فیلد `avatarPath` (`'avatar_path'`) + فیلد `desktopMode` (`'desktop_mode'`، پیش‌فرض `false`)؛ سازنده، `copyWith` (+ `clearAvatarPath`)، `fromJson` lenient، `toJson` (الگوی همیشگی فایل: همه کلیدها همیشه نوشته می‌شوند). متد استاتیک `needsDesktopUserAgent({desktopMode, url})` — تصمیم خالص UA، قابل تست واحد. |
| `android/lib/screens/account_dialogs.dart` | ردیف «عکس پروفایل» در دیالوگ افزودن و ویرایش (نمایش عکس/حرف+رنگ + «انتخاب عکس» با `AvatarService.pickAndSaveAvatar` + «حذف عکس»)؛ سوییچ «حالت دسکتاپ (User-Agent دسکتاپ)» در هر دو دیالوگ؛ برچسب «واتساپ وب» در لیست سرویس‌ها؛ راهنمای کوتاه QR (Linked Devices) وقتی سرویس واتساپ است. |
| `android/lib/screens/profile_browser_screen.dart` | در `_configureInner`، وقتی `needsDesktopUserAgent` درست است، `controller.setUserAgent` با UA دسکتاپ کروم اعمال می‌شود — قبل از اولین `loadRequest`، و برای هر دو مسیر (پروفایل جدا و مرورگر مشترک). |
| `android/lib/screens/agent_chat_screen.dart` | فقط نمایش: هدر چت با `_headerAvatar()` — اگر `avatarPath` موجود بود عکس فایل (با `errorBuilder` به حرف+رنگ)، در غیر این صورت همان حرف+رنگ فعلی. منطق چت دست نخورده. |
| `android/lib/screens/guide_screen.dart` | بخش «واتساپ وب»: VPN، اسکن QR از Linked Devices، ماندگاری نشست، خروج از «خروج از این حساب». |
| `android/test/whatsapp_web_test.dart` | جدید — round-trip JSON برای `desktopMode` (true/false/غایب→false) و `avatarPath`، `clearAvatarPath`، سازگاری عقب‌رو با حساب‌های قدیمی، تست `needsDesktopUserAgent`، و تست اینکه preset واتساپ آدرس درست را می‌دهد. |

### ارائه‌دهنده واتساپ — از قبل در کاتالوگ بود

`provider_urls.dart` از قبل `whatsapp` را داشت (برچسب `WhatsApp`، آدرس `https://web.whatsapp.com/`، `kind: 'app'`) و صفحه اپ‌ها آن را در دسته `messenger` نشان می‌داد؛ پس «گزینه آماده» جدیدی در کاتالوگ لازم نبود. چیزی که اضافه شد: برچسب نمایشی «واتساپ وب» در دیالوگ افزودن حساب، و `desktopMode: true` پیش‌فرض وقتی سرویس واتساپ انتخاب می‌شود (با تغییر سرویس به واتساپ هم روشن می‌شود؛ کاربر می‌تواند با سوییچ خاموشش کند).

### UA دسکتاپ — چرا و چطور

واتساپ وب با UA موبایل ریدایرکت می‌شود و QR نشان نمی‌دهد. تا پیش از این، D20 هرگونه `setUserAgent` را ممنوع کرده بود (UA ثابت قدیمی اثر انگشت‌پذیر بود) و فقط UA خود پلتفرم استفاده می‌شد. استثنای جدید فقط همین یک مورد است: UA دسکتاپ کروم (`Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36`) فقط وقتی اعمال می‌شود که `account.desktopMode == true` **یا** host آدرس برابر `web.whatsapp.com` باشد — دومی یعنی حساب‌های واتساپ ساخته‌شده پیش از این فیچر هم QR می‌بینند. بقیه حساب‌ها دقیقاً رفتار قبلی (UA پلتفرم، D20) را دارند. اگر `setUserAgent` روی کنترلر ناموفق باشد، صفحه با UA پلتفرم باز می‌شود، نه اینکه خطا بدهد.

### رندر QR و ذخیره‌سازی

هیچ تنظیمی canvas یا storage را نمی‌بست: `setJavaScriptMode(JavaScriptMode.unrestricted)` برقرار است و پروفایل جدا (`ProfileBrowserService`) مالک cookies/localStorage/IndexedDB/cache خودش است. مسدودکننده واقعی فقط UA موبایل بود (ریدایرکت)، نه WebView. صفحه خطا پنهان نشده — خطای فریم اصلی همچنان صفحه مسدود را نشان می‌دهد.

### ماندگاری نشست

نشست واتساپ وب در همان پروفایل `acc_<id>` می‌ماند: کوکی‌ها و localStorage/IndexedDB پروفایل روی دیسک ذخیره می‌شوند و با باز کردن دوباره همان حساب (با همان نام پروفایل) بازیابی می‌شوند. بستن اپ نشست را پاک نمی‌کند. خروج فقط از خود واتساپ وب یا «خروج از این حساب» (پاک‌کردن کوکی‌های همان پروفایل) انجام می‌شود.

### VPN — راهنما و قفل

در ایران بدون فیلترشکن واتساپ وب باز نمی‌شود. مسیر باز کردن حساب واتساپ دقیقاً همان مسیر بقیه حساب‌هاست (`ProfileBrowserScreen._init`)، پس قفل فیلترشکن (`requireVpn` → `VpnGuardService`، قبل از ساخت کنترلر و قبل از هر لود، + بازبینی ۶۰ ثانیه‌ای حین جلسه) و پروکسی سراسری (`ProxyService.applyToWebView2` در `main.dart`) برای آن هم اعمال می‌شوند — هیچ دور زدنی نیست. راهنمای دیالوگ و راهنمای اپ به کاربر می‌گویند برای حساب واتساپ «فقط با فیلترشکن باز شود» را روشن کند؛ به‌صورت پیش‌فرض اجباری نشده (پیش‌فرض از `settings.defaultRequireVpn` می‌آید)، چون کاربر ممکن است خارج از ایران باشد.

### موارد پذیرش

| # | مورد | وضعیت |
|---|---|---|
| ۱ | باز شدن `web.whatsapp.com` با UA دسکتاپ | untested — فقط روی دستگاه واقعی |
| ۲ | نمایش کد QR ورود | untested — فقط روی دستگاه واقعی |
| ۳ | ماندگاری نشست بعد از بستن و باز کردن اپ | untested — فقط روی دستگاه واقعی |
| ۴ | قفل VPN/پروکسی برای حساب واتساپ | untested — کد همان مسیر بقیه حساب‌هاست، ولی رفتار واقعی فقط روی دستگاه |
| ۵ | تست واحد round-trip + preset | untested — `android/test/whatsapp_web_test.dart` (روی این VM فلاتر نیست و اجرا نشده) |

**تست ورود واقعی با حساب کاربر ممکن نیست و «انجام‌نشده» اعلام می‌شود، نه موفق جعلی.**

---

## ۱۸. هاستینگ — معماری هاست‌شده نهایی (تکمیل‌شده ۲۰۲۶-۱۲-۰۲)

### ۱۸.۱ تصمیم کاربر و صداقت هاستینگ

دستور کاربر (۲۰۲۶-۱۲-۰۲ ~۰۲:۳۱): کل سیستم شورا روی زیرساخت هاست‌شده
اجرا شود، نه روی دستگاه کاربر و نه با API پولی و نه با نصب Ollama روی
کامپیوترش؛ گوشی/کامپیوتر فقط پیام می‌فرستند و نتیجه را نمایش می‌دهند؛
پردازش، ارکستراتور، Message Bus، دیتابیس، حافظه و تصمیم‌گیری سمت سرور
است؛ هزینه صفر الزامی (بدون VPS پولی، بدون GPU پولی، بدون API Key پولی،
بدون اشتراک).

**صداقت هاستینگ — تاییدشده با بررسی واقعی زیرساخت دستیار:**

> **سرور دستیار هاست دائمی نیست.** GPU ندارد؛ RAM آزاد حدود ۱۷۸ مگابایت
> از ۷٫۹ گیگ است؛ VM مرتب جایگزین می‌شود و سرویس‌ها متوقف می‌شوند؛ bus
> کاربری systemd در دسترس نیست؛ هیچ پورتی listen نمی‌کند و endpoint
> ورودی عمومی تضمین‌شده‌ای ندارد.

پیامد: در هیچ کد و سندی ادعای «هاست دائمی روی سرور من» نوشته نمی‌شود.
دیپلوی اصلی **Render رایگان** (`render.yaml`) یا **Fly.io رایگان**
(`fly.toml`) است؛ اجرای روی سرور دستیار فقط **best-effort** است
(`deploy/turkbot-council.service`، فقط `127.0.0.1`، `Restart=on-failure`،
با جایگزینی VM متوقف می‌شود). راهنمای کامل: `docs/COUNCIL_DEPLOY.md`.

پیامد فوری دستور توقف (تاریخی، همچنان معتبر): پیاده‌سازی مسیر اجرای
روی‌دستگاه (ProviderManager با کلید Meta روی گوشی به‌عنوان مسیر پیش‌فرض)
متوقف شده است؛ فایل `provider_manager.dart` که کامل شده نگه داشته
می‌شود (پاک نمی‌شود) و ممکن است سمت سرور استفاده شود؛ فایل‌های
`orchestrator.dart` و `message_bus.dart` اصلاً ساخته نشدند — دستور توقف
پیش از نوشتن هر خط کدی رسید (۰ خط) و چیزی برای پاک کردن نیست. ارائه‌دهنده
generic سازگار با OpenAI در `provider_manager.dart` فقط برای گزینه
«حالت مستقیم ابری» است که فقط با انتخاب صریح و قابل مشاهده کاربر فعال
می‌شود — هرگز پیش‌فرض یا پنهانی.

### ۱۸.۲ زنجیره رایگان پیش‌فرض — استنتاج سمت سرور

ترتیب ثابت؛ بک‌اند به‌ترتیب امتحان می‌کند و روی ۴۲۹/۴۰۲ به بعدی می‌رود
(§۱۸.۴). هیچ‌کدام از این‌ها کارت نمی‌خواهد.

| ترتیب | ارائه‌دهنده | مدل‌های پیش‌فرض | سقف رایگان (۲۰۲۶-۱۲-۰۲) |
|---|---|---|---|
| ۱ (اصلی) | **Groq** | `gpt-oss-120b` ،`gpt-oss-20b` ،`qwen3-32b` | ۲۰۰٬۰۰۰ توکن/روز **برای هر مدل** |
| ۲ | **Gemini** (Google AI Studio) | مدل‌های Gemini tier رایگان | رایگان دائمی؛ حدها برای هر پروژه متغیر است؛ **دسترسی از ایران با VPN موقع تحویل تست شود** |
| ۳ | **OpenRouter** (`:free`) | فقط مدل‌های با پسوند `:free` | ۵۰ درخواست/روز |
| ۴ | **Cloudflare Workers AI** | مدل‌های Workers AI | ۱۰٬۰۰۰ نورون/روز؛ نیازمند `CLOUDFLARE_ACCOUNT_ID` |
| ۵ (فقط fallback اضطراری) | **Pollinations** | — | بدون کلید؛ **۱ درخواست هر ۴۵ ثانیه** |

نکته‌ها:

- Groq موتور اصلی است چون سقف آن «برای هر مدل» است: با سه مدل،
  بودجه روزانه عملاً سه برابر یک مدل است (به ریاضی §۱۸.۶ نگاه کنید).
- Gemini tier رایگان دائمی دارد ولی حد دقیق آن در کنسول هر پروژه
  متفاوت است و از ایران ممکن است مسدود باشد — به همین دلیل رتبه دوم
  است، نه اول.
- Pollinations تنها گزینه بدون کلید است ولی به‌خاطر سقف ۱ درخواست در
  ۴۵ ثانیه، فقط وقتی همه چهارتای قبلی fail شدند استفاده می‌شود و هرگز
  مسیر اصلی نیست؛ جلسه‌ای که کامل روی Pollinations برود ~۲۷ دقیقه
  طول می‌کشد (§۱۸.۶).
- Meta Model API (`api.meta.ai/v1`) در این زنجیره نیست: سرویس پولی
  است و کلید آن (`dev.meta.ai`) جداگانه و فقط با دستور صریح کاربر
  استفاده می‌شود (§۷ و §۱۴ مورد ۱۴).

### ۱۸.۳ Ollama Cloud — فقط اختیاری، پولی، هرگز پیش‌فرض

- **برچسب: «پولی — به‌ازای هر توکن».** Ollama Cloud رایگان نیست:
  pay-as-you-go بدون اعتبار رایگان؛ مدل `glm-5.3-flash` به‌ازای هر
  میلیون توکن **$۰٫۱۵ ورودی / $۰٫۵۰ خروجی**.
- کلیدهای Ollama کاربر اعتباری/پولی‌اند و نباید به‌عنوان مسیر پیش‌فرض و
  بدون اطلاع او مصرف شوند.
- در بک‌اند فقط وقتی خوانده می‌شود که `COUNCIL_ENABLE_OLLAMA=true`
  باشد (پیش‌فرض `false` در `render.yaml` و `fly.toml`)؛ در فلاتر اگر
  ارائه‌دهنده Ollama اضافه شد، برچسب «پولی — به‌ازای هر توکن» روی آن
  می‌خورد. **تست کلیدهای Ollama کاربر تایید نشد** (اتصال به ollama.com
  برقرار نشد) و کلیدها هنوز تاییدنشده‌اند — موقع بیدار شدن کاربر باید
  تایید کند تا دوباره تست شوند.

### ۱۸.۴ failover و بودجه جداگانه هر ارائه‌دهنده

- **failover:** روی پاسخ **۴۲۹** (سهمیه/سقف نرخ) یا **۴۰۲** (اعتبار تمام
  شد) بک‌اند خودکار به ارائه‌دهنده بعدی زنجیره می‌رود؛ روی ۴۰۱ (کلید
  نامعتبر) failover نمی‌شود — کلید خراب است و باید در داشبورد اصلاح
  شود؛ روی ۴۰۰/۴۰۴ (مدل/endpoint نامعتبر) هم failover به ارائه‌دهنده
  بعدی نمی‌شود، بلکه خطا ثبت و به کاربر گزارش می‌شود.
- **بودجه جداگانه:** هر ارائه‌دهنده بودجه خودش را دارد و بودجه‌ها با هم
  جمع نمی‌شوند؛ سقف روزانه Groq با سقف OpenRouter قاطی نمی‌شود. وقتی
  زنجیره به ارائه‌دهنده بعدی می‌رسد، بودجه آن ارائه‌دهنده از صفر شروع
  می‌شود، نه از باقی‌مانده قبلی.
- **سقف جلسه:** بودجه جلسه (§۷، پیش‌فرض ۶۰٬۰۰۰ توکن ورودی+خروجی برای
  کل جلسه) همچنان اعمال می‌شود و مستقل از این است که توکن‌ها از کدام
  ارائه‌دهنده آمده‌اند؛ با عبور از ۸۰٪ هشدار، با رسیدن به ۱۰۰٪ جلسه
  متوقف و ناقص ذخیره می‌شود.

### ۱۸.۵ ریاضی شورا — یک کنفرانس کامل چقدر مصرف می‌کند؟

مبنای محاسبه (از تحقیق ۲۰۲۶-۱۲-۰۲): یک کنفرانس کامل **≈ ۳۶ فراخوانی**
و **≈ ۱۰۸٬۰۰۰ توکن ورودی** است (۵ دور بحث + رأی‌گیری + بررسی ناظر +
جمع‌بندی مدیر، برای اعضای شورا).

| ارائه‌دهنده | ظرفیت روزانه از این ریاضی | توضیح |
|---|---|---|
| Groq | **≈ ۵ کنفرانس/روز** | ۲۰۰٬۰۰۰ توکن/روز برای هر مدل؛ ۱۰۸٬۰۰۰ توکن ≈ ۱٫۸ کنفرانس برای یک مدل؛ با سه مدل ≈ ۵ کنفرانس |
| Gemini | متغیر | حد tier رایگان برای هر پروژه فرق می‌کند؛ عدد ثابت نمی‌شود — در کنسول پروژه خوانده شود |
| OpenRouter (`:free`) | **≈ ۱ کنفرانس/روز** | ۵۰ درخواست/روز ÷ ۳۶ فراخوانی ≈ ۱٫۴ |
| Cloudflare Workers AI | **≈ ۲–۴ کنفرانس/روز** | ۱۰٬۰۰۰ نورون/روز؛ مصرف نورون هر فراخوانی به مدل و طول ورودی بستگی دارد |
| Pollinations | **≈ ۲۷ دقیقه/کنفرانس** | ۳۶ فراخوانی × ۴۵ ثانیه = ۱٬۶۲۰ ثانیه؛ سقف زمانی، نه تعدادی |

نتیجه عملی: در یک روز عادی با زنجیره کامل، حدود **۵ تا ۸ کنفرانس کامل**
بدون هزینه ممکن است (Groq پنج‌تا + OpenRouter یکی + Cloudflare دو تا
چهارتا). اگر Groq به‌تنهایی تمام شد، زنجیره ادامه می‌دهد؛ کاربر هیچ‌وقت
با یک «تمام شد» خشک مواجه نمی‌شود مگر اینکه همه ارائه‌دهنده‌ها در یک
روز تمام شده باشند — آن وقت جلسه با پیام فارسی «سهمیه روزانه تمام شد،
فردا تلاش کنید» متوقف می‌شود، نه با پاسخ ساختگی.

### ۱۸.۶ ارائه‌دهنده‌های ردشده

| ارائه‌دهنده | دلیل رد (یک‌خطی) |
|---|---|
| Mistral | API رایگان حذف شد — دیگر tier رایگان ندارد |
| Hugging Face Inference | اعتبار رایگان حذف شد؛ فراخوانی بدون اعتبار ۴۰۲ می‌خورد |
| Together | حداقل $۱۵ شارژ اولیه لازم دارد — رایگان نیست |
| DeepInfra | tier رایگان ندارد — پیش از اولین استفاده کارت یا پیش‌پرداخت لازم است |
| Cerebras | فقط تریال است و کارت می‌خواهد |
| NVIDIA NIM | فقط ارزیابی است و ایران محروم است |
| DeepSeek | API رسمی tier رایگان ندارد — از اولین توکن پولی (prepaid) است |
| GitHub Models | فقط پیش‌نمایش عمومی برای نمونه‌سازی است؛ سقف مدل‌های خوب ۵۰ درخواست/روز و بدون SLA — یک کنفرانس کامل (≈۳۶ فراخوانی) تقریباً کل سهمیه روز را می‌خورد |

### ۱۸.۷ قرارداد API — ادغام شد (۲۰۲۶-۱۲-۰۲)

منبع اصلی و کامل: `backend/app/council/API_CONTRACT.md` — این بخش خلاصه آن است؛ اگر اختلافی بود، آن فایل ملاک است. Base همان بک‌اند FastAPI است؛ **پولینگ پایه است** (هر ۲ ثانیه `GET` جلسه) و SSE یک امتیاز اضافه است — اگر SSE خراب شد، پولینگ کار می‌کند. هیچ auth middleware نیست (روترهای موجود هم بازند)؛ فقط بکاپ وقتی `COUNCIL_ADMIN_TOKEN` ست شده باشد هدر `X-Admin-Token` می‌خواهد.

| Endpoint | شرح |
|---|---|
| `GET /council/health` | وضعیت کلی + هر ارائه‌دهنده (`configured`، `status`، `dailyUsed`/`dailyLimit`) |
| `POST /council/sessions` (۲۰۱) | ساخت جلسه؛ بدنه `title`، `message`، `agentIds?`، `settings` (`maxRounds` ۱–۵ پیش‌فرض ۵، `tokenBudget` پیش‌فرض ۶۰۰۰۰، `enableOllama` پیش‌فرض false) |
| `GET /council/sessions/{id}` | وضعیت کامل: `status`، `currentRound`، `messages`، `votes`، `summary` (۸ بخش)، `tokenUsage`، `isArchived` |
| `GET /council/sessions?archived=bool` | فهرست جلسه‌ها |
| `POST /council/sessions/{id}/messages` | پیام پیگیری؛ هدر اختیاری `Idempotency-Key` (ارسال دوباره همان کلید → `duplicate: true` بدون ذخیره دوم) |
| `POST /council/sessions/{id}/cancel` | لغو → `{"status":"cancelled"}` (idempotent) |
| `POST /council/sessions/{id}/archive` و `/restore` | آرشیو/بازیابی |
| `POST /council/sessions/{id}/resume` | فقط برای جلسه `interrupted`؛ ادامه از دور ذخیره‌شده → `{"status":"running"}` |
| `GET /council/sessions/{id}/events` | SSE (حداکثر ۳۰ ثانیه، `event: done/timeout`) — اختیاری |
| `POST /council/admin/backup` | کپی SQLite با timestamp؛ با Postgres ‏۵۰۱ می‌دهد |

**انحراف‌ها از قرارداد اولیه (عمدی و مستند):** (۱) وضعیت `interrupted` اضافه شد — جلسه‌ای که موقع ری‌استارت سرور `running` بود، `interrupted` می‌شود و با `/resume` ادامه می‌یابد؛ هرگز خودکار کامل یا خودکار ادامه داده نمی‌شود. (۲) لغو `cancelled` ذخیره می‌شود، نه `done`، و پیام «جلسه توسط کاربر لغو شد.» اضافه می‌شود. (۳) واحد `dailyUsed`/`dailyLimit` بر اساس ارائه‌دهنده فرق می‌کند: Groq توکن (۶۰۰٬۰۰۰)، Gemini درخواست (۲۵۰ تقریبی)، OpenRouter درخواست (۵۰)، Cloudflare درخواست (۱۵۰)، Pollinations درخواست (۱٬۹۲۰)، Ollama توکن (بدون سقف روزانه — پولی). (۴) سلامت هیچ‌وقت برای probe سهمیه مصرف نمی‌کند؛ `invalid_key` فقط بعد از 401/403 واقعی گزارش می‌شود.

**چرخه (مطابق قرارداد):** اعتبارسنجی → دور ۱ موازی (سقف ۳) → دورهای ۲ تا ۵ (توقف زودتر با «اجماع: بله») → رأی (`رأی: <نام>`، رأی به خود باطل، تساوی → رئیس شورا) → ناظر (حداکثر ۱ دور) → جمع‌بندی ۸بخشی مدیر → `done`. بودجه ۶۰٬۰۰۰ توکن، هشدار ۸۰٪، توقف سخت ۱۰۰٪. کلاینت فلاتر (`CouncilBackendClient`) همه endpointهای بالا را پیاده کرده و وضعیت `interrupted` را با دکمه «ادامه جلسه» پوشش می‌دهد.

### ۱۸.۸ فایل‌های دیپلوی

| فایل | نقش |
|---|---|
| `Dockerfile` (ریشه ریپو — از قبل بود) | ایمیج بک‌اند: `uvicorn backend.app.main:app` روی پورت ۸۰۰۰، وابستگی‌ها از `backend/requirements.txt`، بدون سکرت |
| `render.yaml` | Blueprint دیپلوی رایگان Render: سرویس وب + PostgreSQL رایگان (۹۰ روزه)، همه سکرت‌ها `sync: false` |
| `fly.toml` | دیپلوی رایگان Fly.io: ماشین shared-cpu-1x با ۲۵۶ مگابایت، SQLite روی volume یک‌گیگابایتی، سکرت‌ها فقط با `fly secrets set` |
| `deploy/turkbot-council.service` | unit فایل systemd برای اجرای best-effort روی سرور دستیار؛ `Restart=on-failure`، فقط `127.0.0.1`، کلیدها فقط از EnvironmentFile |
| `docs/COUNCIL_DEPLOY.md` | راهنمای قدم‌به‌قدم هر سه مسیر + جدول متغیرهای محیطی + «چه چیزی از کاربر لازم است» + تست دسترسی از ایران با VPN |

---

## ۱۹. وضعیت پس از پیاده‌سازی اولیه (۲۰۲۶-۱۲-۰۲، هماهنگ‌کننده)

- **کامل (ساختاری، بدون کامپایل/تست روی دستگاه):** فاز ۱ (همین سند)؛ مدل‌های شورا + `CouncilStore` + `CouncilKeyStore` + `AvatarService` + `CouncilAvatar`؛ `ProviderManager` با MetaProvider واقعی و Mock (۵۱۸ خط، رشته مدل‌ها `muse-spark-1.3` / `muse-wonder-1.0` / `muse-ember-1.0` از dev.meta.ai تأیید شد)؛ سه صفحه UI شورا + سکشن «شورا» در سایدبار؛ آواتار حساب‌ها + واتساپ وب با UA دسکتاپ؛ قانون جدید اعلان (خوانده‌شدن = حذف کامل، سیستمی/شورا بعد از ۱ دقیقه محو).
- **متوقف‌شده با دستور ۰۲:۳۱:** مسیر اجرای روی‌دستگاه. `orchestrator.dart` و `message_bus.dart` ساخته نشدند (۰ خط). نتیجه: دو صفحه UI شورا (`council_home_screen.dart` و `council_session_screen.dart`) به `CouncilOrchestrator` ارجاع می‌دهند و **تا وقتی ارکستراتور نیاید یا `_runSession` به کلاینت بک‌اند هاست‌شده وصل نشود، پروژه کامپایل نمی‌شود.** بقیه تغییرات (مدل‌ها، آواتار، واتساپ، اعلان، صفحه ایجنت‌ها، ویرایش مسنجر) مستقل از ارکستراتورند.
- **آرشیو جلسه پیاده نشد** (در مدل فیلدی ندارد)؛ فقط حذف جلسه با تأیید هست.
- **تست‌ها اجرا نشدند:** Flutter/Dart روی VM نیست؛ `dart analyze` و تست واحد فقط در CI قابل اجراست. تست واقعی جلسه، QR واتساپ، و محو ۱ دقیقه‌ای اعلان فقط روی دستگاه واقعی ممکن‌اند و همه untested هستند.
- **نکته‌های باز کوچک:** `_duplicate()` در `agent_chat_screen.dart` آواتار/desktopMode را کپی نمی‌کند؛ برچسب کاتالوگ در صفحه اپ‌ها هنوز «WhatsApp» است؛ `_openAnnouncementLink` در `messenger_screen.dart` حالا کد مرده است (فقط تعریف شده، صدا زده نمی‌شود).
- **قدم بعد:** معماری هاست‌شده نهایی (پس از نتیجه بررسی زیرساخت) — بک‌اند FastAPI موجود + هاست رایگان واقعی + استنتاج رایگان — و بعد اتصال `_runSession` به آن بک‌اند و تست‌ها.
