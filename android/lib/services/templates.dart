import 'package:flutter/material.dart';

import '../models/account.dart';
import '../models/conference.dart';
import 'api_client.dart';

/// A free, ready-made agent template. One tap reviews it and
/// creates a REAL agent (an account of [provider] with [model]
/// and [instructions]) — never a placeholder. All templates are
/// free and work with the services the user is already logged
/// into; a template never requires a purchase.
class AgentTemplate {
  final String id;
  final String name;
  final String description;
  final String provider; // provider slug (see provider_urls.dart)
  final String model; // model display name, or '' for the default
  final String instructions; // the agent's job, in Persian
  final IconData icon;
  final int color; // ARGB, avatar colour for the created agent

  const AgentTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.provider,
    this.model = '',
    required this.instructions,
    required this.icon,
    required this.color,
  });
}

/// Ready-made agent templates (all free).
const List<AgentTemplate> agentTemplates = [
  AgentTemplate(
    id: 'personal-assistant',
    name: 'دستیار شخصی',
    description: 'کارهای روزمره، یادآوری و برنامه‌ریزی روزانه',
    provider: 'muse',
    instructions:
        'دستیار شخصی من هستی: کارهای روزانه را مرتب کن، یادآوری بده و برنامه روز را بچین.',
    icon: Icons.person_outline,
    color: 0xFF8B5CF6,
  ),
  AgentTemplate(
    id: 'writer',
    name: 'نویسنده',
    description: 'نوشتن متن، کپشن و مقاله به فارسی روان',
    provider: 'chatgpt',
    instructions:
        'نویسنده من هستی: متن‌های فارسی روان، کپشن اینستاگرام و مقاله بنویس؛ لحن صمیمی و درست.',
    icon: Icons.edit_outlined,
    color: 0xFF60A5FA,
  ),
  AgentTemplate(
    id: 'programmer',
    name: 'برنامه‌نویس',
    description: 'نوشتن و رفع اشکال کد',
    provider: 'claude',
    instructions:
        'برنامه‌نویس من هستی: کد بنویس، اشکال کد را پیدا و رفع کن و هر تغییر را قدم‌به‌قدم توضیح بده.',
    icon: Icons.code,
    color: 0xFF34D399,
  ),
  AgentTemplate(
    id: 'support',
    name: 'پشتیبانی مشتری',
    description: 'پاسخ به پیام‌ها و پیگیری درخواست‌ها',
    provider: 'chatgpt',
    instructions:
        'مسئول پشتیبانی هستی: به پیام مشتری‌ها مودبانه و کامل پاسخ بده و درخواست‌ها را پیگیری کن.',
    icon: Icons.headset_mic_outlined,
    color: 0xFF14B8A6,
  ),
  AgentTemplate(
    id: 'sales',
    name: 'فروش و پیگیری',
    description: 'پیگیری مشتری، پیشنهاد و فروش',
    provider: 'gmail',
    instructions:
        'مسئول فروش هستی: مشتری‌ها را پیگیری کن، پیشنهاد بده و فروش‌ها را ثبت کن.',
    icon: Icons.trending_up,
    color: 0xFFF59E0B,
  ),
  AgentTemplate(
    id: 'telegram-guard',
    name: 'نگهبان تلگرام',
    description: 'مدیریت تلگرام و پاسخ به پیام‌ها',
    provider: 'telegram',
    instructions:
        'نگهبان تلگرام من هستی: پیام‌ها را مدیریت کن و طبق تنظیم به آن‌ها پاسخ بده.',
    icon: Icons.shield_outlined,
    color: 0xFF60A5FA,
  ),
  AgentTemplate(
    id: 'instagram-manager',
    name: 'مدیر اینستاگرام',
    description: 'مدیریت پیج، پست و دایرکت اینستاگرام',
    provider: 'instagram',
    instructions:
        'مدیر اینستاگرام من هستی: پست‌ها و دایرکت را مدیریت کن و ایده محتوا بده.',
    icon: Icons.camera_alt_outlined,
    color: 0xFFF472B6,
  ),
  AgentTemplate(
    id: 'researcher',
    name: 'پژوهشگر',
    description: 'جست‌وجو، خلاصه و تحقیق',
    provider: 'perplexity',
    instructions:
        'پژوهشگر من هستی: موضوع را جست‌وجو کن، منابع را خلاصه کن و نتیجه را فارسی و دقیق بگو.',
    icon: Icons.search,
    color: 0xFFA78BFA,
  ),
  AgentTemplate(
    id: 'bookkeeper',
    name: 'حسابدار',
    description: 'ثبت دخل و خرج و جدول مالی',
    provider: 'sheets',
    instructions:
        'حسابدار من هستی: دخل و خرج را ثبت کن و جدول مالی را به‌روز نگه دار.',
    icon: Icons.table_chart_outlined,
    color: 0xFF34D399,
  ),
  AgentTemplate(
    id: 'video-maker',
    name: 'سازنده ویدیو',
    description: 'ایده و ساخت ویدیو با گوگل فلو',
    provider: 'flow',
    instructions:
        'سازنده ویدیوی من هستی: ایده ویدیو بده و با گوگل فلو ویدیو بساز.',
    icon: Icons.movie_outlined,
    color: 0xFFF87171,
  ),
  AgentTemplate(
    id: 'translator',
    name: 'مترجم',
    description: 'ترجمه دقیق فارسی و انگلیسی',
    provider: 'gemini',
    instructions:
        'مترجم من هستی: متن را دقیق و روان بین فارسی و انگلیسی ترجمه کن.',
    icon: Icons.translate,
    color: 0xFF60A5FA,
  ),
  AgentTemplate(
    id: 'content-planner',
    name: 'برنامه‌ریز محتوا',
    description: 'تقویم محتوا و ایده پست',
    provider: 'docs',
    instructions:
        'برنامه‌ریز محتوای من هستی: تقویم محتوا بچین و ایده پست بده.',
    icon: Icons.calendar_month_outlined,
    color: 0xFFF59E0B,
  ),
];

/// A free, ready-made conference (group) template. One tap
/// pre-fills a real conference room (title + brief); the user
/// picks the members and creates it — never a placeholder.
class ConferenceTemplate {
  final String id;
  final String name;
  final String description;
  final String brief;
  final List<String> suggestedProviders; // providers to look for members in
  final IconData icon;
  final int color;

  const ConferenceTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.brief,
    this.suggestedProviders = const [],
    required this.icon,
    required this.color,
  });
}

/// Ready-made conference templates (all free).
const List<ConferenceTemplate> conferenceTemplates = [
  ConferenceTemplate(
    id: 'code-review',
    name: 'بازبینی کد',
    description: 'چند ایجنت کد را بازبینی می‌کنند و بهترین نسخه را انتخاب می‌کنند',
    brief:
        'کد زیر را بازبینی کنید: اشکال‌ها، مشکلات امنیتی و بهبودها را بگویید و در پایان بهترین نسخه را پیشنهاد بدهید.',
    suggestedProviders: ['claude', 'chatgpt', 'cursor'],
    icon: Icons.code,
    color: 0xFF34D399,
  ),
  ConferenceTemplate(
    id: 'content-planning',
    name: 'برنامه‌ریزی محتوا',
    description: 'ایده و تقویم محتوا برای هفته آینده',
    brief:
        'برای هفته آینده برنامه محتوا بچینید: موضوع هر روز، کپشن و بهترین زمان انتشار را پیشنهاد بدهید.',
    suggestedProviders: ['chatgpt', 'gemini', 'docs'],
    icon: Icons.calendar_month_outlined,
    color: 0xFFF59E0B,
  ),
  ConferenceTemplate(
    id: 'weekly-sales',
    name: 'بررسی فروش هفتگی',
    description: 'مرور فروش هفته و پیشنهاد هفته بعد',
    brief:
        'فروش این هفته را بررسی کنید: چه چیزی خوب پیش رفت، چه چیزی نه، و برای هفته بعد چه کار کنیم؟',
    suggestedProviders: ['gmail', 'sheets', 'chatgpt'],
    icon: Icons.trending_up,
    color: 0xFF60A5FA,
  ),
  ConferenceTemplate(
    id: 'weekly-planning',
    name: 'برنامه‌ریزی هفتگی',
    description: 'چیدن کارهای هفته آینده',
    brief:
        'کارهای هفته آینده را اولویت‌بندی کنید و برای هر روز برنامه بچینید.',
    suggestedProviders: ['muse', 'chatgpt'],
    icon: Icons.event_note_outlined,
    color: 0xFF8B5CF6,
  ),
  ConferenceTemplate(
    id: 'buy-decision',
    name: 'تصمیم‌گیری خرید',
    description: 'مقایسه گزینه‌ها و انتخاب بهترین خرید',
    brief:
        'گزینه‌های خرید را مقایسه کنید: قیمت، کیفیت و ارزش هر کدام را بگویید و بهترین را انتخاب کنید.',
    suggestedProviders: ['perplexity', 'chatgpt', 'gemini'],
    icon: Icons.shopping_cart_outlined,
    color: 0xFF14B8A6,
  ),
  ConferenceTemplate(
    id: 'brainstorm',
    name: 'طوفان فکری',
    description: 'ایده‌های تازه برای یک موضوع',
    brief:
        'برای این موضوع تا جای ممکن ایده تازه بدهید؛ بعد بهترین سه ایده را انتخاب کنید.',
    suggestedProviders: ['muse', 'chatgpt', 'gemini', 'claude'],
    icon: Icons.lightbulb_outline,
    color: 0xFFF472B6,
  ),
];

/// Creates a REAL agent account from a template (via ApiClient,
/// so it works with or without a backend, like any manual add).
/// [name] overrides the template name when the user edits it.
Future<AgentAccount> createAgentFromTemplate(
  ApiClient api,
  AgentTemplate template, {
  String? name,
  bool requireVpn = false,
}) async {
  final account = await api.createAccount(
    template.provider,
    (name ?? template.name).trim(),
    requireVpn: requireVpn,
  );
  final withDetails = account.copyWith(
    model: template.model.isEmpty ? null : template.model,
    avatarColor: template.color,
    instructions: template.instructions,
  );
  await api.updateAccount(withDetails);
  return withDetails;
}

/// Builds a REAL (unsaved) conference room from a template.
/// The caller picks the members (suggested from
/// [ConferenceTemplate.suggestedProviders]) and saves it with
/// ApiClient.saveConference.
ConferenceRoom roomFromTemplate(ConferenceTemplate template) {
  return ConferenceRoom(
    id: 'conf-${DateTime.now().millisecondsSinceEpoch}',
    title: template.name,
    brief: template.brief,
    memberIds: const [],
  );
}
