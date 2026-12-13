import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'purple_style.dart';

/// Support screen: WhatsApp + Rubika + Instagram contact cards.
///
/// WhatsApp: official brand glyph (assets/brand/whatsapp.png —
/// white glyph on transparent background) on the brand-green
/// #25D366 circle, opens https://wa.me/989117839401.
/// Rubika: NO official brand asset exists in the repo yet
/// (android/assets/brand/ has no rubika.png), so the Rubika row
/// uses a placeholder: a «ر» glyph on a Rubika-style red-pink
/// circle. Replace it with the real asset when the brand
/// identity work lands it. Opens https://rubika.ir/Aref_5G.
/// Instagram: official brand glyph (assets/brand/instagram.png —
/// white camera glyph on transparent background) on the
/// Instagram gradient disc. The handle is EMPTY for now (the
/// user said not to put the page in yet): the row shows
/// «به‌زودی» and tapping it only says the handle is not
/// registered yet. Fill [instagramHandle] below to activate
/// the link (https://www.instagram.com/<handle>/).
/// If an app/link cannot be opened, the contact is copied to
/// the clipboard and a Persian SnackBar explains it.
class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key});

  static const String supportName = 'Aref_5G';
  static const String whatsappNumber = '+989117839401';
  static const String whatsappUrl = 'https://wa.me/989117839401';
  static const String rubikaId = 'Aref_5G';
  static const String rubikaUrl = 'https://rubika.ir/Aref_5G';
  static const String telegramId = 'Aref_5G';
  static const String telegramUrl = 'https://t.me/Aref_5G';

  /// Instagram handle — EMPTY for now. The user said not to put
  /// the page in yet: fill this in when they give the handle and
  /// the Instagram card's link activates (it opens
  /// https://www.instagram.com/<handle>/). Do NOT guess a
  /// handle and do not fill it from memory — leave it empty
  /// until the user provides the real one.
  static const String instagramHandle = '';

  /// Open [url] in the external app/browser (same pattern as
  /// the rest of the app: url_launcher, externalApplication).
  /// Returns false when nothing could handle it.
  Future<bool> _openExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    try {
      return await launchUrl(uri,
          mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  Future<void> _copy(
      BuildContext context, String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<void> _openWhatsApp(BuildContext context) async {
    final opened = await _openExternal(whatsappUrl);
    if (!opened && context.mounted) {
      await _copy(context, whatsappNumber,
          'واتساپ باز نشد — شماره $whatsappNumber کپی شد.');
    }
  }

  Future<void> _openTelegram(BuildContext context) async {
    final opened = await _openExternal(telegramUrl);
    if (!opened && context.mounted) {
      await _copy(context, telegramId,
          'تلگرام باز نشد — شناسه $telegramId کپی شد.');
    }
  }

  Future<void> _openRubika(BuildContext context) async {
    final opened = await _openExternal(rubikaUrl);
    if (!opened && context.mounted) {
      await _copy(context, rubikaId,
          'روبیکا باز نشد — شناسه $rubikaId کپی شد.');
    }
  }

  /// Instagram: while [instagramHandle] is empty the card is a
  /// placeholder — tapping it only says the handle is not
  /// registered yet. Once the handle is filled in, the same
  /// handler opens https://www.instagram.com/<handle>/ with the
  /// usual external url_launcher pattern (and copies the handle
  /// if the link cannot be opened). No other change is needed
  /// to activate the link.
  Future<void> _openInstagram(BuildContext context) async {
    if (instagramHandle.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'شناسه پیج اینستاگرام هنوز ثبت نشده است.'),
          ),
        );
      }
      return;
    }
    final opened = await _openExternal(
        'https://www.instagram.com/$instagramHandle/');
    if (!opened && context.mounted) {
      await _copy(context, instagramHandle,
          'اینستاگرام باز نشد — شناسه $instagramHandle کپی شد.');
    }
  }

  Future<void> _copyInstagram(BuildContext context) async {
    if (instagramHandle.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'شناسه پیج اینستاگرام هنوز ثبت نشده است.'),
          ),
        );
      }
      return;
    }
    await _copy(
        context, instagramHandle, 'شناسه اینستاگرام کپی شد.');
  }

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
            title: const Text('پشتیبانی'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: PurpleStyle.glass(),
                child: const Text(
                  'برای راهنمایی، گزارش مشکل یا سوال درباره لایسنس، از یکی از راه‌های زیر با پشتیبانی در تماس باشید.',
                  style: TextStyle(
                    color: PurpleStyle.titleText,
                    fontSize: 14,
                    height: 1.7,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _supportRow(
                context: context,
                icon: _telegramIcon(),
                title: 'پشتیبانی تلگرام',
                subtitle: 'شناسه $telegramId',
                onTap: () => _openTelegram(context),
                onCopy: () => _copy(
                    context, telegramId, 'شناسه تلگرام کپی شد.'),
              ),
              const SizedBox(height: 12),
              _supportRow(
                context: context,
                icon: _whatsappIcon(),
                title: 'پشتیبانی واتساپ',
                subtitle: '$whatsappNumber • $supportName',
                onTap: () => _openWhatsApp(context),
                onCopy: () => _copy(context, whatsappNumber,
                    'شماره واتساپ کپی شد.'),
              ),
              const SizedBox(height: 12),
              _supportRow(
                context: context,
                icon: _rubikaIcon(),
                title: 'پشتیبانی روبیکا',
                subtitle: 'شناسه $rubikaId',
                onTap: () => _openRubika(context),
                onCopy: () => _copy(
                    context, rubikaId, 'شناسه روبیکا کپی شد.'),
              ),
              const SizedBox(height: 12),
              _supportRow(
                context: context,
                icon: _instagramIcon(),
                title: 'پشتیبانی اینستاگرام',
                subtitle: instagramHandle.isEmpty
                    ? 'به‌زودی — شناسه پیج بعداً اضافه می‌شود'
                    : 'instagram.com/$instagramHandle',
                onTap: () => _openInstagram(context),
                onCopy: () => _copyInstagram(context),
              ),
              const SizedBox(height: 24),
              PurpleStyle.developerCredit(),
            ],
          ),
        ),
      ),
    );
  }

  /// Official WhatsApp glyph (brand asset) on the brand-green
  /// circle. The asset is the white glyph on transparency, so
  /// it needs the green disc behind it to read as WhatsApp.
  Widget _telegramIcon() {
    return Container(
      width: 44, height: 44,
      decoration: const BoxDecoration(
        color: Color(0xFF229ED9), shape: BoxShape.circle),
      padding: const EdgeInsets.all(7),
      child: Image.asset('assets/brand/telegram.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) =>
            const Icon(Icons.send, color: Colors.white, size: 22)),
    );
  }

  Widget _whatsappIcon() {
    return Container(
      width: 44,
      height: 44,
      decoration: const BoxDecoration(
        color: Color(0xFF25D366),
        shape: BoxShape.circle,
      ),
      padding: const EdgeInsets.all(7),
      child: Image.asset(
        'assets/brand/whatsapp.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Icon(
          Icons.chat,
          color: Colors.white,
          size: 22,
        ),
      ),
    );
  }

  /// PLACEHOLDER Rubika icon — no official Rubika asset exists
  /// in android/assets/brand/ yet. A «ر» glyph on a
  /// Rubika-style red-pink disc; swap in the real asset
  /// (assets/brand/rubika.png) when brand identity lands it.
  Widget _rubikaIcon() {
    return Container(
      width: 44,
      height: 44,
      decoration: const BoxDecoration(
        color: Color(0xFFE91E63),
        shape: BoxShape.circle,
      ),
      child: const Center(
        child: Text(
          'ر',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
      ),
    );
  }

  /// Official Instagram glyph (brand asset:
  /// assets/brand/instagram.png — white camera glyph on
  /// transparency) on the Instagram gradient disc. The asset
  /// landed with the brand identity work; if it ever goes
  /// missing the errorBuilder falls back to a camera glyph on
  /// the same gradient.
  Widget _instagramIcon() {
    return Container(
      width: 44,
      height: 44,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            Color(0xFFFEDA75),
            Color(0xFFFA7E1E),
            Color(0xFFD62976),
            Color(0xFF962FBF),
            Color(0xFF4F5BD5),
          ],
        ),
      ),
      padding: const EdgeInsets.all(7),
      child: Image.asset(
        'assets/brand/instagram.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Icon(
          Icons.camera_alt,
          color: Colors.white,
          size: 22,
        ),
      ),
    );
  }

  /// One full-width glass contact card: icon, bold title,
  /// grey subtitle, copy button + «>» chevron on the edge.
  Widget _supportRow({
    required BuildContext context,
    required Widget icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required VoidCallback onCopy,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: PurpleStyle.glass(radius: 16),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: PurpleStyle.labelText,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy,
                  color: PurpleStyle.labelText, size: 18),
              tooltip: 'کپی',
              onPressed: onCopy,
            ),
            const Icon(Icons.chevron_left,
                color: PurpleStyle.faintText, size: 18),
          ],
        ),
      ),
    );
  }
}
