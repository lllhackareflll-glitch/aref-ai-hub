import 'package:flutter/material.dart';
import '../../widgets/loading_page.dart';

import '../../services/remote_config_service.dart';
import '../../widgets/verified_badge.dart';
import '../council_plans.dart';
import 'council_home_screen.dart';

const Color _gold = Color(0xFFD4AF37);
const Color _bg = Color(0xFF05070F);
const Color _surface = Color(0xFF0E1526);

/// One line per role, shown next to the role label.
const Map<String, String> _roleLines = {
  'manager':
      'مدیر کل — بحث را هدایت می‌کند و در پایان جمع‌بندی نهایی را با ۸ بخش می‌نویسد.',
  'chief':
      'رئیس شورا — از روند بحث مراقبت می‌کند و در پایان مشخص می‌کند چه کسی اجرا کند، چه کسی ناظر باشد و چه کسی رهبری کند.',
  'supervisor':
      'ناظر ارشد — کیفیت، انصاف و درستی بحث را بررسی می‌کند و خطاها را گوشزد می‌کند.',
  'researcher': 'پژوهشگر — اطلاعات، منابع و زاویه‌های تازه را به بحث می‌آورد.',
  'analyst': 'تحلیلگر — داده‌ها و گزینه‌ها را می‌سنجد و نقاط قوت و ضعف هر گزینه را می‌گوید.',
  'specialist': 'عضو متخصص — نظر تخصصی در حوزه خودش می‌دهد.',
};

/// In-app guide for شورای مشاوره هوش مصنوعی (Persian, RTL).
///
/// Static content + live plan prices only. No backend calls: the
/// prices come from [RemoteConfigService.fetchCouncilPlans], which
/// returns the hardcoded approved fallback whenever the online
/// fetch fails.
class CouncilGuideScreen extends StatefulWidget {
  const CouncilGuideScreen({super.key});

  @override
  State<CouncilGuideScreen> createState() => _CouncilGuideScreenState();
}

class _CouncilGuideScreenState extends State<CouncilGuideScreen> {
  Map<String, CouncilPlan> _plans = CouncilPlans.fallback;
  bool _plansOnline = false;
  bool _loadingPlans = true;

  @override
  void initState() {
    super.initState();
    _loadPlans();
  }

  Future<void> _loadPlans() async {
    final plans = await RemoteConfigService.fetchCouncilPlans();
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _plansOnline = RemoteConfigService.lastCouncilPlansOnline;
      _loadingPlans = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                'راهنمای شورای مشاوره هوش مصنوعی',
                style: TextStyle(
                    color: _gold, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SizedBox(width: 6),
            VerifiedBadge(size: 16),
          ],
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _section(
            'شورای مشاوره هوش مصنوعی چیست؟',
            'شورای مشاوره هوش مصنوعی یک شورای چندایجنتی است: شما یک موضوع می‌نویسید، شش ایجنت مستقل درباره آن بحث می‌کنند، رأی می‌دهند و مدیر کل در پایان جمع‌بندی نهایی را می‌نویسد — با مشخص شدن مجری، ناظر و رئیس. اختلاف‌نظرها حفظ می‌شوند و به اجماع مصنوعی تبدیل نمی‌شوند. بحث روی بک‌اند هاست‌شده اجرا می‌شود؛ گوشی شما فقط پیام می‌فرستد و نتیجه را می‌بیند.',
            verifiedBadge: true,
          ),
          _section(
            'ایجنت‌های شورا',
            null,
            children: [
              for (final role in const [
                'manager',
                'chief',
                'supervisor',
                'researcher',
                'analyst',
                'specialist',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('• ',
                          style: TextStyle(color: _gold, fontSize: 15)),
                      Expanded(
                        child: RichText(
                          text: TextSpan(
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 14),
                            children: [
                              TextSpan(
                                text:
                                    '${councilRoleLabels[role] ?? role} — ',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              TextSpan(
                                  text: _roleLines[role]!
                                      .split(' — ')
                                      .skip(1)
                                      .join(' — ')),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              const Text(
                'از کارت هر ایجنت در صفحه شورا می‌توانید نام، نقش، مدل و عکس آن را عوض کنید؛ از «مدیریت ایجنت‌ها» هم می‌توانید ایجنت جدید بسازید یا حذف کنید (مدیر کل قابل حذف نیست).',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
          _section(
            'پلن‌ها و قیمت‌ها',
            'شورا پولی است و پلن رایگان به آن دسترسی ندارد. هر پلن ماهانه (۳۰ روزه) است و تعداد جلسات روزانه را مشخص می‌کند:',
            children: [
              if (_loadingPlans)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: TurkLoading(),
                )
              else ...[
                Text(
                  _plansOnline
                      ? 'قیمت به‌روز'
                      : 'قیمت‌های داخلی (به‌روزرسانی آنلاین فعلاً در دسترس نیست)',
                  style: TextStyle(
                    color:
                        _plansOnline ? Colors.greenAccent : Colors.white54,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
                for (final code in CouncilPlans.planOrder)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            CouncilPlans.planDisplayName(code),
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        Text(
                          _plans[code]?.priceText ??
                              CouncilPlans.fallback[code]!.priceText,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(width: 6),
                        const Text('۳۰ روزه',
                            style: TextStyle(
                                color: Colors.white38, fontSize: 12)),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                const Text(
                  'دارنده لایسنس فعال TurkBot بدون کد شورا، روزی ۱ جلسه دارد.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ],
          ),
          _section(
            'فعال‌سازی با کد',
            '۱. در صفحه شورا روی «خرید کد از ربات» بزنید؛ ربات تلگرام با شناسه دستگاه شما باز می‌شود.\n'
            '۲. در ربات پلن را انتخاب کنید و کد را بگیرید. کد فقط روی همین دستگاه کار می‌کند — گوشی و کامپیوتر هر کدام کد جدا می‌خواهند.\n'
            '۳. کد را (به شکل CB-XXXX-XXXX-XXXX) در کادر فعال‌سازی صفحه شورا وارد کنید و «فعال‌سازی» را بزنید.\n'
            '۴. کد خریداری‌شده روی همین گوشی قابل استفاده مجدد است؛ اگر دستگاه را عوض کنید کد جدید لازم است.\n'
            'شناسه دستگاه در همان بخش فعال‌سازی قابل کپی است تا به ربات بدهید.',
          ),
          _section(
            'شروع یک جلسه',
            '۱. در صفحه شورا «ساخت جلسه جدید» را بزنید.\n'
            '۲. موضوع جلسه را بنویسید و دست‌کم ۲ عضو انتخاب کنید.\n'
            '۳. تعداد دورها (پیش‌فرض ۱، تا ۵) و بودجه توکن (پیش‌فرض ۱۵٬۰۰۰) را انتخاب کنید.\n'
            '۴. «ساخت جلسه» را بزنید و در اتاق جلسه «شروع جلسه» را بزنید تا بحث روی بک‌اند شروع شود.\n'
            '۵. تا پایان بحث، اتاق هر ۲ ثانیه به‌روز می‌شود؛ می‌توانید پیام تازه برای دور بعد بفرستید و در پایان گزارش کامل را ببینید.',
          ),
          _section(
            'سهمیه روزانه',
            'سهمیه هر پلن در ساعت ۱۲ شب (نیمه‌شب محلی گوشی) تازه می‌شود. مثلاً با پلن ۳ جلسه در روز، هر روز ۳ جلسه می‌توانید شروع کنید و استفاده‌نشده به روز بعد منتقل نمی‌شود. فقط جلسه‌ای سهمیه مصرف می‌کند که واقعاً روی بک‌اند شروع شده باشد؛ ساختن جلسه یا شروع ناموفق سهمیه نمی‌خورد.',
          ),
          _section(
            'وقتی سهمیه تمام شد چه می‌شود؟',
            'دکمه «ساخت جلسه جدید» غیرفعال می‌شود و پیام می‌بینید که سهمیه امروز تمام شده است. جلسات قبلی را همچنان می‌توانید باز کنید و بخوانید. فردا ساعت ۱۲ شب سهمیه تازه می‌گیرید؛ اگر به جلسه بیشتری نیاز دارید پلن بالاتر بگیرید.',
          ),
          _section(
            'چرا جلسات پولی کم‌مصرف‌اند؟',
            'جلسات پولی به‌صورت پیش‌فرض فقط ۱ دور بحث دارند و بودجه توکن ۱۵٬۰۰۰ — پس هر جلسه ارزان می‌ماند. اگر بحث عمیق‌تری می‌خواهید، هنگام ساخت جلسه دورها را تا ۵ و بودجه را تا ۳۰٬۰۰۰ بالا ببرید؛ ولی هر دور و هر توکن اضافه، هزینه جلسه را بیشتر می‌کند.',
          ),
          _section(
            'پرسش‌های پرتکرار',
            null,
            children: [
              _faq(
                'پلن رایگان می‌تواند از شورا استفاده کند؟',
                'نه. شورا فقط با کد فعال‌سازی شورا یا لایسنس فعال TurkBot کار می‌کند؛ پلن رایگان به شورا دسترسی ندارد.',
              ),
              _faq(
                'اگر لایسنس TurkBot خریده‌ام چه؟',
                'با لایسنس فعال، بدون کد شورا روزی ۱ جلسه شورا دارید. برای جلسات بیشتر در روز، کد شورا بگیرید.',
              ),
              _faq(
                'کد منقضی شد چه کار کنم؟',
                'کدهای شورا ۳۰ روزه‌اند. بعد از انقضا باید از ربات کد تازه بگیرید؛ کد قدیمی قابل تمدید نیست.',
              ),
              _faq(
                'کد را روی دستگاه دیگری هم می‌توانم استفاده کنم؟',
                'نه. کد به دستگاه شما بسته است و فقط روی همان دستگاه کار می‌کند. برای دستگاه دیگر باید از روی همان دستگاه کد جدا بگیرید.',
              ),
              _faq(
                'آدرس بک‌اند را کجا وارد کنم؟',
                'در صفحه شورا، بخش «بک‌اند شورا (هاست‌شده)»؛ همان‌جا «ذخیره آدرس بک‌اند» و «تست سلامت بک‌اند» را هم دارید. در اتاق جلسه هم از «تنظیم بک‌اند» می‌توانید آدرس را عوض کنید.',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _section(String title, String? body,
      {List<Widget>? children, bool verifiedBadge = false}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (verifiedBadge)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: _gold,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                const VerifiedBadge(size: 16),
              ],
            )
          else
            Text(
              title,
              style: const TextStyle(
                color: _gold,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          const SizedBox(height: 8),
          if (body != null)
            Text(
              body,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          if (children != null) ...children,
        ],
      ),
    );
  }

  Widget _faq(String question, String answer) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            answer,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
