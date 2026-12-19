import 'package:flutter/material.dart';

import 'config/app_config.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/vpn_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Vpn5gOnlineApp());
}

class Vpn5gOnlineApp extends StatefulWidget {
  const Vpn5gOnlineApp({super.key});

  @override
  State<Vpn5gOnlineApp> createState() => _Vpn5gOnlineAppState();
}

class _Vpn5gOnlineAppState extends State<Vpn5gOnlineApp> {
  final VpnController _controller = VpnController();

  @override
  void initState() {
    super.initState();
    _controller.bootstrap();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: AppConfig.appName,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F1028),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFFEC4161),
          surface: Color(0xFF161736),
        ),
      ),
      home: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          if (_controller.isBootstrapping) {
            return Scaffold(
              backgroundColor: const Color(0xFF13112D),
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Image.asset(
                        'assets/icon/app_icon.png',
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const CircularProgressIndicator(color: Color(0xFF38BDF8)),
                    const SizedBox(height: 14),
                    const Text(
                      AppConfig.appName,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          if (!_controller.isLoggedIn) {
            return LoginScreen(controller: _controller);
          }
          return HomeScreen(controller: _controller);
        },
      ),
    );
  }
}

