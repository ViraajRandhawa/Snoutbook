import 'package:flutter/widgets.dart';

/// The pixel width to decode a photo at when it shows [logical] points wide
/// (the screen's width when null): spec G13, images decoded at display size,
/// never at the camera's 4000 px.
int decodeWidth(BuildContext context, [double? logical]) =>
    ((logical ?? MediaQuery.sizeOf(context).width) *
            MediaQuery.devicePixelRatioOf(context))
        .round();
