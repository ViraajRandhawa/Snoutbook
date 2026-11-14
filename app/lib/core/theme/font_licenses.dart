import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Turns off google_fonts' runtime download (the app is used with bad signal,
/// and the faces are bundled) and lists the three SIL OFL texts in the
/// licences page. Call once from main(), before the first frame.
void configureNotebookFonts() {
  GoogleFonts.config.allowRuntimeFetching = false;

  const licences = <(String, String)>[
    ('Instrument Serif', 'assets/licenses/OFL-InstrumentSerif.txt'),
    ('IBM Plex Sans', 'assets/licenses/OFL-IBMPlex.txt'),
    ('IBM Plex Mono', 'assets/licenses/OFL-IBMPlexMono.txt'),
    ('Phosphor Icons', 'assets/licenses/MIT-Phosphor.txt'),
  ];
  LicenseRegistry.addLicense(() async* {
    for (final (family, path) in licences) {
      final text = await rootBundle.loadString(path);
      yield LicenseEntryWithLineBreaks([family], text);
    }
  });
}
