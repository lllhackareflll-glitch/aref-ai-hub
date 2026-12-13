import 'dart:async';

import 'package:flutter/material.dart';

/// Prominent official-site login notice (Aref 2026-12-14):
/// «لاگین از طریق سایت رسمی صورت می‌گیرد و هیچ خطری ندارد»
/// shown at every web entry / secretary / sign-in so users
/// log in stress-free. Auto-hides after 5 seconds (03:01).
class OfficialLoginNotice extends StatefulWidget {
  const OfficialLoginNotice({super.key});
  @override
  State<OfficialLoginNotice> createState() => _OfficialLoginNoticeState();
}

class _OfficialLoginNoticeState extends State<OfficialLoginNotice> {
  bool _visible = true;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _visible = false);
    });
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 350),
      child: !_visible
          ? const SizedBox.shrink()
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF14532D),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF22C55E)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.verified_user, color: Color(0xFF4ADE80)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'لاگین از طریق سایت رسمی صورت می‌گیرد و هیچ خطری ندارد — بدون استرس وارد شوید.',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.6),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
