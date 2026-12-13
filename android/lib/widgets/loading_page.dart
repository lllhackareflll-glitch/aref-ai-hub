import 'package:flutter/material.dart';

/// Waiting page (صفحه انتظار, Aref 2026-12-14): shown during
/// app start, section entry and web load/login instead of a
/// blank/frozen screen. Center branding «T U R K   B O T» with
/// «(aref)» under it and «Loading ...» below — NO spinner.
/// progress bar at the bottom is the only motion cue.
class LoadingPage extends StatelessWidget {
  final String message;
  const LoadingPage({super.key, this.message = 'در حال بارگذاری…'});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1B1035), Color(0xFF05070F)],
          ),
        ),
        child: Column(
          children: [
            const Spacer(),
            const Text(
              'T U R K   B O T',
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: Colors.white,
                fontSize: 34,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '(aref)',
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: Color(0xFFFBBF24),
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 6,
              ),
            ),
            const SizedBox(height: 28),
            const Text(
              'Loading ...',
              textDirection: TextDirection.ltr,
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
            const Spacer(),
          ],
        ),
      ),
    );
  }
}

/// Inline loading (buttons/rows): same branding, no spinner.
class TurkLoading extends StatelessWidget {
  const TurkLoading({super.key});
  @override
  Widget build(BuildContext context) => const Text(
        'T U R K   B O T\n(aref)\nLoading ...',
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5),
      );
}
