// Renders every screen from the fixture and writes PNG files to build/screenshots/,
// to look at the layout (phone and desktop sizes, light and dark).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven_kn_logbook/main.dart';
import 'package:raven_kn_logbook/src/archive.dart';
import 'package:raven_kn_logbook/src/state.dart';
import 'package:raven_kn_logbook/src/ui/bhtom.dart';
import 'package:raven_kn_logbook/src/ui/candidates.dart';
import 'package:raven_kn_logbook/src/ui/circulars.dart';
import 'package:raven_kn_logbook/src/ui/reported.dart';
import 'package:raven_kn_logbook/src/ui/common.dart';
import 'package:raven_kn_logbook/src/ui/logbook.dart';
import 'package:raven_kn_logbook/src/ui/system.dart';

import 'support.dart';

Future<void> loadFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> f(String n) async => ByteData.view((await File('$dir/$n').readAsBytes()).buffer);
  await (FontLoader('Roboto')
        ..addFont(f('Roboto-Regular.ttf'))
        ..addFont(f('Roboto-Medium.ttf'))
        ..addFont(f('Roboto-Bold.ttf')))
      .load();
  await (FontLoader('MaterialIcons')..addFont(f('MaterialIcons-Regular.otf'))).load();
}

void main() {
  late AppState state;
  final key = GlobalKey();

  setUpAll(() async {
    await loadFonts();
    state = AppState(Archive.memory(), clientFactory: () => fixtureServer());
    state.saveSettings(serverUrl: 'http://server:8765', token: 'lvktok', portalUrl: 'https://portal.example/login');
    await state.sync();
    expect(state.conn.name, 'ok', reason: state.connMessage);
  });

  Future<void> shot(WidgetTester t, String name, Widget child, Size size,
      {Brightness b = Brightness.light, Future<void> Function()? act, AppState? st}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox()); // a fresh screen: no state kept from the previous one
    await t.pumpWidget(RepaintBoundary(
        key: key,
        child: AppScope(
            state: st ?? state,
            child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff2a78d6), brightness: b),
                    fontFamily: 'Roboto'),
                home: child))));
    await t.pumpAndSettle();
    if (act != null) {
      await act();
      await t.pumpAndSettle();
    }
    // sky rasters are decoded outside the test clock
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await t.runAsync(() async {
      final img = await boundary.toImage();
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    final f = File('build/screenshots/$name.png')..createSync(recursive: true);
    f.writeAsBytesSync(bytes!);
  }

  const phone = Size(412, 915), desk = Size(1200, 820);

  testWidgets('logbook', (t) async {
    await shot(t, 'logbook_desktop', const Shell(), desk);
    await shot(t, 'logbook_phone', const Shell(), phone);
    await shot(t, 'logbook_phone_dark', const Shell(), phone, b: Brightness.dark);
    await shot(t, 'logbook_problems', const Shell(), phone, act: () => t.tap(find.text('Problems only')));
    await shot(t, 'entry_detail', const Shell(), phone, act: () async {
      await t.enterText(find.byType(TextField), 'triggered SSS17a');
      await t.pumpAndSettle();
      await t.tap(find.byType(EntryTile).first);
    });
  });

  testWidgets('candidates', (t) async {
    await shot(t, 'candidates_phone', const Shell(), phone, act: () => t.tap(find.text('Candidates').last));
    await shot(t, 'candidates_desktop', const Shell(), const Size(1280, 820), act: () => t.tap(find.text('Candidates').last));
    await shot(t, 'followup_sss17a', const CandidateScreen('SSS17a'), phone);
    await shot(t, 'followup_gw170817_desktop', CandidateScreen('SSS17a', followUp: state.followups.firstWhere((f) => f['optical'] == 'SSS17a')), const Size(1480, 900));
    await shot(t, 'followup_fix_desktop', const CandidateScreen('FIX-KN-1'), desk);
    await shot(t, 'lightcurve_sss17a_desktop', const CandidateScreen('SSS17a'), desk, act: () => t.tap(find.text('Light curve')));
    await shot(t, 'lightcurve_fix_reported', const CandidateScreen('FIX-KN-1'), desk, act: () async {
      await t.tap(find.text('Light curve'));
      await t.pumpAndSettle();
      expect(find.text('Reported in GCN Circulars (3)'), findsOneWidget);
      expect(find.text('r = 20.6 ± 0.1 (AB)  ·  2026-10-21 08:10 UTC (date in the text)  ·  GCN 90008'), findsOneWidget);
      expect(find.textContaining('i > 22.1  ·  2026-10-22 08:20 UTC'), findsOneWidget);
      expect(find.text('reported in GCN, not verified'), findsOneWidget); // the series of the plot
    });
    await shot(t, 'lightcurve_sss17a_phone', const CandidateScreen('SSS17a'), phone, act: () => t.tap(find.text('Light curve')));
    await shot(t, 'search_sss17a_desktop', const CandidateScreen('SSS17a'), const Size(1000, 1900), act: () => t.tap(find.text('GW search')));
    await shot(t, 'search_fix_phone', const CandidateScreen('FIX-KN-1'), const Size(412, 2600), act: () => t.tap(find.text('GW search')));
    await shot(t, 'search_sss17a_dark', const CandidateScreen('SSS17a'), const Size(700, 1500), b: Brightness.dark, act: () => t.tap(find.text('GW search')));
    // starting a search: without the Virgo token, then with it and with two earlier requests
    await shot(t, 'search_start_no_token', const CandidateScreen('SSS17a'), phone, act: () async {
      await t.tap(find.text('GW search'));
      await t.pumpAndSettle();
      expect(find.text('Start a targeted search'), findsOneWidget);
      expect(find.textContaining('needs the Virgo Targeted search token'), findsOneWidget);
      expect(find.text('Start targeted search'), findsNothing);
    });
    final a2 = Archive.memory();
    final s2 = AppState(a2, clientFactory: () => fixtureServer());
    s2.saveSettings(serverUrl: 'http://server:8765', token: 'lvktok', portalUrl: '', virgoSearchToken: 'vts');
    await t.runAsync(s2.sync);
    a2.putDoc('health', {...a2.doc('health')!, 'targeted_search': {'virgo': {'configured': true, 'granted': true}}});
    a2.putDoc('optical/FIX-KN-1', {
      ...a2.doc('optical/FIX-KN-1')!,
      'launches': [
        {'id': 'a', 'status': 'refused', 'data': 'site', 'statistic': 'coherent', 'requested': '2026-11-19T17:00:00.000Z',
          'detail': 'fewer than two detectors with analysable data (H1: not in observing mode (state vector); L1: not in observing mode (state vector))'},
        {'id': 'b', 'status': 'done', 'data': 'replay', 'statistic': 'coherent', 'requested': '2026-11-19T17:20:00.000Z',
          'detail': 'asked for from the application; TEST on replayed O4 data: the window of 6 s is moved from GPS 1478634368 to 1479141000, the latest replay data'},
      ],
    });
    await shot(t, 'search_start', const CandidateScreen('FIX-KN-1'), const Size(900, 1100), st: s2, act: () async {
      await t.tap(find.text('GW search'));
      await t.pumpAndSettle();
      expect(find.text('Start targeted search'), findsOneWidget);
      expect(find.textContaining('Refused  ·  site data, coherent'), findsOneWidget);
      expect(find.textContaining('Done  ·  O4 replay (test), coherent'), findsOneWidget);
      await t.tap(find.text('O4 replay (test)'));
      await t.pumpAndSettle();
      await t.tap(find.text('Start targeted search'));
      await t.pumpAndSettle();
      expect(find.textContaining('A TEST on the O4 data replayed'), findsOneWidget); // the confirmation
      await t.tap(find.text('Cancel'));
    });
    await shot(t, 'sky_fix_zoom', const CandidateScreen('FIX-KN-1'), phone, act: () => t.tap(find.text('Sky').last));
  });

  testWidgets('sky and system', (t) async {
    await shot(t, 'sky_all_desktop', const Shell(), desk, act: () => t.tap(find.text('Sky').last));
    await shot(t, 'sky_all_phone_dark', const Shell(), phone, b: Brightness.dark, act: () => t.tap(find.text('Sky').last));
    await shot(t, 'sky_sss17a_zoom', const CandidateScreen('SSS17a'), desk, act: () => t.tap(find.text('Sky')));
    await shot(t, 'sky_gw170817', const Shell(), desk, act: () async {
      await t.tap(find.text('Sky').last);
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Optical FIX-KN-1').first); // first selector: the candidates
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Optical SSS17a').last);
    });
    await shot(t, 'sky_single_alerts', const Shell(), desk, act: () async {
      await t.tap(find.text('Sky').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Alerts without candidate (2)'));
      await t.pumpAndSettle();
      // all types, all dates: the newest alert is the one on the map
      expect(find.text('All types (2)'), findsOneWidget);
      expect(find.text('All dates'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'GW S261021fy (retracted)'), findsOneWidget);
      expect(find.byType(InputChip), findsOneWidget);
      // every detection type is in the type selector, with its number of alerts
      await t.tap(find.text('All types (2)'));
      await t.pumpAndSettle();
      for (final l in ['GW (1)', 'GRB (1)', 'X-ray (0)', 'Optical (0)', 'Neutrino (0)', 'Radio (0)']) {
        expect(find.text(l), findsWidgets, reason: l);
      }
      await t.tap(find.text('GRB (1)').last);
      await t.pumpAndSettle();
      // an alert chosen in the list is added to the map, over the one already there
      expect(find.byType(InputChip), findsOneWidget);
      await t.tap(find.byKey(const Key('alert-list')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Swift-BAT 1519536').last);
      await t.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(2));
      expect(find.text('On the map (2)'), findsOneWidget);
      // one is taken off, then the map is cleared
      await t.tap(find.byTooltip('Remove from the map').first);
      await t.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
      await t.tap(find.text('Clear map'));
      await t.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      expect(find.textContaining('The map is empty'), findsOneWidget);
      await t.tap(find.text('GRB (1)').first);
      await t.pumpAndSettle();
      await t.tap(find.text('X-ray (0)').last);
      await t.pumpAndSettle();
      expect(find.text('No X-ray alert.'), findsOneWidget);
      await t.tap(find.text('X-ray (0)').first);
      await t.pumpAndSettle();
      await t.tap(find.text('All types (2)').last);
      await t.pumpAndSettle();
      // the whole list at once
      await t.tap(find.byKey(const Key('alert-list')));
      await t.pumpAndSettle();
      await t.tap(find.text('All 2 alerts of this list').last);
      await t.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(2));
    });
    // GCN Circulars: on the map's alerts, in the list of follow-ups, then the circulars of one alert and a text
    await shot(t, 'sky_circulars', const Shell(), const Size(1200, 1500), act: () async {
      await t.tap(find.text('Sky').last);
      await t.pumpAndSettle();
      expect(find.text('GCN Circulars'), findsOneWidget);
      expect(find.text('Neutrino IceCube-261020A  =  IceCube-261020A'), findsOneWidget);
      expect(find.textContaining('Optical search reported: upper limits (1 report'), findsOneWidget);
      await t.tap(find.text('Alerts without candidate (2)'));
      await t.pumpAndSettle();
      expect(find.text('No circular linked to it.'), findsOneWidget); // the newest alert, S261021fy
      await t.tap(find.byKey(const Key('alert-list')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Swift-BAT 1519536').last);
      await t.pumpAndSettle();
      expect(find.text('GRB Swift-BAT 1519536  =  GRB 261017A'), findsOneWidget);
      expect(find.textContaining('redshift 0.42 (GCN 90005)'), findsOneWidget);
    });
    await shot(t, 'candidates_all_circulars', const Shell(), const Size(1200, 1700), act: () async {
      await t.tap(find.text('Candidates').last);
      await t.pumpAndSettle();
      await t.tap(find.textContaining('All follow-ups'));
      await t.pumpAndSettle();
      expect(find.text('GCN  ·  GRB Swift-BAT 1519536: 5 circulars, optical detection, z = 0.42'), findsOneWidget);
      expect(find.text('GCN  ·  Neutrino IceCube-261020A: 2 circulars, optical upper limits'), findsOneWidget);
      // the redshift of a circular puts this burst beyond the range of a GW search
      expect(
          find.text('· GRB 261017A: redshift 0.42 (GCN 90005), luminosity distance 2.37 Gpc: too far for a GW search (limit 500 Mpc)'),
          findsOneWidget);
    });
    await shot(t, 'circulars_of_alert', const CircularsScreen('grb:1519536', 'GRB Swift-BAT 1519536'), phone, act: () async {
      expect(find.textContaining('GCN 9000'), findsNWidgets(5));
      expect(find.text('GRB 261017A: VLT/X-shooter spectroscopic redshift z = 0.42'), findsOneWidget);
      expect(find.textContaining('linked by the trigger number'), findsOneWidget);
    });
    await shot(t, 'circular_text', const CircularsScreen('grb:1519536', 'GRB Swift-BAT 1519536'), phone, act: () async {
      await t.tap(find.text('GRB 261017A: NOT optical upper limits'));
      await t.pumpAndSettle();
      expect(find.text('GCN Circular 90003'), findsOneWidget);
      expect(find.textContaining('No source is detected at the XRT position'), findsOneWidget);
    });
    await shot(t, 'followup_grb_too_far', FollowUpScreen(state.followups.firstWhere((f) => f['id'] == 'grb:1519536')), phone,
        act: () async {
      expect(find.text('Distance'), findsOneWidget);
      expect(find.textContaining('too far for a GW search'), findsOneWidget);
    });
    await shot(t, 'brokers_not_asked', const CandidateScreen('SSS17a'), const Size(1300, 900), act: () async {
      await t.tap(find.text('Brokers'));
      await t.pumpAndSettle();
      expect(find.text('The brokers have not been asked about this transient yet.'), findsOneWidget);
    });
    await shot(t, 'bhtom_not_sent', const CandidateScreen('SSS17a'), const Size(1300, 900), act: () async {
      await t.tap(find.text('BHTOM'));
      await t.pumpAndSettle();
      expect(find.textContaining('Not sent to BHTOM. Whether BHTOM already follows it has not been asked yet'), findsOneWidget);
      expect(find.text('Sending needs your own BHTOM token (Settings).'), findsOneWidget);
      expect(find.text('Send to BHTOM'), findsNothing);
    });
    await shot(
        t,
        'bhtom_advice_no',
        const Scaffold(
            body: BhtomTab('AT2026abc', null, advice: {
          'send': false, 'summary': 'Not advised: not recent, not linked to anything.', 'importance': 8.0, 'cadence': 1.0,
          'checks': [
            {'key': 'bright', 'label': 'Bright enough', 'ok': true, 'detail': '18.2 at its last detection (limit 20.5)'},
            {'key': 'recent', 'label': 'Recent', 'ok': false, 'detail': '9.5 days since its first detection (limit 6)'},
            {'key': 'class', 'label': 'Not classified as something else', 'ok': true, 'detail': 'no spectroscopic classification'},
            {'key': 'reach', 'label': 'Within reach of a GW search', 'ok': true, 'detail': 'no distance says otherwise'},
            {'key': 'reason', 'label': 'A reason to follow it', 'ok': false, 'detail': 'no GW alert likely to involve a neutron star, no close GRB or neutrino, no sign of a kilonova in its light curve'},
          ]
        })),
        phone, act: () async {
      expect(find.text('Not advised: not recent, not linked to anything.'), findsOneWidget);
      expect(find.text('Recent: 9.5 days since its first detection (limit 6)'), findsOneWidget);
      expect(find.textContaining('you decide'), findsOneWidget);
    });
    await shot(
        t,
        'bhtom_advice_yes',
        const Scaffold(
            body: BhtomTab('AT2026abc', null, advice: {
          'send': true, 'summary': 'Worth sending: GW alert S250101a likely to involve a neutron star.', 'importance': 10.0, 'cadence': 0.25,
          'message': 'RAVEN-KN asks for a follow-up of AT2026abc, a kilonova candidate. KNOWN: first detected 2026-12-15 12:00 UTC at 18.2 (r). MISSING: a second epoch at least 6 hours after the first, to measure the fading; a spectrum to classify it.',
          'checks': [
            {'key': 'bright', 'label': 'Bright enough', 'ok': true, 'detail': '18.2 at its last detection (limit 20.5)'},
            {'key': 'reason', 'label': 'A reason to follow it', 'ok': true, 'detail': 'GW alert S250101a likely to involve a neutron star'},
          ]
        })),
        phone, act: () async {
      expect(find.textContaining('Worth sending: GW alert S250101a'), findsOneWidget);
      expect(find.textContaining('importance 10 of 10, cadence 0.25'), findsOneWidget);
      expect(find.text('Message that goes with it, to the observers'), findsOneWidget);
      expect(find.textContaining('MISSING: a second epoch at least 6 hours'), findsOneWidget);
    });
    await shot(
        t,
        'bhtom_found',
        const Scaffold(
            body: BhtomTab('AT2026abc', {
          'optical': 'AT2026abc', 'status': 'adopted', 'target': 'Gaia26xyz', 'by': 'found', 'time': '2026-12-16T13:00:00.000Z',
          'looked': '2026-12-16T13:00:00.000Z', 'url': 'https://bh-tom2.astrouw.edu.pl/targets/Gaia26xyz/', 'photometry': [],
        })),
        phone, act: () async {
      expect(find.text('Already followed by BHTOM as the target Gaia26xyz'), findsOneWidget);
      expect(find.textContaining('somebody else asked for it'), findsOneWidget);
      expect(find.text('Send to BHTOM'), findsNothing);
    });
    await shot(t, 'bhtom_none', const Scaffold(body: BhtomTab('AT2026abc', {'optical': 'AT2026abc', 'status': 'none', 'looked': '2026-12-16T13:00:00.000Z'})), phone,
        act: () async {
      expect(find.textContaining('BHTOM follows nothing at this position (asked 2026-12-16 13:00 UTC)'), findsOneWidget);
    });
    await shot(
        t,
        'bhtom_sent',
        const Scaffold(
            body: BhtomTab('AT2026abc', {
          'optical': 'AT2026abc', 'status': 'created', 'target': 'AT2026abc', 'by': 'person', 'time': '2026-12-16T13:00:00.000Z',
          'importance': 9.0, 'cadence': 1.0, 'url': 'https://bh-tom2.astrouw.edu.pl/targets/AT2026abc/',
          'description': 'RAVEN-KN asks for a follow-up of AT2026abc, a kilonova candidate. KNOWN: first detected. MISSING: a spectrum to classify it.',
          'photometry_time': '2026-12-16T19:00:00.000Z',
          'photometry': [
            {'time': '2026-12-16T17:30:00.000Z', 'mjd': 61390.73, 'mag': 18.9, 'mag_err': 0.04, 'facility': 'ROAD', 'filter': 'GaiaSP(r)', 'band': 'ps1::r', 'accepted': true},
            {'time': '2026-12-16T18:30:00.000Z', 'mjd': 61390.77, 'mag': 19.8, 'mag_err': null, 'facility': 'LCO 1m', 'filter': 'GaiaSP(g)', 'band': 'ps1::g', 'accepted': false},
            {'time': '2003-09-14T03:17:00.000Z', 'mjd': 52896.14, 'mag': 17.1, 'mag_err': 0.03, 'facility': 'ATLAS', 'filter': 'ATLAS(o)', 'band': 'atlaso', 'accepted': false, 'archival': true},
          ]
        })),
        phone, act: () async {
      expect(find.text('Sent as the target AT2026abc'), findsOneWidget);
      expect(find.text('Message sent to the observers'), findsOneWidget);
      expect(find.textContaining('by a person'), findsOneWidget);
      expect(find.textContaining('2 points from BHTOM since its first detection'), findsOneWidget);
      expect(find.textContaining('1 earlier point from the survey archives'), findsOneWidget);
      expect(find.textContaining('ATLAS (ATLAS(o))'), findsNothing);
      expect(find.textContaining('ROAD (GaiaSP(r))  ·  accepted'), findsOneWidget);
      expect(find.text('Send to BHTOM'), findsNothing); // sent once
    });
    await shot(
        t,
        'brokers',
        const Scaffold(
            body: BrokersTab({
          'time': '2026-11-24T10:00:00.000Z', 'radius_arcsec': 3.0,
          'brokers': [
            {'broker': 'lasair', 'label': 'Lasair (ZTF)', 'status': 'match', 'object': 'ZTF21abasjty', 'sep_arcsec': 0.0127,
             'n_detections': 16, 'classification': 'AGN', 'classification_text': 'active galactic nucleus',
             'host': {'name': 'SDSSJ125804.05+475850.8', 'catalogue': 'MILLIQUAS/PS1', 'sep_arcsec': 0.322},
             'url': 'https://lasair-ztf.lsst.ac.uk/objects/ZTF21abasjty/'},
            {'broker': 'fink_lsst', 'label': 'Fink (Rubin)', 'status': 'none'},
            {'broker': 'antares', 'label': 'ANTARES', 'status': 'error', 'note': 'HTTPError: 500 Server Error'},
          ]
        })),
        phone, act: () async {
      expect(find.text('object found'), findsOneWidget);
      expect(find.text('ZTF21abasjty, 0.0127 arcsec from the position'), findsOneWidget);
      expect(find.text('AGN (active galactic nucleus)'), findsOneWidget);
      expect(find.text('no object at this position'), findsOneWidget);
      expect(find.text('no answer'), findsOneWidget);
    });
    // what the circulars report, by category, in the tabs of a follow-up
    final grbFollowUp = state.followups.firstWhere((f) => f['id'] == 'grb:1519536');
    await shot(t, 'reported_prompt', FollowUpScreen(grbFollowUp), phone, act: () async {
      await t.ensureVisible(find.text('Prompt emission'));
      await t.pumpAndSettle();
      await t.tap(find.text('Prompt emission'));
      await t.pumpAndSettle();
      expect(find.text('Duration T90'), findsOneWidget);
      expect(find.text('1.8 ± 0.3 s'), findsOneWidget);
      expect(find.text('(4.1 ± 0.5)e-7 erg/cm^2'), findsOneWidget);
      expect(find.text('15-150 keV  ·  GCN 90001'), findsOneWidget);
      // the light curve of the burst is with the prompt emission
      expect(find.text('Plots and images'), findsOneWidget);
      expect(find.text('light curve  ·  GCN 90001  ·  GRB 261017A: Swift detection of a burst'), findsOneWidget);
      expect(find.text('Pages about the event'), findsOneWidget);
      expect(find.text('https://example.org/grb261017A/'), findsOneWidget);
      expect(find.textContaining('skymap_1519536.png'), findsNothing); // with the sky view
      expect(find.textContaining('healpix_1519536.fit'), findsNothing); // in Available data
    });
    await shot(t, 'reported_afterglow', FollowUpScreen(grbFollowUp), phone, act: () async {
      await t.ensureVisible(find.text('Afterglow'));
      await t.pumpAndSettle();
      await t.tap(find.text('Afterglow'));
      await t.pumpAndSettle();
      expect(find.text('X-ray flux'), findsOneWidget);
      expect(find.text('(2.4 ± 0.4)e-11 erg/cm^2/s'), findsOneWidget);
      expect(find.text('Optical and infrared magnitudes'), findsOneWidget);
      expect(find.text('r = 24.3 ± 0.2'), findsOneWidget);
    });
    await shot(t, 'reported_spectroscopy', FollowUpScreen(grbFollowUp), phone, act: () async {
      await t.ensureVisible(find.text('Spectroscopy'));
      await t.pumpAndSettle();
      await t.tap(find.text('Spectroscopy'));
      await t.pumpAndSettle();
      expect(find.text('0.42 (spectroscopic)'), findsOneWidget);
      expect(find.text('Host galaxy'), findsOneWidget);
    });
    await shot(t, 'reported_data', FollowUpScreen(grbFollowUp), phone, act: () async {
      await t.ensureVisible(find.text('Available data'));
      await t.pumpAndSettle();
      await t.tap(find.text('Available data'));
      await t.pumpAndSettle();
      // the files only: plots and pages are in the tab they are about, the page of the mission nowhere
      expect(find.text('Data files'), findsOneWidget);
      expect(find.text('https://example.org/grb261017A/healpix_1519536.fit'), findsOneWidget);
      expect(find.text('Plots and images'), findsNothing);
      expect(find.textContaining('bat_lc.png'), findsNothing);
      expect(find.textContaining('example.org/mission'), findsNothing);
    });
    await shot(t, 'reported_sky_maps', FollowUpScreen(grbFollowUp), const Size(412, 2600), act: () async {
      await t.tap(find.text('Sky'));
      await t.pumpAndSettle();
      expect(find.text('Sky maps reported in GCN Circulars'), findsOneWidget);
      expect(find.text('https://example.org/grb261017A/skymap_1519536.png'), findsOneWidget);
    });
    await shot(t, 'reported_nothing', FollowUpScreen(state.followups.firstWhere((f) => f['id'] == 'gw:S261021fy')), phone,
        act: () async {
      await t.ensureVisible(find.text('Prompt emission'));
      await t.pumpAndSettle();
      await t.tap(find.text('Prompt emission'));
      await t.pumpAndSettle();
      expect(find.text('No circular about these alerts reports this.'), findsOneWidget);
    });
    await shot(t, 'followup_gw_only', FollowUpScreen(state.followups.firstWhere((f) => f['id'] == 'gw:S261021fy')), phone);
    await shot(t, 'system_phone', const Shell(), const Size(412, 1500), act: () => t.tap(find.text('System').last));
    await shot(t, 'settings', const SettingsScreen(), phone);
  });

  testWidgets('the end of a long circular is not left under the Android navigation bar', (t) async {
    for (final size in const [Size(412, 900), Size(900, 412)]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      t.view.padding = const FakeViewPadding(bottom: 48); // the navigation bar, drawn over the application
      addTearDown(t.view.reset);
      final st = AppState(Archive.memory());
      final body = '${List.generate(200, (i) => 'Line $i of the circular, long enough to wrap on a narrow screen and go on.').join('\n')}\nLAST LINE';
      st.archive.putDoc('circular/999', {'id': 999, 'subject': 'GRB 261017A: test', 'time': '2026-10-17T00:00:00Z', 'body': body});
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(AppScope(state: st, child: const MaterialApp(builder: clearOfSystemBars, home: CircularScreen(999))));
      await t.pumpAndSettle();
      final sc = t.state<ScrollableState>(find.byType(Scrollable).first);
      sc.position.jumpTo(sc.position.maxScrollExtent);
      await t.pumpAndSettle();
      expect(t.getRect(find.textContaining('LAST LINE')).bottom, lessThanOrEqualTo(size.height - 48), reason: '$size');
    }
  });

  testWidgets('the text of a screen is selected with the mouse and copied', (t) async {
    t.view.physicalSize = const Size(900, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final st = AppState(Archive.memory());
    st.archive.putDoc('circular/999',
        {'id': 999, 'subject': 'GRB 261017A: test', 'time': '2026-10-17T00:00:00Z', 'body': 'First line\nSecond line'});
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(AppScope(state: st, child: const MaterialApp(home: CircularScreen(999))));
    await t.pumpAndSettle();
    // from the subject to the end of the text: one selection across the paragraphs
    final from = t.getTopLeft(find.text('GRB 261017A: test')) + const Offset(1, 5);
    final to = t.getBottomRight(find.textContaining('Second line')) - const Offset(1, 3);
    final g = await t.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    await t.pump();
    await g.moveTo(to);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(copied, allOf(contains('GRB 261017A: test'), contains('First line'), contains('Second line')));
  });

  testWidgets('a GRB attached by position and time: its rule is drawn and told, the follow-up bears its name', (t) async {
    final st = AppState(Archive.memory());
    const why = 'GRB Fermi-GBM 818439723 attached to the optical transient ZTF26ackxdls by position and time only: '
        '45 deg away, the rule being within 2 x its 26.9 deg radius (20 % of the sky) and a first detection less than 3 days after it';
    final f = <String, dynamic>{
      'id': 'optical:ZTF26ackxdls', 'name': 'ZTF26ackxdls', 'title': 'GRB Fermi-GBM 818439723', 'origin': 'grb',
      'origin_name': 'Fermi-GBM 818439723', 'time': '2026-12-08T16:22:00Z', 'types': ['grb', 'optical'],
      'optical': 'ZTF26ackxdls', 'reasons': [why], 'candidate': true, 'notes': <String>[], 'too_far': false,
      'members': [
        {'key': 'grb:818439723', 'type': 'grb', 'id': '818439723', 'name': 'Fermi-GBM 818439723', 'time': '2026-12-08T16:22:00Z', 'instrument': 'Fermi-GBM'},
        {'key': 'optical:ZTF26ackxdls', 'type': 'optical', 'id': 'ZTF26ackxdls', 'name': 'ZTF26ackxdls', 'time': '2026-12-09T10:00:00Z', 'instrument': 'ZTF'},
      ],
    };
    st.archive.putDoc('followups', {'followups': [f]});
    st.archive.putDoc('sky', {
      'optical': [
        {'name': 'ZTF26ackxdls', 'ra': 141.4318, 'dec': 20.4553, 'time': '2026-12-09T10:00:00Z', 'grb_id': '818439723', 'superevents': <String>[]}
      ],
      'grb': [
        {'id': '818439723', 'instrument': 'Fermi-GBM', 'trigger': '818439723', 'time': '2026-12-08T16:22:00Z',
          'ra': 188.1, 'dec': 13.5333, 'err_deg': 26.87, 'xray': null, 'attach_scale': 2.0},
        // nothing attached to this one: no rule drawn
        {'id': '1', 'instrument': 'Fermi-GBM', 'trigger': '1', 'time': '2026-12-01T00:00:00Z', 'ra': 10.0, 'dec': -30.0, 'err_deg': 5.0, 'xray': null, 'attach_scale': 2.0},
      ],
      'nu': <Object>[], 'gw': <Object>[],
    });
    await shot(t, 'followup_grb_attach_rule', FollowUpScreen(f), const Size(1000, 900), st: st, act: () async {
      expect(find.text('GRB Fermi-GBM 818439723'), findsOneWidget); // the title
      expect(find.textContaining('by position and time only: 45 deg away'), findsWidgets);
      await t.tap(find.text('Sky'));
      await t.pumpAndSettle();
      expect(find.textContaining('thin circle: optical transients inside it were attached'), findsOneWidget);
    });
    expect(skyShare(53.74), '20 % of the sky');
    expect(skyShare(0.05), '0.0079 deg2');
  });

  testWidgets('a follow-up older than the fade window is in the archive, unless ready for a search', (t) async {
    final st = AppState(Archive.memory());
    final now = DateTime.now().toUtc();
    Map<String, dynamic> fu(String name, Duration age, {bool ready = false}) => {
          'id': 'optical:$name', 'name': name, 'title': 'Optical $name', 'origin': 'optical', 'origin_name': name,
          'time': now.subtract(age).toIso8601String(), 'types': ['optical'], 'optical': name,
          'reasons': ['optical transient confirmed as a kilonova (fading)'], 'candidate': true, 'notes': <String>[],
          'too_far': false, 'ready': ready,
          'members': [{'key': 'optical:$name', 'type': 'optical', 'id': name, 'name': name, 'time': now.subtract(age).toIso8601String()}],
          'current_until': now.subtract(age).add(const Duration(days: 6)).toIso8601String(),
        };
    st.archive.putDoc('followups', {
      'fade_days': 6,
      'followups': [fu('KN-NEW', const Duration(days: 2)), fu('KN-OLD', const Duration(days: 9)),
        fu('KN-OLD-READY', const Duration(days: 20), ready: true)],
    });
    await shot(t, 'candidates_current', const Scaffold(body: CandidatesScreen()), const Size(1000, 800), st: st, act: () async {
      expect(find.text('Current (2)'), findsOneWidget);
      expect(find.text('Archive (1)'), findsOneWidget);
      expect(find.text('Optical KN-NEW'), findsOneWidget);
      expect(find.text('Optical KN-OLD-READY'), findsOneWidget);
      expect(find.text('Optical KN-OLD'), findsNothing);
      await t.tap(find.text('Archive (1)'));
      await t.pumpAndSettle();
      expect(find.text('Optical KN-OLD'), findsOneWidget);
      expect(find.text('Optical KN-NEW'), findsNothing);
    });
  });

  testWidgets('a transient ready for a search is announced until it is opened', (t) async {
    final s3 = AppState(Archive.memory(), clientFactory: () => fixtureServer());
    s3.saveSettings(serverUrl: 'http://server:8765', token: 'lvktok', portalUrl: 'https://portal.example/login');
    await t.runAsync(s3.sync);
    expect(s3.readyUnseen, isEmpty); // both transients of the fixture already have a search
    final doc = jsonDecode(jsonEncode(s3.archive.doc('followups'))) as Map<String, dynamic>;
    ((doc['followups'] as List).firstWhere((f) => f['optical'] == 'FIX-KN-1') as Map)['ready'] = true;
    s3.archive.putDoc('followups', doc);
    expect(s3.readyUnseen.map((f) => f['optical']), ['FIX-KN-1']);
    await shot(t, 'ready_banner', const Shell(), phone, st: s3, act: () async {
      expect(find.textContaining('FIX-KN-1 is ready for a targeted search'), findsOneWidget);
      expect(find.textContaining('No search is started automatically'), findsOneWidget);
      await t.tap(find.text('Candidates').last);
      await t.pumpAndSettle();
      // first in the list, with its mark
      expect(find.textContaining('Ready for a targeted search: confirmed as a kilonova'), findsOneWidget);
    });
    await shot(t, 'ready_opened', const Shell(), phone, st: s3, act: () async {
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      expect(find.text('Follow-up'), findsOneWidget); // the page of the transient
      expect(s3.readyUnseen, isEmpty);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.textContaining('is ready for a targeted search'), findsNothing); // opened: the banner is gone
    });
  });

  testWidgets('portal closed banner', (t) async {
    final s2 = AppState(state.archive, clientFactory: () => fixtureServer(token: 'x'));
    await t.runAsync(s2.sync);
    expect(s2.conn.name, 'unauthorized');
  });
}
