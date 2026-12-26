import 'dart:async';

import 'package:flutter/widgets.dart';

/// Words a screen reader says by itself, when they appear and when they
/// change.
class Announced extends StatelessWidget {
  const Announced(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, liveRegion: true, child: child);
}

/// For [InputDecoration.error]: its `errorText` is silent on an iPhone, as
/// Flutter leaves saying it to a Form.
Widget? fieldError(String? words) =>
    words == null ? null : Announced(Text(words));

/// A spinner in a button, said with the button's name.
class InProgress extends StatelessWidget {
  const InProgress({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'In progress',
        liveRegion: true,
        excludeSemantics: true,
        child: child,
      );
}

/// A page or a part of one that is still coming: [child] shows it (a spinner,
/// grey blocks). Said after a second, so a quick page says nothing.
class Loading extends StatefulWidget {
  const Loading({required this.child, super.key});

  final Widget child;

  @override
  State<Loading> createState() => _LoadingState();
}

class _LoadingState extends State<Loading> {
  late final Timer _second;
  bool _long = false;

  @override
  void initState() {
    super.initState();
    _second = Timer(const Duration(seconds: 1), () {
      setState(() => _long = true);
    });
  }

  @override
  void dispose() {
    _second.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Loading',
        liveRegion: _long,
        excludeSemantics: true,
        child: widget.child,
      );
}
