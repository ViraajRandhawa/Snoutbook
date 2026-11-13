import '../dogs/dog.dart';

/// Why something was reported. The wire values are mirrored in
/// `firestore.rules` (`reports/` enum check): change both together.
///
/// `unsafeAdvice` covers a stranger telling people a particular street dog is
/// "safe", which is the harm the app itself refuses to do and fits neither
/// spam nor harassment.
enum ReportReason {
  spam('spam', 'Spam or advertising'),
  harassment('harassment', 'Harassment or bullying'),
  hate('hate', 'Hate speech'),
  unsafeAdvice('unsafe-advice', 'Unsafe advice about a dog'),
  personalInfo('personal-info', "Someone's personal information"),
  other('other', 'Something else');

  const ReportReason(this.wireValue, this.label);

  /// The value written to Firestore, kept apart from the Dart name so a
  /// rename can never silently break the rules' enum check.
  final String wireValue;
  final String label;
}

/// What a report is about. Wire values mirrored in `firestore.rules`.
enum ReportTarget {
  comment('comment'),
  dog('dog');

  const ReportTarget(this.wireValue);
  final String wireValue;
}

/// Max evidence length, mirrored in `firestore.rules`.
const kMaxReportSnapshotLength = 1000;

/// The evidence stored with a dog-profile report: the profile's own text, as
/// it read when reported. The photo is not copied; the report points at the
/// dog, and dogs are never hard-deleted.
String dogReportSnapshot(Dog dog) {
  final parts = <String>[
    dog.name,
    if (dog.areaLabel != null && dog.areaLabel!.isNotEmpty) dog.areaLabel!,
    if (dog.notes != null && dog.notes!.isNotEmpty) dog.notes!,
  ];
  final s = parts.join('\n');
  return s.length <= kMaxReportSnapshotLength
      ? s
      : s.substring(0, kMaxReportSnapshotLength);
}
