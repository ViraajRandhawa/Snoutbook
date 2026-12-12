/// The short form of a dog's ID that people read and see on screen: the first
/// six characters, upper case (e.g. K7QM2X). **Display only.** Lookups, copy,
/// share and deep links keep using the full ID.
String dogIdShort(String id) {
  final head = id.length <= 6 ? id : id.substring(0, 6);
  return head.toUpperCase();
}
