import 'package:flutter/widgets.dart';

/// Passes the phone's "less motion" setting to [MediaQueryData.disableAnimations],
/// which every screen reads (AppMotion.reduced).
///
/// Flutter fills that only from Android's "Remove animations". An iPhone's
/// Reduce Motion comes as a flag of its own, reduceMotion, which MediaQuery
/// leaves out, so without this the setting does nothing on an iPhone.
class PhoneMotion extends StatefulWidget {
  const PhoneMotion({required this.child, super.key});

  final Widget child;

  @override
  State<PhoneMotion> createState() => _PhoneMotionState();
}

class _PhoneMotionState extends State<PhoneMotion> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  // MediaQuery doesn't rebuild for a flag it doesn't hold.
  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final phone = View.of(context).platformDispatcher.accessibilityFeatures;
    return MediaQuery(
      data: media.copyWith(disableAnimations: media.disableAnimations || phone.reduceMotion),
      child: widget.child,
    );
  }
}
