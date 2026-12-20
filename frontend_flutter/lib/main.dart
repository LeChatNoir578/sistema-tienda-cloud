import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'config/api_config.dart';
import 'config/app_settings.dart';
import 'screens/wake_up_screen.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ApiConfig.load();
  await AppSettings.load();
  runApp(const TiendaApp());
}

class TiendaApp extends StatelessWidget {
  const TiendaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppSettings.revision,
      builder: (context, _, _) => MaterialApp(
        title: 'Sistema Tienda',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        locale: Locale(AppSettings.language),
        supportedLocales: const <Locale>[
          Locale('es'),
          Locale('en'),
          Locale('ur'),
        ],
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => Directionality(
          textDirection: AppSettings.direccion,
          child: child ?? const SizedBox.shrink(),
        ),
        // La pantalla de arranque despierta el servidor y entra al panel,
        // al login o al panel de administrador según la sesión.
        home: const WakeUpScreen(),
      ),
    );
  }
}
