import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/login_screen.dart';
import 'screens/main_screen.dart';
import 'api_service.dart';
import 'utils/print_service.dart';

void _logError(Object error, StackTrace? stack) {
  try {
    File('/storage/emulated/0/Download/pos_crash.txt').writeAsStringSync(
      '[${DateTime.now()}] $error\n$stack\n-----------------\n',
      mode: FileMode.append,
    );
  } catch (_) {}
}

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (details) {
      _logError(details.exception, details.stack);
    };

    // Bọc try-catch để lỗi kết nối máy in không làm sập app lúc khởi động
    try {
      await PrintService.init();
    } catch (e, stack) {
      _logError('PrintService.init error: $e', stack);
    }

    bool isLoggedIn = false;
    String? userRole;
    try {
      final prefs = await SharedPreferences.getInstance();
      isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
      userRole = prefs.getString('userRole');
    } catch (e, stack) {
      _logError('SharedPreferences error: $e', stack);
    }

    if (isLoggedIn && userRole != null) {
      ApiService.currentUserRole = userRole;
    }

    runApp(MyApp(isLoggedIn: isLoggedIn, userRole: userRole));
  }, (error, stack) {
    _logError(error, stack);
  });
}

class MyApp extends StatelessWidget {
  final bool isLoggedIn;
  final String? userRole;

  const MyApp({super.key, required this.isLoggedIn, this.userRole});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'POS Cafe',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF005BAC)),
        useMaterial3: true,
      ),
      home: (isLoggedIn && userRole != null)
          ? MainScreen(userRole: userRole!)
          : const LoginScreen(),
    );
  }
}