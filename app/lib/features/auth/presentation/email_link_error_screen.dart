import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/notebook/notebook_message.dart';

/// Shown when an email sign-in / sign-up link is expired or already used (T11).
class EmailLinkErrorScreen extends StatelessWidget {
  const EmailLinkErrorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Link expired')),
      body: Center(
        child: NotebookMessage(
          key: const Key('email-link-expired'),
          error: true,
          title: 'This link has expired',
          subtitle: 'Email links work once and expire after an hour.',
          action: FilledButton(
            key: const Key('email-link-resend'),
            onPressed: () => context.go('/signup'),
            child: const Text('Send a new link'),
          ),
        ),
      ),
    );
  }
}
