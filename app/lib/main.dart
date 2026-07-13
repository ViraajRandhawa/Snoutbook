import 'package:flutter/material.dart';

void main() {
  runApp(const PawIdApp());
}

/// Root of the PawID app.
///
/// M0 placeholder shell (F001-T1). The real Riverpod `ProviderScope`, the
/// `go_router` auth-gate, and theming arrive in F001-T3 — the slice that
/// confirms ADR-0016 (see docs/02-architecture/frontend.md).
class PawIdApp extends StatelessWidget {
  const PawIdApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PawID',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const _PlaceholderGate(),
    );
  }
}

/// Stand-in for the auth gate (S-01) until F001-T3 wires routing + auth state.
class _PlaceholderGate extends StatelessWidget {
  const _PlaceholderGate();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('PawID')),
    );
  }
}
