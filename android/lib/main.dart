import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'screens/dashboard_screen.dart';

void main() => runApp(const ArefAiHubApp());

class ArefAiHubApp extends StatelessWidget {
  const ArefAiHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AREF AI HUB',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF05070F),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD4AF37), // gold accent
          surface: Color(0xFF0E1526),
        ),
      ),
      home: const DashboardScreen(),
    );
  }
}
