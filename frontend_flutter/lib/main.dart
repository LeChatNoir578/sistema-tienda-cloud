import 'package:flutter/material.dart';

import 'config/api_config.dart';
import 'screens/dashboard_screen.dart';
import 'screens/login_screen.dart';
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
      // Con sesión guardada se entra directo; si el token expiró, el
      // Dashboard redirige al login mostrando el aviso.
      home: ApiConfig.isAuthenticated
          ? const DashboardScreen()
          : const LoginScreen(),
    );
  }
}
