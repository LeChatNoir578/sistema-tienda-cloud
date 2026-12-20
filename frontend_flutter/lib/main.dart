import 'package:flutter/material.dart';

import 'config/api_config.dart';
import 'screens/wake_up_screen.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ApiConfig.load();
  runApp(const TiendaApp());
}

class TiendaApp extends StatelessWidget {
  const TiendaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sistema Tienda Cloud',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      // La pantalla de arranque despierta el servidor y luego entra al panel
      // (con sesión guardada) o al login; también permite entrar sin conexión.
      home: const WakeUpScreen(),
    );
  }
}
