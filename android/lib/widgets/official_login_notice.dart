import 'package:flutter/material.dart';

/// Prominent reassurance at login/secretary/web entry points
/// (1.1.70, Aref): login happens on the official site itself.
class OfficialLoginNotice extends StatelessWidget {
  const OfficialLoginNotice({super.key});
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF14532D),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF22C55E)),
      ),
      child: const Row(
        children: [
          Icon(Icons.verified_user, color: Color(0xFF22C55E)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'لاگین از طریق سایت رسمی صورت می‌گیرد و هیچ خطری ندارد — '
              'بدون استرس وارد شوید.',
              style: TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
