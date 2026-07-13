import 'package:flutter/material.dart';

/// SPLASH / AUTH-GATE (S-01) placeholder, shown while auth state resolves.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}
