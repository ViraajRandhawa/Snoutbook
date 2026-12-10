import '../dogs/dog.dart';

/// Why something was reported. The wire values are mirrored in
/// `firestore.rules` (`reports/` enum check) and in the Supabase `reports`
/// check: change them together. [sexual] is Supabase's only (ADR-0051;
/// Firebase is frozen and files it as [other]).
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
  sexual('sexual', 'Sexual or explicit content'),
  other('other', 'Something else');

  const ReportReason(this.wireValue, this.label);

  /// The value written to Firestore, kept apart from the Dart name so a
  /// rename can never silently break the rules' enum check.
  final String wireValue;
  final String label;
}

/// How long a report is kept before Firestore's TTL policy on `expireAt`
/// deletes it. The privacy policy promises "up to 1 year".
///
/// The phone sets `expireAt` (the server time isn't known before the write),
/// so `firestore.rules` accepts anything from 351 to 365 days after the
/// server's time: a phone clock up to a week wrong still works, and no
/// report can be kept longer than a year. 358 is the middle of that window.
/// TTL deletes usually happen within a day of the expiry. Change the rules
/// together with this.
const kReportKeptFor = Duration(days: 358);

/// When a report filed at [now] expires.
DateTime reportExpireAt(DateTime now) => now.add(kReportKeptFor);

/// What a report is about. Wire values mirrored in `firestore.rules`.
enum ReportTarget {
  comment('comment'),
  dog('dog'),

  /// One photo of a dog (ADR-0051, Supabase only).
  photo('photo');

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
