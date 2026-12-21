import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'services/notification_service.dart';
import 'ui/dashboard_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await NotificationService.instance.initialize();
  runApp(const ProviderScope(child: OpenQiaraApp()));
}

class OpenQiaraApp extends StatelessWidget {
  const OpenQiaraApp({super.key});

  @override
  Widget build(BuildContext context) {
    const accentBlue = Color(0xFF7B93FF);
    const darkBg = Color(0xFF11131A);
    const darkSurface = Color(0xFF191C26);
    const darkBorder = Color(0xFF282D3D);

    final lightScheme = ColorScheme.fromSeed(
      seedColor: Colors.blueGrey,
      primary: const Color(0xFF4F6BF0),
    );
    final darkScheme = ColorScheme.fromSeed(
      seedColor: Colors.blueGrey,
      brightness: Brightness.dark,
      primary: accentBlue,
      onPrimary: const Color(0xFF0E1220),
      surface: darkSurface,
    );

    return MaterialApp(
      title: 'OpenQiara',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        colorScheme: lightScheme,
        useMaterial3: true,
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: lightScheme.outlineVariant),
          ),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: darkScheme,
        useMaterial3: true,
        scaffoldBackgroundColor: darkBg,
        appBarTheme: const AppBarTheme(
          backgroundColor: darkBg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: darkSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: darkBorder),
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: darkBg,
          surfaceTintColor: Colors.transparent,
          indicatorColor: const Color(0xFF222942),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? accentBlue : const Color(0xFF8C92A4),
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: selected ? accentBlue : const Color(0xFF8C92A4),
            );
          }),
        ),
      ),
      home: const DashboardScreen(),
    );
  }
}