import 'dart:async';

import 'package:flutter/material.dart';

/// Waiting page (صفحه انتظار, Aref 2026-12-14): exact centre
/// «T U R K   B O T» / «(aref)» / animated «Loading ...» with
/// 3D layered-shadow text. 1.1.75: expand + Center (the old
/// RTL Column sat shifted left on Aref's phone).
class LoadingPage extends StatefulWidget {
  final String message;
  const LoadingPage({super.key, this.message = 'در حال بارگذاری…'});

  @override
  State<LoadingPage> createState() => _LoadingPageState();
}

class _LoadingPageState extends State<LoadingPage> {
  int _dots = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      if (mounted) setState(() => _dots = (_dots + 1) % 4);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static const _depth = [
    Shadow(color: Color(0xFF7C3AED), offset: Offset(1, 1), blurRadius: 0),
    Shadow(color: Color(0xFF5B21B6), offset: Offset(2, 2), blurRadius: 0),
    Shadow(color: Color(0xFF3B0764), offset: Offset(3, 3), blurRadius: 0),
    Shadow(color: Colors.black54, offset: Offset(5, 6), blurRadius: 8),
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2A1650), Color(0xFF05070F)],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text(
                'T U R K   B O T',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2,
                  shadows: _depth,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '(aref)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFFBBF24),
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 6,
                  shadows: _depth,
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: 120,
                child: Text(
                  'Loading${'.' * _dots}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    shadows: _depth,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Web-section overlay (Aref 15:50): ONLY animated
/// «Loading ...» centred mid-screen, no branding lines.
class LoadingOnly extends StatefulWidget {
  const LoadingOnly({super.key});
  @override
  State<LoadingOnly> createState() => _LoadingOnlyState();
}

class _LoadingOnlyState extends State<LoadingOnly> {
  int _dots = 0;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      if (mounted) setState(() => _dots = (_dots + 1) % 4);
    });
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: Container(
          width: double.infinity,
          height: double.infinity,
          color: const Color(0xCC05070F),
          child: Center(
            child: SizedBox(
              width: 160,
              child: Text(
                'Loading${'.' * _dots}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  shadows: _LoadingPageState._depth,
                ),
              ),
            ),
          ),
        ),
      );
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
