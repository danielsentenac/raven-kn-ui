/// Application state: settings, link to the server, and the sync that fills the archive.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'archive.dart';
import 'portal.dart';

class AppState extends ChangeNotifier {
  AppState(this.archive, {this.clientFactory, PortalLoginFn? portalLogin}) : _portalLogin = portalLogin ?? portalLoginDefault {
    final b = int.tryParse(archive.meta('batch') ?? '') ?? 0;
    batch = b;
    lastSync = DateTime.tryParse(archive.meta('last_sync') ?? '');
    conn = serverUrl.isEmpty ? Conn.notConfigured : Conn.unknown;
  }

  final Archive archive;
  final http.Client Function()? clientFactory;
  final PortalLoginFn _portalLogin;

  Conn conn = Conn.unknown;
  String connMessage = '';
  bool syncing = false;
  String progress = '';
  DateTime? lastSync;

  /// Number of the last sync; entries carry the number of the sync that brought them.
  int batch = 0;

  String get serverUrl => archive.meta('server_url') ?? '';
  /// The reading token ("LVK Targeted search token" in Settings).
  String get token => archive.meta('token') ?? '';

  /// The Virgo targeted-search token: needed to start a targeted search on the Virgo site.
  String get virgoSearchToken => archive.meta('virgo_search_token') ?? '';

  /// What the server said of that token at the last sync: `granted`, `refused`,
  /// `not configured` (the server has none), or null (no token here, or a server that does not know it).
  String? get virgoSearchStatus {
    final v = ((health?['targeted_search'] as Map?)?['virgo'] as Map?)?.cast<String, dynamic>();
    if (v == null || virgoSearchToken.isEmpty) return null;
    return v['configured'] != true ? 'not configured' : (v['granted'] == true ? 'granted' : 'refused');
  }
  /// Login page of the firewall portal, set in Settings; empty when not set.
  String get portalUrl => archive.meta('portal_url') ?? '';

  /// Name on the portal's certificate, when it is not the name in its address.
  String get portalCertName => archive.meta('portal_cert_name') ?? '';

  String get portalUser => archive.meta('portal_user') ?? '';
  String get portalPassword => archive.meta('portal_password') ?? '';
  bool get portalAuto => archive.meta('portal_auto') != '0';

  /// The portal refused these credentials: no automatic login until they are saved again
  /// (repeated refusals could lock the account).
  bool get portalRefused => archive.meta('portal_refused') == '1';

  bool get canAutoLogin => portalAuto && portalUrl.isNotEmpty && portalUser.isNotEmpty && portalPassword.isNotEmpty && !portalRefused;

  /// Whether a targeted search can be started from here: the server accepted the Virgo targeted-search token.
  bool get canStartSearch => virgoSearchStatus == 'granted';

  /// Asks the server for a targeted search of the optical transient [optical], on the
  /// data of the Virgo site ([data] `site`) or on the replayed O4 data (`replay`, a test).
  /// Returns null when the request is recorded (the local copy is then synced), else why not.
  Future<String?> requestSearch(String optical, {required String data, required String statistic}) async {
    final api = Api(serverUrl, token, client: clientFactory?.call(), virgoSearchToken: virgoSearchToken);
    try {
      await api.postJson('/api/optical/${Uri.encodeComponent(optical)}/search', {'data': data, 'statistic': statistic});
    } on ApiException catch (e) {
      return e.message;
    } catch (e) {
      return 'The request failed: $e';
    } finally {
      api.close();
    }
    archive.putDoc('optical/$optical', {...?archive.doc('optical/$optical'), 'stale': true}); // read again at the sync
    await sync();
    return null;
  }

  /// The user's own token of the BHTOM network: needed to make an optical transient a BHTOM target.
  String get bhtomToken => archive.meta('bhtom_token') ?? '';

  /// What the server does with BHTOM by itself: reads back the photometry (`configured`),
  /// and sends the new candidates (`automatic`). Null for a server that does not know BHTOM.
  Map<String, dynamic>? get bhtomServer => (health?['bhtom'] as Map?)?.cast<String, dynamic>();

  /// Asks the server to make the optical transient [optical] a target of the BHTOM network,
  /// under the account of [bhtomToken]. The target is public to the BHTOM community.
  /// Returns null when it is done (the local copy is then synced), else why not.
  Future<String?> sendToBhtom(String optical) async {
    if (bhtomToken.isEmpty) return 'Your BHTOM token is not set (Settings).';
    final api = Api(serverUrl, token, client: clientFactory?.call(), virgoSearchToken: virgoSearchToken);
    try {
      final r = (await api.postJson('/api/optical/${Uri.encodeComponent(optical)}/bhtom', const {}, headers: {'X-BHTOM-Token': bhtomToken}))['bhtom'] as Map?;
      if (r?['status'] == 'error') return 'BHTOM did not take it: ${r?['note'] ?? 'no reason given'}';
    } on ApiException catch (e) {
      return e.notFound ? 'This server does not send to BHTOM (older version), or does not know this transient.' : e.message;
    } catch (e) {
      return 'The request failed: $e';
    } finally {
      api.close();
    }
    archive.putDoc('optical/$optical', {...?archive.doc('optical/$optical'), 'stale': true}); // read again at the sync
    await sync();
    return null;
  }

  /// Address the server mails about the candidates, as last saved; empty when none.
  String get alertEmail => archive.meta('alert_email') ?? '';

  /// A mail when a follow-up becomes a candidate.
  bool get alertNew => archive.meta('alert_new') == '1';

  /// A mail when the status of a candidate changes.
  bool get alertUpdates => archive.meta('alert_updates') == '1';

  /// Asks the server to mail [email] about the candidates: each new one ([onNew]),
  /// each change of status ([onUpdates]); both false stops the mails. The server
  /// sends them and keeps the address. Returns whether it was set and what to tell.
  Future<({bool ok, String message})> saveEmailAlerts({required String email, required bool onNew, required bool onUpdates}) async {
    final address = email.trim();
    final on = onNew || onUpdates;
    if (address.isEmpty && alertEmail.isEmpty) return (ok: false, message: 'Give an address.');
    if (address.isEmpty && on) return (ok: false, message: 'Give an address.');
    final api = Api(serverUrl, token, client: clientFactory?.call(), virgoSearchToken: virgoSearchToken);
    try {
      // another address than the one saved: the previous one stops receiving
      if (alertEmail.isNotEmpty && alertEmail != address.toLowerCase() && (alertNew || alertUpdates)) {
        await api.postJson('/api/subscription', {'email': alertEmail, 'new': false, 'updates': false});
      }
      if (address.isEmpty) {
        _setAlerts('', false, false);
        return (ok: true, message: 'Email alerts stopped.');
      }
      final r = (await api.postJson('/api/subscription', {'email': address, 'new': onNew, 'updates': onUpdates}))['subscription'] as Map;
      _setAlerts(on ? r['email'] as String : '', r['new'] == true, r['updates'] == true);
      if (!on) return (ok: true, message: 'Email alerts stopped.');
      return (
        ok: true,
        message: r['mailed'] == true
            ? 'Saved. The server sent a confirmation to ${r['email']}.'
            : 'Saved, but the server could not send a mail: it may have no mail system.'
      );
    } on ApiException catch (e) {
      return (ok: false, message: e.notFound ? 'This server does not send mails: it runs an older version.' : e.message);
    } catch (e) {
      return (ok: false, message: 'The request failed: $e');
    } finally {
      api.close();
    }
  }

  /// A notification on this device for each new candidate, also when the application
  /// is closed: the system then runs [checkNewCandidates] from time to time.
  bool get notifyNew => archive.meta('notify_new') == '1';

  void setNotifyNew(bool on) {
    archive.setMeta('notify_new', on ? '1' : '0');
    notifyListeners();
  }

  /// Ids of the follow-ups that were candidates when last read; null before the first reading.
  Set<String>? get knownCandidates => archive.meta('known_candidates')?.split('\n').where((s) => s.isNotEmpty).toSet();

  /// Keeps the candidates of [followups] as the known ones; returns those that were not
  /// known (none at the first reading: what is already there is not announced).
  List<Map<String, dynamic>> _rememberCandidates(Map<String, dynamic> followups) {
    final now = ((followups['followups'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .where((f) => f['candidate'] == true && f['id'] is String)
        .toList();
    final known = knownCandidates;
    archive.setMeta('known_candidates', now.map((f) => f['id'] as String).join('\n'));
    return known == null ? const [] : now.where((f) => !known.contains(f['id'])).toList();
  }

  /// Reads the list of follow-ups only, and returns those that became candidates since
  /// the last reading (by this check or by a sync). Made to run without the screens,
  /// when the application is closed: nothing else is copied, the state of the link is
  /// left as it is. Logs in to the portal as [sync] does. Never throws: an empty list
  /// when the server is not reached.
  Future<List<Map<String, dynamic>>> checkNewCandidates() async {
    if (serverUrl.isEmpty) return const [];
    Future<Map<String, dynamic>> read() async {
      final api = Api(serverUrl, token, client: clientFactory?.call(), virgoSearchToken: virgoSearchToken);
      try {
        return await api.getJson('/api/followups');
      } finally {
        api.close();
      }
    }

    try {
      Map<String, dynamic> list;
      try {
        list = await read();
      } on ApiException catch (e) {
        if (e.conn != Conn.portalClosed || !canAutoLogin) return const [];
        final r = await _portalLogin(portalUrl, portalCertName, portalUser, portalPassword);
        if (r.refused) archive.setMeta('portal_refused', '1');
        if (!r.ok) return const [];
        list = await read();
      }
      return _rememberCandidates(list);
    } catch (_) {
      return const [];
    }
  }

  void _setAlerts(String email, bool onNew, bool onUpdates) {
    archive.setMeta('alert_email', email.isEmpty ? null : email);
    archive.setMeta('alert_new', onNew ? '1' : '0');
    archive.setMeta('alert_updates', onUpdates ? '1' : '0');
    notifyListeners();
  }

  void savePortalLogin({required String user, required String password, required bool auto, String? certName}) {
    archive.setMeta('portal_user', user.trim());
    archive.setMeta('portal_password', password);
    archive.setMeta('portal_auto', auto ? '1' : '0');
    if (certName != null) archive.setMeta('portal_cert_name', certName.trim());
    archive.setMeta('portal_refused', null);
    notifyListeners();
  }

  /// Whether saving [newUrl] would replace the local copy: it holds data from another server.
  bool wouldReplaceData(String newUrl) =>
      _norm(newUrl) != _norm(serverUrl) && (archive.count(const LogQuery()) > 0 || archive.doc('sky') != null);

  static String _norm(String url) => url.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();

  /// Saves the settings. A local copy belongs to one server: with another
  /// server address, the copy of the previous one is removed, so that the
  /// data of two stores are never mixed.
  void saveSettings({required String serverUrl, required String token, required String portalUrl, String? virgoSearchToken, String? bhtomToken}) {
    if (wouldReplaceData(serverUrl)) {
      archive.clearData();
      batch = 0;
      lastSync = null;
    }
    if (_norm(serverUrl) != _norm(this.serverUrl)) {
      // the email alerts were set on the previous server (which still sends them)
      archive.setMeta('alert_email', null);
      archive.setMeta('alert_new', null);
      archive.setMeta('alert_updates', null);
      archive.setMeta('known_candidates', null); // those of the new server are not news
    }
    archive.setMeta('server_url', serverUrl.trim());
    archive.setMeta('token', token.trim());
    if (virgoSearchToken != null) archive.setMeta('virgo_search_token', virgoSearchToken.trim());
    if (bhtomToken != null) archive.setMeta('bhtom_token', bhtomToken.trim());
    archive.setMeta('portal_url', portalUrl.trim());
    conn = serverUrl.trim().isEmpty ? Conn.notConfigured : Conn.unknown;
    connMessage = '';
    notifyListeners();
  }

  /// The settings as a file to carry to another device, or to keep before an
  /// uninstall: server, tokens, portal login with its password (not encrypted), email
  /// alerts as saved here. The notifications of the device are not in it.
  String exportSettings() => const JsonEncoder.withIndent('  ').convert({
        'raven_kn_logbook_settings': 1,
        'server_url': serverUrl,
        'token': token,
        'virgo_search_token': virgoSearchToken,
        'bhtom_token': bhtomToken,
        'portal_url': portalUrl,
        'portal_cert_name': portalCertName,
        'portal_user': portalUser,
        'portal_password': portalPassword,
        'portal_auto': portalAuto,
        'alert_email': alertEmail,
        'alert_new': alertNew,
        'alert_updates': alertUpdates,
      });

  /// The settings of [text] if it is a file of [exportSettings], else null and why.
  static (Map<String, dynamic>?, String) readSettings(String text) {
    final Object? d;
    try {
      d = jsonDecode(text);
    } catch (_) {
      return (null, 'This is not a settings file of the application (not JSON).');
    }
    if (d is! Map<String, dynamic> || d['raven_kn_logbook_settings'] == null) {
      return (null, 'This is not a settings file of the application.');
    }
    if (d['raven_kn_logbook_settings'] != 1) return (null, 'This settings file was written by a newer version of the application.');
    if (d['server_url'] is! String || (d['server_url'] as String).trim().isEmpty) return (null, 'This settings file names no server.');
    return (d, '');
  }

  /// Replaces the settings by those of a file read with [readSettings]. As in
  /// [saveSettings], the local copy of another server is removed.
  void importSettings(Map<String, dynamic> d) {
    String str(String k) => d[k] is String ? d[k] as String : '';
    saveSettings(serverUrl: str('server_url'), token: str('token'), portalUrl: str('portal_url'), virgoSearchToken: str('virgo_search_token'), bhtomToken: str('bhtom_token'));
    savePortalLogin(user: str('portal_user'), password: str('portal_password'), auto: d['portal_auto'] != false, certName: str('portal_cert_name'));
    // what the server was asked from the device that wrote the file
    _setAlerts(str('alert_email').trim().toLowerCase(), d['alert_new'] == true, d['alert_updates'] == true);
  }

  Map<String, dynamic>? get health => archive.doc('health');
  bool get lvk => health?['lvk'] == true;

  /// The optical transients, with their steps.
  List<Map<String, dynamic>> get opticals =>
      ((archive.doc('optical')?['optical'] as List?) ?? const []).cast<Map<String, dynamic>>();

  /// Alerts grouped by the links the pipeline made; a group may be a candidate.
  /// Follow-ups whose optical transient is ready for a targeted search (confirmed as a
  /// kilonova, within reach) with no search asked for yet, and that nobody has opened in
  /// this application since. Nothing starts a search but a person.
  List<Map<String, dynamic>> get readyUnseen =>
      followups.where((f) => f['ready'] == true && !readySeen.contains(f['optical'])).toList();

  Set<String> get readySeen => (archive.meta('ready_seen') ?? '').split('\n').where((s) => s.isNotEmpty).toSet();

  /// The transient was opened: its announcement leaves the banner.
  void markReadySeen(String optical) {
    final seen = readySeen;
    if (seen.add(optical)) {
      archive.setMeta('ready_seen', seen.join('\n'));
      notifyListeners();
    }
  }

  List<Map<String, dynamic>> get followups =>
      ((archive.doc('followups')?['followups'] as List?) ?? const []).cast<Map<String, dynamic>>();

  /// GCN Circulars linked to the alerts, oldest first, without their text
  /// (`circular/<number>` holds it); empty with a server that does not read them.
  List<Map<String, dynamic>> get circulars =>
      ((archive.doc('circulars')?['circulars'] as List?) ?? const []).cast<Map<String, dynamic>>();

  /// Entries brought by the last sync.
  int get newCount => batch == 0 ? 0 : archive.countBatch(batch);

  void _step(String what) {
    progress = what;
    notifyListeners();
  }

  /// Brings everything new from the server into the archive. Never throws:
  /// the outcome is in [conn] and [connMessage]. When the server is not
  /// reached and a portal login is stored, logs in to the portal and tries once more.
  Future<void> sync() async {
    if (syncing) return;
    if (serverUrl.isEmpty) {
      conn = Conn.notConfigured;
      connMessage = 'Set the server address in Settings';
      notifyListeners();
      return;
    }
    syncing = true;
    try {
      await _syncOnce();
      if (conn == Conn.portalClosed && portalAuto && portalRefused) {
        connMessage = 'Automatic login is stopped: the portal refused the stored login (save it again in Settings). $connMessage';
      }
      if (conn == Conn.portalClosed && canAutoLogin) {
        final first = connMessage;
        _step('Logging in to the Virgo portal');
        final r = await _portalLogin(portalUrl, portalCertName, portalUser, portalPassword);
        if (r.refused) archive.setMeta('portal_refused', '1');
        if (r.ok) {
          await _syncOnce();
          if (conn == Conn.ok) {
            connMessage = '${connMessage[0].toUpperCase()}${connMessage.substring(1)}, after logging in to the portal';
          } else if (conn == Conn.portalClosed) {
            connMessage = '$connMessage. The portal login succeeded (${r.message}) but the server is still not reached';
          }
        } else {
          conn = Conn.portalClosed;
          connMessage = 'Automatic login failed: ${r.message}'
              '${r.refused ? '. It will not be tried again until the login is saved again in Settings' : ''}. $first';
        }
      }
    } finally {
      syncing = false;
      progress = '';
      notifyListeners();
    }
  }

  Future<void> _syncOnce() async {
    _step('Contacting the server');
    final api = Api(serverUrl, token, client: clientFactory?.call(), virgoSearchToken: virgoSearchToken);
    try {
      final health = await api.getJson('/api/health');
      if (health['service'] != 'raven-kn') {
        throw ApiException(Conn.portalClosed, 'The answer does not come from the server');
      }
      archive.putDoc('health', health);
      final scope = health['lvk'] == true ? 'lvk' : 'public';
      final next = batch + 1;

      // journal: everything after the cursor of this access level
      var cursor = archive.meta('cursor_$scope') ?? '';
      var added = 0;
      final touched = <String>{};
      while (true) {
        _step('Reading the journal${added > 0 ? ' ($added new)' : ''}');
        final r = await api.getJson('/api/events?limit=2000&cursor=${Uri.encodeQueryComponent(cursor)}');
        final ev = (r['events'] as List?) ?? const [];
        added += archive.addEvents(ev, next);
        for (final e in ev.cast<Map<String, dynamic>>()) {
          final o = e['optical'] ?? e['candidate']; // 'candidate': the key of older servers
          if (o != null) touched.add(o as String);
        }
        cursor = r['cursor'] as String? ?? cursor;
        archive.setMeta('cursor_$scope', cursor);
        if (r['more'] != true) break;
      }

      // optical transients: the list, and the page of those that changed or are not stored yet
      _step('Reading the follow-ups');
      try {
        final fl = await api.getJson('/api/followups');
        archive.putDoc('followups', fl);
        _rememberCandidates(fl); // shown here: no notification for them
      } on ApiException catch (e) {
        if (!e.notFound) rethrow; // an older server: no follow-ups
      }
      // GCN Circulars: the list, and the text of those not stored yet or read again by the server
      try {
        final cl = await api.getJson('/api/circulars');
        for (final c in ((cl['circulars'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final key = 'circular/${c['id']}';
          final stored = archive.doc(key);
          if (stored != null && stored['received'] == c['received']) continue;
          try {
            archive.putDoc(key, await api.getJson('/api/circulars/${c['id']}'));
          } on ApiException catch (e) {
            if (!e.notFound) rethrow;
          }
        }
        archive.putDoc('circulars', cl);
      } on ApiException catch (e) {
        if (!e.notFound) rethrow; // an older server: no circulars
      }
      final list = await api.getJson('/api/optical');
      archive.putDoc('optical', list);
      final summaries = ((list['optical'] as List?) ?? const []).cast<Map<String, dynamic>>();
      final names = summaries.map((c) => c['name'] as String).toList();
      final scopeChanged = archive.meta('last_scope') != scope;
      for (final name in names) {
        final key = 'optical/$name';
        // also when the steps in the list differ from the stored page: the state can change
        // without a journal entry (a run copied from the cluster, a store rebuilt)
        // and when its BHTOM tab differs (a look at BHTOM, an advice that changed with time)
        final stored = archive.doc(key);
        final summary = summaries.firstWhere((c) => c['name'] == name);
        final same = stored != null &&
            stored['stale'] != true &&
            jsonEncode(stored['steps']) == jsonEncode(summary['steps']) &&
            stored['bhtom_state'] == summary['bhtom_state'];
        if (!touched.contains(name) && same && !scopeChanged) continue;
        _step('Reading $name');
        try {
          final d = await api.getJson('/api/optical/${Uri.encodeComponent(name)}');
          d['bhtom_state'] = summary['bhtom_state']; // the state of the list it was read for
          archive.putDoc(key, d);
          for (final run in ((d['runs'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
            final rn = run['run'] as String;
            final rd = await api.getJson('/api/runs/${Uri.encodeComponent(name)}/${Uri.encodeComponent(rn)}');
            archive.putDoc('run/$name/$rn', rd);
          }
        } on ApiException catch (e) {
          if (!e.notFound) rethrow;
        }
      }

      // sky: positions, and the maps not stored yet
      _step('Reading the sky maps');
      final sky = await api.getJson('/api/sky');
      archive.putDoc('sky', sky);
      for (final se in ((sky['gw'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final sid = se['superevent_id'] as String;
        for (final v in ((se['versions'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          for (final kind in ((v['maps'] as Map?) ?? const {}).keys) {
            final key = 'map/$sid/${v['version']}/$kind';
            if (archive.hasBlob(key)) continue;
            try {
              archive.putBlob(key, await api.getBytes('/api/gw/${Uri.encodeComponent(sid)}/map/${v['version']}/$kind'));
            } on ApiException catch (e) {
              if (!e.notFound) rethrow;
            }
          }
        }
      }

      if (added > 0 || batch == 0) {
        batch = next;
        archive.setMeta('batch', '$batch');
      }
      archive.setMeta('last_scope', scope);
      lastSync = DateTime.now().toUtc();
      archive.setMeta('last_sync', lastSync!.toIso8601String());
      conn = Conn.ok;
      connMessage = added == 0 ? 'Up to date' : '$added new entr${added == 1 ? 'y' : 'ies'}';
    } on ApiException catch (e) {
      conn = e.conn == Conn.ok ? Conn.serverError : e.conn;
      connMessage = e.message;
    } catch (e) {
      conn = Conn.serverError;
      connMessage = 'Sync failed: $e';
    } finally {
      api.close();
    }
  }
}

typedef PortalLoginFn = Future<PortalResult> Function(String portalUrl, String certName, String user, String password);

Future<PortalResult> portalLoginDefault(String portalUrl, String certName, String user, String password) =>
    portalLogin(portalUrl, certName, user, password);
