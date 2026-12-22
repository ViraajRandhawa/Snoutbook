import 'dart:typed_data';

/// Whether [a] and [b] are the same picked photo (M9). Picks are re-encoded
/// the same way every time, so the same library photo gives the same bytes;
/// the length and the first 64 KB settle it without reading megabytes.
bool samePhoto(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  final n = a.length < 65536 ? a.length : 65536;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Said when [count] picked photos were left out: the same photo twice is one
/// angle, not two.
String repeatedPhotosText(int count) => count == 1
    ? 'That photo is already here, so it was left out.'
    : 'Some photos were already here, so they were left out.';
