import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import '../errors/crash_reporter.dart';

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
          child: label,
        ),
        if (busy)
          Builder(
            builder: (context) => SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: DefaultTextStyle.of(context).style.color,
              ),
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

/// Runs [work] under a veil with a spinner, so the tap is seen to have landed
/// and nothing else can be tapped meanwhile. Errors pass through: the caller
/// says what failed.
Future<T> whileBusy<T>(BuildContext context, Future<T> Function() work) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return work();
  final veil = OverlayEntry(
    builder: (_) => const Stack(
      key: Key('busy-veil'),
      children: [
        ModalBarrier(dismissible: false, color: Color(0x1F000000)),
        Center(child: CupertinoActivityIndicator(radius: 14)),
      ],
    ),
  );
  overlay.insert(veil);
  try {
    return await work();
  } finally {
    veil.remove();
    veil.dispose();
  }
}
