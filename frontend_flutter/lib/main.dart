import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'config/api_config.dart';
import 'config/app_settings.dart';
import 'screens/wake_up_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/assistant_floating_bubble.dart';
import 'widgets/offline_badge.dart';
import 'widgets/subscription_gate.dart';

/// Navigator global: la burbuja flotante vive fuera del Navigator y lo usa
/// para abrir su hoja inferior.
final GlobalKey<NavigatorState> assistantNavigatorKey =
    GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Sin bloqueos: runApp se ejecuta al instante y la sesión/idioma se
  // restauran desde caché local en segundo plano.
  unawaited(ApiConfig.load());
  unawaited(AppSettings.load());
  runApp(const TiendaApp());
}

class TiendaApp extends StatelessWidget {
  const TiendaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppSettings.revision,
      builder: (context, _, _) => ValueListenableBuilder<int>(
        valueListenable: ApiConfig.modeRevision,
        builder: (context, _, _) => MaterialApp(
          title: 'MaLife',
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
          navigatorKey: assistantNavigatorKey,
          builder: (context, child) => Directionality(
            textDirection: AppSettings.direccion,
            child: SubscriptionGate(
              navigatorKey: assistantNavigatorKey,
              child: Stack(
                children: [
                  child ?? const SizedBox.shrink(),
                  // Burbuja del asistente sobre todas las pantallas.
                  AssistantFloatingBubble(navigatorKey: assistantNavigatorKey),
                  const OfflineBadge(),
                ],
              ),
            ),
          ),
          // La pantalla de arranque despierta el servidor y entra al panel,
          // al login o al panel de administrador según la sesión.
          home: const WakeUpScreen(),
        ),
      ),
    );
  }
}
