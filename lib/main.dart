import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/theme/app_theme.dart';
import 'features/home/home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';

Future<Widget> _resolveInitialScreen() async {
  final prefs = await SharedPreferences.getInstance();
  final completed = prefs.getBool('onboarding_completed') ?? false;
  if (completed) {
    final results = await [
      Permission.camera,
      Permission.locationWhenInUse,
      Permission.microphone,
    ].request();
    final allGranted = results.values.every((s) => s.isGranted);
    if (allGranted) return const HomeScreen();
  }
  return const OnboardingScreen();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    // .env eksik/boşsa uygulama çökmesin; servisler boş anahtarı zaten ele alıyor.
    await dotenv.load(fileName: '.env', isOptional: true);
  } catch (e) {
    debugPrint('[ENV] .env yüklenemedi: $e');
  }
  final home = await _resolveInitialScreen();
  runApp(ProviderScope(child: GorenGozApp(home: home)));
}

class GorenGozApp extends StatelessWidget {
  const GorenGozApp({super.key, required this.home});
  final Widget home;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gören Göz',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: home,
    );
  }
}
