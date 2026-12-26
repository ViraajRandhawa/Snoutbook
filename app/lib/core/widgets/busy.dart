import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import '../errors/crash_reporter.dart';
import 'announced.dart';

/// No dead buttons: anything that waits shows it at once and takes no second
/// tap. [AsyncButton] for a button, [whileBusy] for work started from a menu,
/// a sheet or a dialog.

const kActionFailed = 'Sorry, that didn’t work. Try again.';

enum _Kind { filled, outlined, text }

/// A button whose action is awaited: while it runs the label gives way to a
/// spinner (the button keeps its size) and taps do nothing. An action that
/// throws without saying so itself still gets [kActionFailed].
class AsyncButton extends StatefulWidget {
  const AsyncButton.filled({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.style,
    this.busy = false,
    this.ownSpinner = true,
    this.buttonKey,
  }) : _kind = _Kind.filled;

  const AsyncButton.outlined({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.style,
    this.busy = false,
    this.ownSpinner = true,
    this.buttonKey,
  }) : _kind = _Kind.outlined;

  const AsyncButton.text({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.style,
    this.busy = false,
    this.ownSpinner = true,
    this.buttonKey,
  }) : _kind = _Kind.text;

  /// Null disables the button, as on any button.
  final Future<void> Function()? onPressed;
  final Widget child;
  final Widget? icon;
  final ButtonStyle? style;

  /// Shows the spinner for work the screen tracks itself.
  final bool busy;

  /// False when [onPressed] asks something first: nothing spins behind a
  /// question, only once the screen sets [busy].
  final bool ownSpinner;

  /// The key of the Material button inside.
  final Key? buttonKey;
  final _Kind _kind;

  @override
  State<AsyncButton> createState() => _AsyncButtonState();
}

class _AsyncButtonState extends State<AsyncButton> {
  bool _running = false;

  Future<void> _run() async {
    final action = widget.onPressed;
    if (action == null || _running) return;
    setState(() => _running = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await action();
    } on Object catch (e) {
      reportFailure('action failed', e);
      messenger?.showSnackBar(const SnackBar(content: Text(kActionFailed)));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.busy || (_running && widget.ownSpinner);
    final onPressed = busy || _running || widget.onPressed == null ? null : _run;
    final icon = widget.icon;
    final label = icon == null
        ? widget.child
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 8),
              Flexible(child: widget.child),
            ],
          );
    final content = Stack(
      alignment: Alignment.center,
      children: [
        Visibility(
          visible: !busy,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          // Or a screen reader has a button without a name.
          maintainSemantics: true,
          child: label,
        ),
        if (busy)
          Builder(
            builder: (context) => SizedBox.square(
              dimension: 18,
              child: InProgress(child: CircularProgressIndicator(
                strokeWidth: 2,
                color: DefaultTextStyle.of(context).style.color,
              )),
            ),
          ),
      ],
    );
    final key = widget.buttonKey;
    final style = widget.style;
    return switch (widget._kind) {
      _Kind.filled => FilledButton(
          key: key, style: style, onPressed: onPressed, child: content),
      _Kind.outlined => OutlinedButton(
          key: key, style: style, onPressed: onPressed, child: content),
      _Kind.text => TextButton(
          key: key, style: style, onPressed: onPressed, child: content),
    };
  }
}

/// After this long the veil says the wait is unusual (M24).
const kBusyPatience = Duration(seconds: 15);

/// After this long [whileBusy] stops waiting (M24): the caller hears a failure
/// while its page is still there, and says what didn't work.
const kBusyLimit = Duration(seconds: 30);

/// Runs [work] under a veil with a spinner, so the tap is seen to have landed
/// and nothing else can be tapped meanwhile. Errors pass through: the caller
/// says what failed.
///
/// Work with no answer must not hold the whole app (M24): after
/// [kBusyPatience] the veil says so, and after [limit] the wait ends with
/// [onTimeout]'s value or, without one, a [TimeoutException]. The page stays
/// covered until then, so nothing is tapped twice and the caller's code after
/// the wait still finds its page. The work isn't cancelled: a write may still
/// land, and a retry of these actions is harmless.
Future<T> whileBusy<T>(
  BuildContext context,
  Future<T> Function() work, {
  Duration limit = kBusyLimit,
  FutureOr<T> Function()? onTimeout,
}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return work();
  final veil = OverlayEntry(builder: (_) => const _Veil());
  overlay.insert(veil);
  try {
    return await work().timeout(limit, onTimeout: onTimeout);
  } finally {
    veil.remove();
    veil.dispose();
  }
}

class _Veil extends StatefulWidget {
  const _Veil();

  @override
  State<_Veil> createState() => _VeilState();
}

class _VeilState extends State<_Veil> {
  Timer? _patience;
  var _slow = false;

  @override
  void initState() {
    super.initState();
    _patience = Timer(kBusyPatience, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      key: const Key('busy-veil'),
      children: [
        const ModalBarrier(dismissible: false, color: Color(0x1F000000)),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Loading(child: CupertinoActivityIndicator(radius: 14)),
              if (_slow)
                const Card(
                  margin: EdgeInsets.all(24),
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Announced(Text(
                      'This is taking longer than usual. '
                      'Check your connection.',
                      key: Key('busy-veil-slow'),
                    )),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
