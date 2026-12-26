// Throwaway: asks Apple through ios/Runner/Places.swift and takes pictures of
// the words on the place page. Public places only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pawid/core/location/geohash.dart';
import 'package:pawid/core/location/place_trust.dart';
import 'package:pawid/core/theme/app_theme.dart';
import 'package:pawid/core/widgets/notebook/notebook_paper.dart';
import 'package:pawid/data/map/map_pin.dart';
import 'package:pawid/features/map/data/map_location.dart';
import 'package:pawid/features/map/data/place_namer.dart';
import 'package:pawid/features/map/presentation/location_picker.dart';
import 'package:pawid/features/map/presentation/picker_map_view.dart' show LatLon;

/// The phone stands at Mandi House, a public square.
class _AtMandiHouse implements MapLocation {
  @override
  Future<MapAccess> access({required bool ask}) async => MapAccess.denied;
  @override
  Future<LatLon?> roughPosition() async => null;
  @override
  Future<PinFix> pinCell(DogKind kind) async =>
      PinFix.cell(encodeGeohash(28.6257, 77.2342, precision: 8));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('places', (tester) async {
    Future<void> settle(int ms) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    Future<void> shot(String name, {int wait = 2500}) async {
      await settle(wait);
      // ignore: avoid_print
      print('SITE:SHOT $name');
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/site-SHOT_$name');
      for (var i = 0; i < 60 && !file.existsSync(); i++) {
        await settle(250);
      }
    }

    final namer = PhonePlaceNamer();
    Future<void> open(double scale, {ThemeData? theme}) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(
        overrides: [mapLocationProvider.overrideWithValue(_AtMandiHouse())],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? buildLightTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: NotebookPaper(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SingleChildScrollView(
                    child: LocationPicker(
                    kind: DogKind.street,
                    dogName: 'Moti',
                    initialCell: encodeGeohash(28.6315, 77.2167, precision: 8),
                    initialSource: PlaceSource.pinned,
                    initialAreaLabel: 'Connaught Place',
                    initialCity: 'New Delhi',
                    onChanged: (_) {},
                  ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await settle(800);
      await tester.tap(find.byKey(const Key('location-row')));
    }

    await open(1);
    await shot('1-saved-words', wait: 9000);
    // The pin moves for real, and Apple names the new place.
    await tester.tap(find.byKey(const Key('place-use-my-location')));
    await shot('2-after-a-move', wait: 8000);
    await tester.tap(find.byKey(const Key('place-words')));
    await shot('3-editor');
    await tester.enterText(
        find.byKey(const Key('place-words-area')), 'Behind the tea stall');
    await shot('4-editor-typed');
    await tester.tap(find.byKey(const Key('place-words-save')));
    await shot('5-own-words');
    await tester.tap(find.byKey(const Key('place-done')));
    await shot('6-row');
    await open(3.1);
    await shot('7-large-page', wait: 7000);
    await tester.tap(find.byKey(const Key('place-words')));
    await shot('8-large-editor');
    await open(1, theme: buildDarkTheme());
    await shot('9-dark', wait: 7000);
    await tester.pumpWidget(const SizedBox());

    for (final (String id, double lat, double lon) in [
      ("DEL Mandi House station", 28.6257, 77.2342),
      ("DEL Mandi House circle, west side", 28.6262, 77.2325),
      ("DEL Bengali Market", 28.6293, 77.2320),
      ("DEL Barakhamba Road station", 28.6299, 77.2243),
      ("DEL Connaught Place centre", 28.6328, 77.2197),
      ("DEL India Gate", 28.6129, 77.2295),
      ("DEL Khan Market", 28.6005, 77.2270),
      ("DEL Lodhi Garden", 28.5931, 77.2197),
      ("DEL Lajpat Nagar", 28.5700, 77.2430),
      ("DEL Hauz Khas Village", 28.5535, 77.1945),
      ("DEL Chandni Chowk", 28.6562, 77.2300),
      ("DEL Sarojini Nagar market", 28.5772, 77.1960),
      ("DEL Greater Kailash 1 M block", 28.5500, 77.2345),
      ("DEL Vasant Kunj C block", 28.5300, 77.1530),
      ("DEL Dwarka Sector 10", 28.5810, 77.0570),
      ("GGN Cyber Hub", 28.4950, 77.0890),
      ("NOI Sector 18", 28.5700, 77.3219),
      ("CHD Sector 21C", 30.7280, 76.7720),
      ("CHD Sector 17 plaza", 30.7392, 76.7827),
      ("CHD Sukhna Lake", 30.7421, 76.8130),
      ("MUM Bandra West Pali Hill", 19.0596, 72.8295),
      ("MUM Gateway of India", 18.9220, 72.8347),
      ("MUM Marine Drive", 18.9440, 72.8233),
      ("MUM Juhu Beach", 19.0988, 72.8265),
      ("MUM Dadar station", 19.0186, 72.8436),
      ("MUM Lokhandwala Andheri", 19.1400, 72.8290),
      ("BLR Indiranagar 100 Feet Road", 12.9784, 77.6408),
      ("BLR Cubbon Park", 12.9763, 77.5929),
      ("BLR Koramangala 5th Block", 12.9352, 77.6198),
      ("BLR MG Road", 12.9756, 77.6066),
      ("BLR HSR Layout", 12.9116, 77.6389),
      ("KOL Park Street", 22.5535, 88.3525),
      ("KOL Victoria Memorial", 22.5448, 88.3426),
      ("KOL College Street", 22.5760, 88.3640),
      ("KOL Salt Lake Sector V", 22.5735, 88.4331),
      ("CHE Marina Beach", 13.0500, 80.2824),
      ("CHE T Nagar Pondy Bazaar", 13.0405, 80.2337),
      ("CHE Besant Nagar", 12.9990, 80.2707),
      ("HYD Charminar", 17.3616, 78.4747),
      ("HYD Banjara Hills", 17.4156, 78.4347),
      ("HYD Hitec City", 17.4474, 78.3762),
      ("PUN Koregaon Park", 18.5362, 73.8940),
      ("PUN FC Road", 18.5236, 73.8410),
      ("JAI Hawa Mahal", 26.9239, 75.8267),
      ("KOC Fort Kochi beach", 9.9658, 76.2421),
      ("GOA Baga Beach", 15.5553, 73.7517),
      ("GOA Fontainhas Panaji", 15.4960, 73.8330),
      ("SHI The Mall Shimla", 31.1041, 77.1734),
      ("AND Havelock beach 3", 12.0330, 92.9980),
      ("VNS Dashashwamedh Ghat", 25.3072, 83.0103),
      ("AMD CG Road", 23.0339, 72.5600),
      ("LKO Hazratganj", 26.8500, 80.9430),
      ("RSH Laxman Jhula", 30.1260, 78.3300),
      ("DEL Rajouri Garden", 28.6415, 77.1209),
      ("DEL Janpath market", 28.6265, 77.2186),
      ("GGN Sector 29", 28.4690, 77.0640),
      ("MUM Versova", 19.1340, 72.8130),
      ("KOL Howrah station", 22.5830, 88.3426),
      ("HYD Secunderabad station", 17.4337, 78.5016),
      ("UDA Gangaur Ghat", 24.5797, 73.6826),
      ("DEL Defence Colony", 28.5735, 77.2320),
      ("DEL JNU", 28.5402, 77.1665),
      ("MUM CSMT", 18.9398, 72.8354),
      ("BLR Whitefield ITPL", 12.9870, 77.7370),
      ("CHE Adyar", 13.0063, 80.2574),
      ("GOA Miramar", 15.4827, 73.8077),
      ("DEL Nehru Place", 28.5491, 77.2533),
      ("DEL Supreme Court", 28.6222, 77.2395),
      ("CHD Sector 35", 30.7220, 76.7600),
      ("MUM Carter Road", 19.0690, 72.8230),
      ("KOL Gariahat", 22.5190, 88.3660),
      ("PUN Viman Nagar", 18.5679, 73.9143),
      ("AMR Golden Temple", 31.6200, 74.8765),
      ("DEL Paharganj", 28.6412, 77.2131),
      ("DEL Rohini Sector 7", 28.7075, 77.1170),
      ("MUM Powai Hiranandani", 19.1180, 72.9110),
      ("BLR Lalbagh", 12.9507, 77.5848),
      ("HYD Jubilee Hills", 17.4300, 78.4070),
      ("DHR McLeod Ganj", 32.2396, 76.3240),
      ("DEL Karol Bagh", 28.6519, 77.1909),
      ("DEL ITO", 28.6286, 77.2410),
      ("CHD Elante", 30.7056, 76.8013),
      ("BLR Jayanagar 4th Block", 12.9290, 77.5830),
      ("CHE Mylapore tank", 13.0337, 80.2690),
      ("JAI MI Road", 26.9160, 75.8100),
    ]) {
      final clock = Stopwatch()..start();
      PlaceName? n;
      Object? failed;
      for (var go = 0; go < 3; go++) {
        failed = null;
        try {
          n = await tester
              .runAsync<PlaceName?>(() => namer.nameOf(lat, lon));
          break;
        } catch (e) {
          failed = e;
          await settle(20000);
        }
      }
      // ignore: avoid_print
      print('PLACE $id|${clock.elapsedMilliseconds}|${n?.words(exact: true)}|${n?.words(exact: false)}|$failed');
      // Apple answers an app about 50 times a minute.
      await settle(5000);
    }
  }, timeout: const Timeout(Duration(minutes: 28)));
}
