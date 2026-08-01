import 'package:flutter_test/flutter_test.dart';
import 'package:pawid/data/ai_client/ai_client.dart';
import 'package:pawid/features/scan/presentation/scan_screen.dart';

/// Pins BUG-039: the scan screen must not swallow the reason a scan failed.
///
/// The screen rendered `error: (_, _) => 'Something went wrong / Give it
/// another go?'` for every failure alike. On 2026-08-01 a build with an empty
/// AI base URL threw *before any network call* and was indistinguishable on
/// screen from a dropped connection — the app looked like it had a broken
/// model while the AI service had never received a single request.
///
/// These are not tests of a ternary. They are the regression pin on that
/// specific loss of information.
void main() {
  group('failureSubtitle', () {
    test('surfaces the reason an unconfigured endpoint failed', () {
      const error = AiClientException(
        'No AI service configured — build with --dart-define=AI_BASE_URL=...',
      );
      expect(failureSubtitle(error), contains('No AI service configured'));
    });

    test('surfaces an unreachable service, distinctly from other failures', () {
      const unreachable =
          AiClientException('Could not reach the AI service: SocketException');
      const signedOut = AiClientException('Not signed in.');

      expect(failureSubtitle(unreachable), contains('Could not reach'));
      expect(failureSubtitle(signedOut), 'Not signed in.');
      // The whole point: two different causes must not read identically.
      expect(failureSubtitle(unreachable), isNot(failureSubtitle(signedOut)));
    });

    test('stays generic for an exception with no message worth showing', () {
      expect(failureSubtitle(StateError('bad state')), 'Give it another go?');
    });
  });
}
