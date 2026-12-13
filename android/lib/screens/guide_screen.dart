import 'package:flutter/material.dart';

import '../council/screens/council_guide_screen.dart';
import '../council/screens/council_home_screen.dart';
import '../widgets/verified_badge.dart';
import 'apps_screen.dart';
import 'license_screen.dart';
import 'notes_screen.dart';
import 'profile_screen.dart';
import 'purple_style.dart';
import 'support_screen.dart';

/// Full in-app guide (Persian, RTL, dark purple, matching style).
///
/// Two parts, no long wall of text:
/// 1. Step-by-step guides — tap a guide, walk its steps with
///    «بعدی» / «قبلی», and jump straight to the screen the guide
///    is about with its «برو به …» button.
/// 2. FAQ — accordion questions with short answers that point at
///    the part of the app they are about.
/// 3. A compact one-line-per-section overview of the rest of the
///    app (dashboard, activity, analytics, settings, …).
///
/// Reached from the dashboard ⋮ menu, from Settings, and from the
/// License screen. The short inline guide card on the dashboard
/// is kept separately; this is the complete version.
///
/// Support entry (added by another agent) is kept at the top:
/// the Support card + the «تماس با پشتیبانی» guide + its FAQ
/// entry. The 1-minute notification rule is kept in the FAQ
/// («اعلان بالای خانه کی محو می‌شود؟»).
/// Council details live in [CouncilGuideScreen]; this screen
/// links to it instead of repeating it.
///
/// The council's display name is «شورای مشاوره هوش مصنوعی»;
/// the old name is not used anywhere in this file. Council
/// titles carry the shared blue verified badge ([VerifiedBadge],
/// widgets/verified_badge.dart).
enum _GuideTarget {
  none,
  home,
  license,
  council,
  councilGuide,
  support,
  notes,
  profile,
  apps,
}

/// One «برو به …» button on a guide or under an FAQ answer.
class _GuideAction {
  const _GuideAction(this.label, this.target);
  final String label;
  final _GuideTarget target;
}

class _Guide {
  const _Guide({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.steps,
    this.actions = const [],
    this.verified = false,
  });
  final String title;
  final String subtitle;
  final IconData icon;
  final List<String> steps;
  final List<_GuideAction> actions;

  /// True when the title names the council: the title then shows
  /// the blue verified badge next to it.
  final bool verified;
}

class _Faq {
  const _Faq(this.question, this.answer,
      [this.action, this.verified = false]);
  final String question;
  final String answer;
  final _GuideAction? action;

  /// True when the question names the council: the question then
  /// shows the blue verified badge next to it.
  final bool verified;
}

/// Navigate to [target]. [popsForHome] is how many routes the
/// «home» action pops: 1 from the guide list / FAQ, 2 from
/// inside a step viewer (step viewer + guide list) so the user
/// lands back on the messenger home, where «افزودن حساب» and
/// «کنفرانس جدید» live.
void _goTo(BuildContext context, _GuideTarget target,
    {int popsForHome = 1}) {
  switch (target) {
    case _GuideTarget.none:
      break;
    case _GuideTarget.home:
      var count = 0;
      Navigator.of(context).popUntil((_) => count++ >= popsForHome);
      break;
    case _GuideTarget.license:
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LicenseScreen(
            // From the guide there is nothing to refresh; just
            // close the license screen after activation.
            onActivated: () => Navigator.of(context).pop(),
          ),
        ),
      );
      break;
    case _GuideTarget.council:
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => const CouncilHomeScreen()),
      );
      break;
    case _GuideTarget.councilGuide:
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => const CouncilGuideScreen()),
      );
      break;
    case _GuideTarget.support:
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SupportScreen()),
      );
      break;
    case _GuideTarget.notes:
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const NotesScreen()),
      );
      break;
    case _GuideTarget.profile:
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ProfileScreen()),
      );
      break;
    case _GuideTarget.apps:
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const AppsScreen()),
      );
      break;
  }
}

class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key});

  static const _guides = <_Guide>[
    _Guide(
      title: 'شروع و نصب',
      subtitle: 'نصب اپ و اولین ورود',
      icon: Icons.rocket_launch,
      steps: [
        'اپ را نصب کنید: در گوشی فایل APK و در کامپیوتر فایل EXE را نصب کنید.',
        'اپ را باز کنید؛ پلن رایگان همان روز ۳۰ دقیقه استفاده به شما می‌دهد.',
        'از صفحه خانه با «افزودن حساب» اولین حساب هوش مصنوعی‌تان را اضافه کنید.',
        'هر وقت گیر کردید، همین راهنما را از منوی ⋮ صفحه خانه باز کنید.',
      ],
    ),
    _Guide(
      title: 'اضافه کردن حساب',
      subtitle: 'Muse ،Grok ،ChatGPT و بقیه',
      icon: Icons.person_add,
      steps: [
        'به صفحه خانه برگردید و دکمه «افزودن حساب» را بزنید.',
        'سرویس را انتخاب کنید: Muse ،Grok ،ChatGPT یا «افزودن وب‌سایت» برای بقیه.',
        'نام حساب را بنویسید؛ برای وب‌سایت دستی فقط نام دامنه را بنویسید (مثلا Google.com) — https:// خودش اضافه می‌شود.',
        'در مرورگر داخلی همان حساب وارد شوید؛ هر حساب پروفایل جداگانه خودش را دارد و ورودش از حساب‌های دیگر جدا می‌ماند.',
        'با زدن روی کارت ایجنت، فضای کاری همان حساب باز می‌شود. از منوی ⋮ کارت می‌توانید نامش را ویرایش یا حساب را حذف کنید.',
      ],
      actions: [
        _GuideAction('بازگشت به خانه و افزودن حساب', _GuideTarget.home),
      ],
    ),
    _Guide(
      title: 'چت با ایجنت',
      subtitle: 'پیام بدهید و جواب را ثبت کنید',
      icon: Icons.chat_bubble_outline,
      steps: [
        'به صفحه خانه برگردید و روی کارت ایجنت بزنید تا فضای کاری‌اش باز شود.',
        'پیام‌تان را در کادر چت بنویسید؛ پیام از قبل در کادر چت سایت نوشته می‌شود — دکمه ارسال را خودتان در سایت می‌زنید.',
        'جواب ایجنت را کپی کنید و در اپ «ثبت پاسخ ایجنت» را بزنید؛ متن کپی‌شده از قبل پر شده است.',
        'پاسخ ثبت‌شده در تاریخچه چت می‌ماند و در آنالیز و فعالیت حساب می‌شود.',
      ],
      actions: [
        _GuideAction('بازگشت به خانه', _GuideTarget.home),
      ],
    ),
    _Guide(
      title: 'ساخت کنفرانس',
      subtitle: 'چند ایجنت روی یک پیام بحث می‌کنند',
      icon: Icons.groups,
      steps: [
        'به صفحه خانه برگردید و «کنفرانس جدید» را بزنید.',
        'موضوع و پیام کنفرانس را بنویسید.',
        'اعضا را انتخاب کنید (دست‌کم ۱ حساب). اگر هنوز حسابی ندارید، همان‌جا با «افزودن حساب» بسازید.',
        'پیام شما برای همه اعضا فرستاده می‌شود؛ پاسخ هر عضو را با «ثبت پاسخ عضو» وارد کنید.',
        'رای‌گیری کنید و نقش‌ها را مشخص کنید: مجری (اجرا می‌کند)، ناظر (نظارت می‌کند) و ریس (نتیجه نهایی با اوست)؛ بعد «شروع اجرا با مجری» را بزنید.',
      ],
      actions: [
        _GuideAction('بازگشت به خانه و ساخت کنفرانس', _GuideTarget.home),
      ],
    ),
    _Guide(
      title: 'فعال‌سازی لایسنس',
      subtitle: 'کلید TB- را وارد کنید',
      icon: Icons.key,
      steps: [
        'از ربات تلگرام @VPN5G_IRBot با دکمه «🔑 خرید لایسنس TurkBot» یک پلن بخرید (قیمت‌ها در قدم بعد و راهنمای خرید همین صفحه است).',
        'پلن‌ها: ۳۰ روزه ۱۵۰٬۰۰۰ تومان، ۹۰ روزه ۳۵۰٬۰۰۰، ۶ ماهه ۶۰۰٬۰۰۰ (پیشنهاد اصلی)، ۱ ساله ۱٬۰۰۰٬۰۰۰، دائمی ۲٬۵۰۰٬۰۰۰ تومان.',
        'کلید را به شکل TB-… تحویل می‌گیرید؛ کلید فقط روی یک دستگاه کار می‌کند — همان دستگاهی که موقع خرید اعلام کردید (گوشی یا کامپیوتر).',
        'در اپ به صفحه لایسنس بروید و کلید را در کادر وارد کنید.',
        '«فعال‌سازی» را بزنید؛ لایسنس تا تاریخ انقضایش معتبر است.',
        'کد خریداری‌شده روی همان گوشی قابل استفاده مجدد است؛ اگر از اپ بیرون رفتید و برگشتید، لایسنس دوباره خواسته نمی‌شود.',
      ],
      actions: [
        _GuideAction('برو به صفحه لایسنس', _GuideTarget.license),
      ],
    ),
    _Guide(
      title: 'فعال‌سازی شورای مشاوره هوش مصنوعی',
      subtitle: 'کد CB- را وارد کنید',
      icon: Icons.account_balance,
      verified: true,
      steps: [
        'به صفحه شورای مشاوره هوش مصنوعی بروید.',
        'از ربات تلگرام @VPN5G_IRBot با دکمه «🏛️ خرید کد شورا» پلن بخرید (قیمت‌ها در راهنمای خرید همین صفحه است).',
        'کد را به شکل CB-… تحویل می‌گیرید؛ کد ۳۰ روزه است و فقط روی همان دستگاه کار می‌کند.',
        'کد را در کادر فعال‌سازی صفحه شورا وارد کنید و «فعال‌سازی» را بزنید.',
        'شناسه دستگاه را از همان بخش فعال‌سازی کپی کنید و موقع خرید به ربات بدهید. اگر لایسنس فعال TurkBot دارید، بدون کد هم روزی ۱ جلسه شورای مشاوره هوش مصنوعی دارید.',
      ],
      actions: [
        _GuideAction('برو به صفحه شورا', _GuideTarget.council),
      ],
    ),
    _Guide(
      title: 'جلسه شورای مشاوره هوش مصنوعی',
      subtitle: 'بحث ۶ ایجنت، رای و جمع‌بندی',
      icon: Icons.forum,
      verified: true,
      steps: [
        'در صفحه شورای مشاوره هوش مصنوعی «ساخت جلسه جدید» را بزنید.',
        'موضوع جلسه را بنویسید و دست‌کم ۲ عضو انتخاب کنید.',
        'تعداد دورها را انتخاب کنید (پیش‌فرض ۱، تا ۵) و بودجه توکن (پیش‌فرض ۱۵٬۰۰۰).',
        '«ساخت جلسه» و بعد در اتاق جلسه «شروع جلسه» را بزنید تا بحث روی بک‌اند شروع شود.',
        'تا پایان بحث اتاق هر ۲ ثانیه به‌روز می‌شود؛ در پایان رای‌گیری و جمع‌بندی مدیر با ۸ بخش را می‌بینید.',
      ],
      actions: [
        _GuideAction('برو به صفحه شورا', _GuideTarget.council),
        _GuideAction('راهنمای کامل شورا', _GuideTarget.councilGuide),
      ],
    ),
    _Guide(
      title: 'خرید لایسنس و کد شورای مشاوره هوش مصنوعی از ربات',
      subtitle: 'ربات تلگرام @VPN5G_IRBot',
      icon: Icons.shopping_bag_outlined,
      verified: true,
      steps: [
        'ربات تلگرام @VPN5G_IRBot را باز کنید.',
        'برای لایسنس دکمه «🔑 خرید لایسنس TurkBot» و برای کد شورای مشاوره هوش مصنوعی دکمه «🏛️ خرید کد شورا» را بزنید.',
        'پلن را انتخاب کنید: لایسنس ۳۰ روزه ۱۵۰٬۰۰۰، ۹۰ روزه ۳۵۰٬۰۰۰، ۶ ماهه ۶۰۰٬۰۰۰ (پیشنهاد اصلی)، ۱ ساله ۱٬۰۰۰٬۰۰۰، دائمی ۲٬۵۰۰٬۰۰۰ تومان؛ کد شورای مشاوره هوش مصنوعی ماهانه ۱ جلسه در روز ۵۰۰٬۰۰۰، ۳ جلسه ۱٬۰۰۰٬۰۰۰، ۵ جلسه ۱٬۵۰۰٬۰۰۰، ۱۰ جلسه ۲٬۵۰۰٬۰۰۰ تومان.',
        'پرداخت را با کارت‌به‌کارت یا USDT انجام دهید.',
        'پیش از صدور بگویید کلید برای گوشی است یا کامپیوتر و شناسه دستگاه را بدهید (شناسه را از صفحه لایسنس یا بخش فعال‌سازی شورا کپی کنید).',
        'کد را تحویل بگیرید و در اپ فعالش کنید: لایسنس در صفحه لایسنس، کد شورای مشاوره هوش مصنوعی در صفحه شورا → فعال‌سازی.',
      ],
      actions: [
        _GuideAction('برو به صفحه لایسنس', _GuideTarget.license),
        _GuideAction('برو به صفحه شورا', _GuideTarget.council),
      ],
    ),
    _Guide(
      title: 'استفاده از یادداشت‌ها',
      subtitle: 'دفترچه شخصی، فقط روی دستگاه شما',
      icon: Icons.edit_note,
      steps: [
        'از منوی خانه کارت «یادداشت‌ها» را بزنید.',
        'با دکمه + یک یادداشت تازه بسازید؛ عنوان و متن را بنویسید.',
        'می‌توانید به یادداشت عکس هم اضافه کنید (دکمه عکس در ویرایشگر).',
        'یادداشت به‌صورت خودکار ذخیره می‌شود؛ همه یادداشت‌ها فقط روی همین دستگاه می‌مانند و به هیچ سروری فرستاده نمی‌شوند.',
      ],
      actions: [
        _GuideAction('برو به یادداشت‌ها', _GuideTarget.notes),
      ],
    ),
    _Guide(
      title: 'تماس با پشتیبانی',
      subtitle: 'واتساپ و روبیکا',
      icon: Icons.support_agent,
      steps: [
        'از همین راهنما دکمه «پشتیبانی» بالای صفحه یا از منوی خانه «پشتیبانی» را بزنید.',
        'واتساپ: +989117839401 (نام نمایشی Aref_5G) — پیام بدهید.',
        'روبیکا: شناسه Aref_5G.',
        'اینستاگرام فعلاً در دسترس نیست؛ شناسه پیج بعداً اضافه می‌شود. اگر لینک باز نشد، شماره یا شناسه کپی می‌شود تا خودتان پیام بدهید.',
      ],
      actions: [
        _GuideAction('برو به صفحه پشتیبانی', _GuideTarget.support),
      ],
    ),
    _Guide(
      title: 'واتساپ وب',
      subtitle: 'ورود با کد QR از گوشی',
      icon: Icons.chat,
      steps: [
        'از صفحه «اپ‌ها» گزینه «واتساپ وب» را وصل کنید؛ حالت دسکتاپ برای آن پیش‌فرض روشن است تا کد QR نشان داده شود.',
        'فیلترشکن را وصل کنید؛ در ایران بدون فیلترشکن واتساپ وب باز نمی‌شود. برای همین حساب «فقط با فیلترشکن باز شود» را روشن کنید.',
        'کد QR را با واتساپ گوشی‌تان اسکن کنید — از بخش دستگاه‌های متصل (Linked Devices) در واتساپ گوشی.',
        'نشست ورود در پروفایل جداگانه همین حساب می‌ماند؛ خروج فقط از داخل خود همان وب انجام می‌شود؛ در اپ دکمه خروج نیست.',
      ],
      actions: [
        _GuideAction('برو به صفحه اپ‌ها', _GuideTarget.apps),
      ],
    ),
    _Guide(
      title: 'عکس پروفایل',
      subtitle: 'عکس خودتان و ایجنت‌ها',
      icon: Icons.account_circle,
      steps: [
        'به صفحه پروفایل بروید.',
        'روی عکس پروفایل بزنید و یک عکس از گالری انتخاب کنید.',
        'عکس ذخیره می‌شود و در کارت پروفایل و جاهای دیگر اپ نشان داده می‌شود.',
      ],
      actions: [
        _GuideAction('برو به پروفایل', _GuideTarget.profile),
      ],
    ),
  ];

  static const _faqs = <_Faq>[
    _Faq(
      'چطور حساب اضافه کنم؟',
      'به صفحه خانه برگردید و «افزودن حساب» را بزنید؛ سرویس (Muse ،Grok ،ChatGPT یا وب‌سایت دستی) و نام را انتخاب کنید و در مرورگر داخلی همان حساب وارد شوید. هر حساب پروفایل جداگانه خودش را دارد.',
      _GuideAction('بازگشت به خانه', _GuideTarget.home),
    ),
    _Faq(
      'لایسنس را از کجا بخرم؟',
      'از ربات تلگرام @VPN5G_IRBot با دکمه «🔑 خرید لایسنس TurkBot»؛ پرداخت کارت‌به‌کارت یا USDT. پلن‌ها: ۳۰ روزه ۱۵۰٬۰۰۰، ۹۰ روزه ۳۵۰٬۰۰۰، ۶ ماهه ۶۰۰٬۰۰۰ (پیشنهاد اصلی)، ۱ ساله ۱٬۰۰۰٬۰۰۰، دائمی ۲٬۵۰۰٬۰۰۰ تومان. کلید را بعد در صفحه لایسنس وارد و فعال کنید.',
      _GuideAction('برو به صفحه لایسنس', _GuideTarget.license),
    ),
    _Faq(
      'کد شورای مشاوره هوش مصنوعی چیست و چطور فعالش کنم؟',
      'کد شورای مشاوره هوش مصنوعی (CB-…) دسترسی ماهانه به شورا می‌دهد: ۱ جلسه در روز ۵۰۰٬۰۰۰، ۳ جلسه ۱٬۰۰۰٬۰۰۰، ۵ جلسه ۱٬۵۰۰٬۰۰۰، ۱۰ جلسه ۲٬۵۰۰٬۰۰۰ تومان. از ربات با دکمه «🏛️ خرید کد شورا» بگیرید و در صفحه شورا → فعال‌سازی وارد کنید. دارنده لایسنس فعال TurkBot بدون کد هم روزی ۱ جلسه دارد؛ پلن رایگان به شورا دسترسی ندارد.',
      _GuideAction('برو به صفحه شورا', _GuideTarget.council),
      true,
    ),
    _Faq(
      'پلن رایگان چقدر است؟',
      'روزانه ۳۰ دقیقه، در یک پنجره پیوسته که از اولین باز کردن اپ در روز شروع می‌شود و با خروج از اپ متوقف نمی‌شود. هر روز ساعت ۱۲ شب ۳۰ دقیقه تازه شروع می‌شود؛ وقتی تمام شد اپ قفل می‌شود و اعلان می‌آید که پلن کی برمی‌گردد.',
    ),
    _Faq(
      'اگر لایسنسم کار نکرد چه کنم؟',
      'اول مطمئن شوید کلید را درست و کامل وارد کرده‌اید (TB-…) و روی همان دستگاهی هستید که کد را برایش خریده‌اید — هر کد به یک دستگاه بسته است. اگر خطا دیدید یک بار دیگر تلاش کنید؛ کد خریداری‌شده روی همان گوشی قابل استفاده مجدد است. اگر باز هم نشد، با پشتیبانی تماس بگیرید.',
      _GuideAction('برو به صفحه پشتیبانی', _GuideTarget.support),
    ),
    _Faq(
      'شورای مشاوره هوش مصنوعی چطور کار می‌کند و چند جلسه در روز دارم؟',
      'شما موضوع می‌نویسید؛ ۶ ایجنت (مدیر کل، رئیس شورا، ناظر ارشد، پژوهشگر، تحلیلگر، متخصص) چند دور بحث می‌کنند، رای می‌دهند و مدیر کل جمع‌بندی نهایی را با ۸ بخش می‌نویسد. تعداد جلسات روزانه به پلن کد شما بستگی دارد؛ با لایسنس فعال TurkBot روزی ۱ جلسه دارید و با پلن رایگان هیچ جلسه‌ای.',
      _GuideAction('راهنمای کامل شورا', _GuideTarget.councilGuide),
      true,
    ),
    _Faq(
      'بک‌اند شورای مشاوره هوش مصنوعی چیست و باید چه آدرسی بزنم؟',
      'بحث شورای مشاوره هوش مصنوعی روی یک بک‌اند هاست‌شده اجرا می‌شود و گوشی شما فقط پیام می‌فرستد و نتیجه را می‌بیند. آدرس پیش‌فرض https://nefrin2love.pythonanywhere.com از قبل در اپ تنظیم است و لازم نیست چیزی وارد کنید؛ فقط اگر آدرس عوض شد، از تنظیمات شورا قابل تغییر است.',
      null,
      true,
    ),
    _Faq(
      'چطور با پشتیبانی تماس بگیرم؟',
      'واتساپ +989117839401 یا روبیکا با شناسه Aref_5G. از صفحه پشتیبانی مستقیم به واتساپ یا روبیکا می‌رسید؛ اگر اپ باز نشد، شماره یا شناسه کپی می‌شود تا خودتان پیام بدهید.',
      _GuideAction('برو به صفحه پشتیبانی', _GuideTarget.support),
    ),
    _Faq(
      'یادداشت‌ها کجا ذخیره می‌شوند؟',
      'فقط روی همین دستگاه؛ یادداشت‌ها به هیچ سروری فرستاده نمی‌شوند و با حذف اپ از بین می‌روند.',
      _GuideAction('برو به یادداشت‌ها', _GuideTarget.notes),
    ),
    _Faq(
      'چطور عکس پروفایل عوض کنم؟',
      'به صفحه پروفایل بروید و روی عکس پروفایل بزنید؛ یک عکس از گالری انتخاب کنید تا ذخیره شود. عکس ایجنت‌های شورای مشاوره هوش مصنوعی هم از کارت هر ایجنت در صفحه شورا عوض می‌شود.',
      _GuideAction('برو به پروفایل', _GuideTarget.profile),
    ),
    _Faq(
      'اعلان بالای خانه کی محو می‌شود؟',
      'کارت اعلان در صفحه خانه ۱ دقیقه بعد از نمایش خودکار محو می‌شود؛ خواندن هم همان لحظه محوش می‌کند. برای دیدن دوباره‌اش به صفحه اعلان‌ها بروید.',
    ),
    _Faq(
      'کنفرانس با شورای مشاوره هوش مصنوعی چه فرقی دارد؟',
      'کنفرانس با حساب‌های خودتان (Muse ،Grok ،ChatGPT و…) در مرورگر داخلی اپ است و پیام و ثبت پاسخ دستی انجام می‌شود. شورای مشاوره هوش مصنوعی ۶ ایجنت مستقل خودش را دارد، بحث روی بک‌اند هاست‌شده خودکار اجرا می‌شود و پولی است (کد شورا یا لایسنس فعال).',
      null,
      true,
    ),
    _Faq(
      'لایسنس را هم روی گوشی هم کامپیوتر می‌توانم استفاده کنم؟',
      'نه. هر کلید به یک دستگاه بسته است؛ گوشی و کامپیوتر هر کدام کلید جدا می‌خواهند. موقع خرید بگویید کلید برای گوشی است یا کامپیوتر.',
    ),
    _Faq(
      'واتساپ وب باز نمی‌شود؟',
      'فیلترشکن باید وصل باشد؛ در ایران بدون فیلترشکن واتساپ وب باز نمی‌شود. بعد کد QR را با واتساپ گوشی‌تان از بخش دستگاه‌های متصل اسکن کنید.',
    ),
    _Faq(
      'منشی چیست و چطور فعالش کنم؟',
      'در منوی خانه بخش «منشی» را باز کن؛ برای هر وب کلید منشی را روشن کن و دستور و لحن را بنویس. منشی در پس‌زمینه فعال می‌ماند (حتی وقتی صفحه وب را ببندی، تا وقتی اپ باز است) و فقط پیام‌های ورودی را با لحن گفت‌وگوهای قبلی همان مخاطب پاسخ می‌دهد؛ پیام ارسالی خودت هرگز پاسخ نمی‌گیرد و پیام‌های پولی/کد/رمز نگه داشته می‌شوند. پاسخ‌ها با APIهای رایگان بدون کلید (Pollinations، JarvisClaw، Free.ai) با زنجیره پشتیبان ساخته می‌شوند و می‌توانی API خودت را هم دستی در همان صفحه اضافه کنی.',
    ),
    _Faq(
      'لاگین در وب‌ها امن است؟',
      'بله؛ لاگین از طریق سایت رسمی صورت می‌گیرد و هیچ خطری ندارد. ورود داخل خود سایت رسمی همان سرویس انجام می‌شود و نشست هر حساب در پروفایل جداگانه خودش می‌ماند. در اپ دکمه خروج نیست؛ خروج فقط از داخل خود همان وب انجام می‌شود.',
    ),
    _Faq(
      'اعلان پیام‌ها چطور کار می‌کند؟',
      'برای وب‌های پیام‌رسان واردشده، پیام ورودی جدید با نام فرستنده و متن پیام اعلان می‌شود؛ پیام ارسالی خودت اعلان نمی‌گیرد. اگر اعلانی نیامد، در صفحه اعلان‌ها بخش «وضعیت پایش پیام‌ها» دلیل را نشان می‌دهد. اپ باید باز بماند (در گوشی سرویس پس‌زمینه، در کامپیوتر کنار ساعت)؛ بستن کامل اپ پایش را متوقف می‌کند.',
    ),
    _Faq(
      'شورا تصویر هم تحلیل و تولید می‌کند؟',
      'در جلسه شورا با دکمه پیوست می‌توانی عکس بفرستی تا اعضا تحلیلش کنند. ساخت تصویر با دکمه ساخت تصویر و فقط بعد از تأیید خودت انجام می‌شود. ساخت ویدیو در حال حاضر پشتیبانی نمی‌شود (مدل‌های ویدیو پولی‌اند) و دکمه الکی برایش گذاشته نشده است. پیام‌های شورا قابل انتخاب و کپی‌اند و گزارش کامل جلسه از دکمه بالای صفحه قابل کپی است.',
    ),
    _Faq(
      'مصرف اینترنت ماهانه اپ را کجا ببینم؟',
      'در صفحه آمار، بخش «مصرف اینترنت ماهانه» مصرف این ماه و ماه‌های قبل (دریافت و ارسال) را نشان می‌دهد. در اندروید از شمارنده واقعی دستگاه خوانده می‌شود؛ در ویندوز شمارنده جداگانه اپ در دسترس نیست.',
    ),
    _Faq(
      'صفحه muse.ai می‌چرخد یا برنامه در ویندوز باز نمی‌شود؟',
      'اگر برنامه در ویندوز باز نمی‌شود و خطای WebView2 می‌دهد، Microsoft Edge WebView2 Runtime را نصب کنید (یا Microsoft Edge را نصب کنید که WebView2 همراهش است). اگر صفحه muse.ai می‌چرخد و تایم‌اوت می‌دهد، در تنظیمات فیلترشکن کامپیوتر حالت System Proxy یا TUN را روشن کنید.',
    ),
  ];

  /// One line per remaining app section (kept from the old
  /// long-form guide, condensed so the page stays scannable).
  static const _overview = <({String title, String line})>[
    (
      title: 'داشبورد (خانه)',
      line:
          'آمار واقعی حساب‌ها و کنفرانس‌ها، اقدامات سریع و فعالیت‌های اخیر.',
    ),
    (
      title: 'فعالیت',
      line:
          'لیست کارهای انجام‌شده با زمان هرکدام؛ با کشیدن به پایین تازه می‌شود.',
    ),
    (
      title: 'آنالیز (آمار)',
      line:
          'حساب‌ها به تفکیک سرویس، کنفرانس‌ها به تفکیک مرحله و نرخ موفقیت — همه از داده‌های واقعی شما.',
    ),
    (
      title: 'تنظیمات',
      line:
          'مرورگر خارجی پیش‌فرض، منطقه پیش‌فرض حساب‌های جدید، حذف همه حساب‌ها و بازنشانی تنظیمات.',
    ),
    (
      title: 'افزونه‌ها',
      line:
          'اسکریپت‌های جاوااسکریپت خودتان در مرورگر داخلی هر حساب اجرا می‌شوند؛ فقط اسکریپت‌هایی را فعال کنید که به آن‌ها اعتماد دارید.',
    ),
    (
      title: 'موقعیت جغرافیایی',
      line:
          'موقعیت نمایشی برای مرورگر داخلی؛ سایت‌ها این موقعیت را می‌بینند، نه موقعیت واقعی دستگاه.',
    ),
    (
      title: 'مجوزهای دستگاه',
      line:
          'دسترسی‌های دوربین و میکروفون و… که مرورگر داخلی برای تماس صوتی/تصویری لازم دارد.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت',
              onPressed: () => Navigator.pop(context),
            ),
            title: const Text('راهنمای TurkBot'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              // Support entry (kept from the earlier agent).
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const SupportScreen()),
                ),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 14),
                  decoration: PurpleStyle.glass(radius: 16),
                  child: const Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: PurpleStyle.accent,
                        child: Icon(Icons.support_agent,
                            color: Colors.white, size: 22),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                              'پشتیبانی',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'واتساپ و روبیکا — Aref_5G',
                              style: TextStyle(
                                color: PurpleStyle.labelText,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_left,
                          color: PurpleStyle.faintText, size: 18),
                    ],
                  ),
                ),
              ),
              PurpleStyle.sectionHeader('راهنمای قدم‌به‌قدم'),
              const SizedBox(height: 4),
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'روی هر راهنما بزنید و قدم‌به‌قدم جلو بروید؛ هر جا دکمه «برو به …» دیدید، مستقیم به همان صفحه می‌روید.',
                  style: TextStyle(
                    color: PurpleStyle.labelText,
                    fontSize: 13,
                    height: 1.7,
                  ),
                ),
              ),
              for (final g in _guides)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _GuideStepsScreen(guide: g),
                      ),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      decoration: PurpleStyle.glass(radius: 16),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor:
                                PurpleStyle.accent.withOpacity(0.2),
                            child: Icon(g.icon,
                                color: PurpleStyle.accent, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        g.title,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                    if (g.verified) ...[
                                      const SizedBox(width: 6),
                                      const VerifiedBadge(size: 18),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  g.subtitle,
                                  style: const TextStyle(
                                    color: PurpleStyle.labelText,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${g.steps.length} قدم',
                              style: const TextStyle(
                                color: PurpleStyle.labelText,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_left,
                              color: PurpleStyle.faintText, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              PurpleStyle.sectionHeader('سوال‌های پرتکرار'),
              const SizedBox(height: 12),
              for (final f in _faqs)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: PurpleStyle.glass(radius: 16),
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      dividerColor: Colors.transparent,
                    ),
                    child: ExpansionTile(
                      iconColor: PurpleStyle.accent,
                      collapsedIconColor: PurpleStyle.faintText,
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              f.question,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          if (f.verified) ...[
                            const SizedBox(width: 6),
                            const VerifiedBadge(size: 18),
                          ],
                        ],
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                              16, 0, 16, 12),
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.answer,
                                style: const TextStyle(
                                  color: PurpleStyle.titleText,
                                  fontSize: 13,
                                  height: 1.7,
                                ),
                              ),
                              if (f.action != null) ...[
                                const SizedBox(height: 10),
                                OutlinedButton.icon(
                                  onPressed: () => _goTo(
                                      context, f.action!.target),
                                  icon: const Icon(Icons.arrow_back,
                                      size: 16),
                                  label: Text(f.action!.label),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor:
                                        PurpleStyle.accent,
                                    side: const BorderSide(
                                        color: PurpleStyle.accent),
                                    shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              PurpleStyle.sectionHeader('بخش‌های اپ در یک نگاه'),
              const SizedBox(height: 12),
              for (final s in _overview)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: PurpleStyle.glass(radius: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.line,
                        style: const TextStyle(
                          color: PurpleStyle.titleText,
                          fontSize: 13,
                          height: 1.7,
                        ),
                      ),
                    ],
                  ),
                ),
              PurpleStyle.developerCredit(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Step-by-step viewer for one [_Guide]: «قدم X از N», the
/// current step, «قبلی» / «بعدی» navigation, and the guide's
/// «برو به …» buttons at the bottom.
class _GuideStepsScreen extends StatefulWidget {
  const _GuideStepsScreen({required this.guide});
  final _Guide guide;

  @override
  State<_GuideStepsScreen> createState() => _GuideStepsScreenState();
}

class _GuideStepsScreenState extends State<_GuideStepsScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final guide = widget.guide;
    final total = guide.steps.length;
    final isFirst = _index == 0;
    final isLast = _index == total - 1;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration:
            const BoxDecoration(gradient: PurpleStyle.pageGradient),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'بازگشت به فهرست راهنماها',
              onPressed: () => Navigator.pop(context),
            ),
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    guide.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (guide.verified) ...[
                  const SizedBox(width: 8),
                  const VerifiedBadge(size: 18),
                ],
              ],
            ),
          ),
          body: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: (_index + 1) / total,
                          backgroundColor:
                              Colors.white.withOpacity(0.12),
                          color: PurpleStyle.accent,
                          minHeight: 6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'قدم ${_index + 1} از $total',
                      style: const TextStyle(
                        color: PurpleStyle.labelText,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: PurpleStyle.glass(radius: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: PurpleStyle.accent,
                          child: Text(
                            '${_index + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Text(
                              guide.steps[_index],
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                height: 1.9,
                              ),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment:
                              MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < total; i++)
                              Container(
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 3),
                                width: i == _index ? 20 : 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: i == _index
                                      ? PurpleStyle.accent
                                      : Colors.white.withOpacity(0.25),
                                  borderRadius:
                                      BorderRadius.circular(4),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: isFirst
                            ? null
                            : () => setState(() => _index--),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(
                              color: PurpleStyle.faintText),
                          padding: const EdgeInsets.symmetric(
                              vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('قبلی'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: isLast
                            ? () => Navigator.pop(context)
                            : () => setState(() => _index++),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: PurpleStyle.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(isLast ? 'پایان' : 'بعدی'),
                      ),
                    ),
                  ],
                ),
                if (guide.actions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final a in guide.actions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OutlinedButton.icon(
                        onPressed: () => _goTo(
                          context,
                          a.target,
                          popsForHome: 2,
                        ),
                        icon: const Icon(Icons.arrow_back, size: 16),
                        label: Text(a.label),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: PurpleStyle.accent,
                          side: const BorderSide(
                              color: PurpleStyle.accent),
                          padding: const EdgeInsets.symmetric(
                              vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
