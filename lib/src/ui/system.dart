/// State of the pipeline as last read, outages, settings and export.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../archive.dart';
import '../notify.dart';
import '../state.dart';
import 'common.dart';
import 'logbook.dart';

String connTitle(Conn c) => switch (c) {
      Conn.ok => 'Connected to the server',
      Conn.noNetwork => 'No network connection',
      Conn.portalClosed => 'Virgo portal session closed or expired',
      Conn.unauthorized => 'LVK Targeted search token refused',
      Conn.serverError => 'The server answered with an error',
      Conn.notConfigured => 'Server not set',
      Conn.unknown => 'Not synced in this session',
    };

class SystemScreen extends StatelessWidget {
  const SystemScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final pal = Palette.of(context);
    final h = state.health;
    final read = state.archive.docTime('health');
    final listeners = ((h?['listeners'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final sync = (h?['runs_sync'] as Map?)?.cast<String, dynamic>();
    final store = (h?['store'] as Map?)?.cast<String, dynamic>();
    Widget card(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              ...children,
            ])));
    Widget line(IconData icon, Color color, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]));

    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      card('Link to the server', [
        line(state.conn == Conn.ok ? Icons.check_circle : Icons.info_outline,
            state.conn == Conn.ok ? Palette.good : (state.conn == Conn.unknown ? pal.muted : Palette.serious), connTitle(state.conn)),
        if (state.connMessage.isNotEmpty) Text(state.connMessage, style: Theme.of(context).textTheme.bodySmall),
        Text(
            state.lastSync == null
                ? 'Never synced.'
                : 'Last sync ${fmtTime(state.lastSync, seconds: false)} UTC (${fmtAgo(DateTime.now().toUtc().difference(state.lastSync!))} ago). '
                    'Access: ${state.lvk ? 'public and LVK runs' : 'public runs only'}.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          FilledButton.icon(onPressed: state.syncing ? null : state.sync, icon: const Icon(Icons.sync, size: 18), label: const Text('Sync')),
          OutlinedButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AppScope(state: state, child: const SettingsScreen()))),
              icon: const Icon(Icons.settings, size: 18),
              label: const Text('Settings')),
        ]),
      ]),
      if (h != null)
        card('Listeners, as read ${fmtTime(read, seconds: false)} UTC', [
          if (listeners.isEmpty) const Text('No listener has written a heartbeat in this store.'),
          for (final l in listeners) ...[
            line(l['alive'] == true ? Icons.check_circle : Icons.cancel, l['alive'] == true ? Palette.good : Palette.critical,
                '${l['source']} on ${l['host']}: ${l['alive'] == true ? 'running' : 'no heartbeat for ${fmtAgo(Duration(seconds: ((l['age_s'] as num?) ?? 0).round()))}'}'),
            Padding(
                padding: const EdgeInsets.only(left: 26, bottom: 6),
                child: Text(
                    'Started ${fmtTime(DateTime.tryParse(l['started'] as String? ?? ''), seconds: false)} UTC, restart number ${l['restarts']}. '
                    '${l['messages']} messages since (${l['skipped']} mock or test, ${l['failed']} failed), ${l['kafka_errors']} Kafka errors.'
                    '${_lastMessages(l)}'
                    '${l['last_error'] != null ? '\nLast error: ${(l['last_error'] as Map)['text']}' : ''}',
                    style: Theme.of(context).textTheme.bodySmall)),
          ],
        ]),
      if (h != null)
        card('Search and PE runs', [
          if (sync == null)
            const Text('Runs are written directly in the store (no copy from a cluster).')
          else
            line(
                ((sync['age_s'] as num?) ?? 0) < 3600 ? Icons.check_circle : Icons.warning_amber_rounded,
                ((sync['age_s'] as num?) ?? 0) < 3600 ? Palette.good : Palette.serious,
                'Last copy from the cluster ${fmtTime(DateTime.tryParse(sync['time'] as String? ?? ''), seconds: false)} UTC, '
                '${fmtAgo(Duration(seconds: ((sync['age_s'] as num?) ?? 0).round()))} before the server was read.'),
          if (store != null)
            Text(
                'Store: ${store['optical'] ?? store['candidates']} optical transients, ${store['gw']} GW alerts, ${store['grb']} GRB notices, '
                '${store['nu']} neutrino alerts, ${store['coinc']} coincidences, ${store['runs']} runs.',
                style: Theme.of(context).textTheme.bodySmall),
        ]),
      Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 0), child: Text('Outages and errors', style: Theme.of(context).textTheme.titleSmall)),
      LogList(query: const LogQuery(problemsOnly: true), shrink: true, key: ValueKey('problems${state.batch}')),
    ]);
  }

  static String _lastMessages(Map<String, dynamic> l) {
    final m = (l['last_message'] as Map?) ?? const {};
    if (m.isEmpty) return '';
    return '\nLast message: ${m.entries.map((e) => '${(e.key as String).split('.').last} ${fmtTime(DateTime.tryParse(e.value as String), seconds: false)}').join('; ')} UTC.';
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  TextEditingController? _url, _token, _virgo, _bhtom, _portal, _user, _pass, _cert, _mail;
  bool? _auto, _mailNew, _mailUpdates;
  bool _mailBusy = false, _mailOk = true, _notifyBusy = false;
  String _notifyMessage = '';
  String _mailMessage = '';
  bool _csv = false;
  DateTimeRange? _range;
  String? _optical;

  @override
  void dispose() {
    _url?.dispose();
    _token?.dispose();
    _virgo?.dispose();
    _bhtom?.dispose();
    _portal?.dispose();
    _user?.dispose();
    _pass?.dispose();
    _cert?.dispose();
    _mail?.dispose();
    super.dispose();
  }

  Future<void> _export(AppState state) async {
    final messenger = ScaffoldMessenger.of(context);
    final q = LogQuery(
        optical: _optical,
        from: _range == null ? null : DateTime.utc(_range!.start.year, _range!.start.month, _range!.start.day),
        to: _range == null ? null : DateTime.utc(_range!.end.year, _range!.end.month, _range!.end.day).add(const Duration(days: 1)));
    final n = state.archive.count(q);
    final text = exportEntries(state.archive, q, csv: _csv);
    final name = 'raven-kn-logbook${_optical != null ? '-$_optical' : ''}.${_csv ? 'csv' : 'json'}';
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final f = File(p.join((await getTemporaryDirectory()).path, name));
        await f.writeAsString(text);
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: name));
      } else {
        final loc = await getSaveLocation(suggestedName: name);
        if (loc == null) return;
        await File(loc.path).writeAsString(text);
        messenger.showSnackBar(SnackBar(content: Text('$n entries written to ${loc.path}')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  Future<void> _exportSettings(AppState state) async {
    final messenger = ScaffoldMessenger.of(context);
    const name = 'raven-kn-settings.json';
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final f = File(p.join((await getTemporaryDirectory()).path, name));
        await f.writeAsString(state.exportSettings());
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: name));
      } else {
        final loc = await getSaveLocation(suggestedName: name);
        if (loc == null) return;
        final f = File(loc.path);
        await f.writeAsString(state.exportSettings());
        if (Platform.isLinux) await Process.run('chmod', ['600', f.path]);
        messenger.showSnackBar(SnackBar(content: Text('Settings written to ${loc.path}')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  Future<void> _importSettings(AppState state) async {
    final messenger = ScaffoldMessenger.of(context);
    final String text;
    try {
      // Android gives no reliable type to a file received from elsewhere: any file can be chosen
      final f = await openFile(
          acceptedTypeGroups: [if (!Platform.isAndroid) const XTypeGroup(label: 'Settings', extensions: ['json'])]);
      if (f == null) return;
      if (await f.length() > 100000) throw const FormatException('too large for a settings file');
      text = await f.readAsString();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('The file could not be read: $e')));
      return;
    }
    final (d, why) = AppState.readSettings(text);
    if (d == null) {
      messenger.showSnackBar(SnackBar(content: Text(why)));
      return;
    }
    if (!mounted) return;
    final replaces = state.wouldReplaceData(d['server_url'] as String);
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Import these settings?'),
              content: Text('Server: ${d['server_url']}\n'
                  'Portal login: ${(d['portal_user'] as String?)?.isNotEmpty == true ? d['portal_user'] : 'none'}\n\n'
                  'They replace the settings of this device.'
                  '${replaces ? '\n\nThe local copy holds the logbook of\n${state.serverUrl}\nIt will be removed and replaced by the logbook of the new server.' : ''}'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
              ],
            ));
    if (ok != true || !mounted) return;
    state.importSettings(d);
    setState(() {
      _url!.text = state.serverUrl;
      _token!.text = state.token;
      _virgo!.text = state.virgoSearchToken;
      _bhtom!.text = state.bhtomToken;
      _portal!.text = state.portalUrl;
      _user!.text = state.portalUser;
      _pass!.text = state.portalPassword;
      _cert!.text = state.portalCertName;
      _auto = state.portalAuto;
      _mail!.text = state.alertEmail;
      _mailNew = state.alertEmail.isEmpty ? true : state.alertNew;
      _mailUpdates = state.alertEmail.isEmpty ? true : state.alertUpdates;
    });
    messenger.showSnackBar(const SnackBar(content: Text('Settings imported. Syncing.')));
    state.sync();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    _url ??= TextEditingController(text: state.serverUrl);
    _token ??= TextEditingController(text: state.token);
    _virgo ??= TextEditingController(text: state.virgoSearchToken);
    _bhtom ??= TextEditingController(text: state.bhtomToken);
    _portal ??= TextEditingController(text: state.portalUrl);
    _user ??= TextEditingController(text: state.portalUser);
    _pass ??= TextEditingController(text: state.portalPassword);
    _cert ??= TextEditingController(text: state.portalCertName);
    _auto ??= state.portalAuto;
    _mail ??= TextEditingController(text: state.alertEmail);
    _mailNew ??= state.alertEmail.isEmpty ? true : state.alertNew;
    _mailUpdates ??= state.alertEmail.isEmpty ? true : state.alertUpdates;
    final names = state.opticals.map((c) => c['name'] as String).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Server', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(controller: _url, decoration: const InputDecoration(labelText: 'Address of raven-kn serve', hintText: 'http://host.example.org:8765', border: OutlineInputBorder()), keyboardType: TextInputType.url, autocorrect: false),
        const SizedBox(height: 12),
        TextField(controller: _token, decoration: const InputDecoration(labelText: 'LVK Targeted search token', border: OutlineInputBorder()), obscureText: true, autocorrect: false, enableSuggestions: false),
        Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text('Reads the logbook, with the results obtained on LVK data. Kept for searches on LVK data outside the Virgo site.',
                style: Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height: 12),
        TextField(controller: _virgo, decoration: const InputDecoration(labelText: 'Virgo Targeted search token', border: OutlineInputBorder()), obscureText: true, autocorrect: false, enableSuggestions: false),
        Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
                'To start a targeted search on the Virgo site. '
                '${switch (state.virgoSearchStatus) {
                  'granted' => 'Accepted by the server at the last sync.',
                  'refused' => 'Refused by the server at the last sync.',
                  'not configured' => 'The server has no such token: no search can be started from here.',
                  _ => state.virgoSearchToken.isEmpty ? 'Not set.' : 'Not checked yet: the server did not say.',
                }}',
                style: Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height: 12),
        TextField(controller: _bhtom, decoration: const InputDecoration(labelText: 'BHTOM token', border: OutlineInputBorder()), obscureText: true, autocorrect: false, enableSuggestions: false),
        Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
                'Your own token of the BHTOM telescope network (bhtom.space), to send an optical transient there for follow-up, '
                'under your account. ${state.bhtomToken.isEmpty ? 'Not set: nothing can be sent from here.' : 'Set; BHTOM checks it when you send.'}',
                style: Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height: 12),
        TextField(controller: _portal, decoration: const InputDecoration(labelText: 'Address of the Virgo portal (for the automatic login)', hintText: 'https://portal.example.org/login', border: OutlineInputBorder()), keyboardType: TextInputType.url, autocorrect: false),
        const SizedBox(height: 20),
        Text('Virgo portal login', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(controller: _user, decoration: const InputDecoration(labelText: 'Portal login', border: OutlineInputBorder()), autocorrect: false, enableSuggestions: false),
        const SizedBox(height: 12),
        TextField(controller: _pass, decoration: const InputDecoration(labelText: 'Portal password', border: OutlineInputBorder()), obscureText: true, autocorrect: false, enableSuggestions: false),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Log in automatically'),
            subtitle: const Text('When the server is not reached, at opening and at each sync'),
            value: _auto!,
            onChanged: (v) => setState(() => _auto = v)),
        TextField(controller: _cert, decoration: const InputDecoration(labelText: 'Name on the portal certificate, if not the address', hintText: 'portal.example.org', border: OutlineInputBorder()), autocorrect: false),
        if (state.portalRefused)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber_rounded, color: Palette.serious, size: 18),
                const SizedBox(width: 6),
                const Expanded(child: Text('The portal refused this login. Automatic login is stopped until you save it again.')),
              ])),
        const SizedBox(height: 6),
        Text('The tokens, the portal login and its password are kept on this device, in the application\'s private storage, not encrypted. '
            'The password is sent only to the portal address above, over a verified HTTPS connection.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
                onPressed: () async {
                  final nav = Navigator.of(context);
                  if (state.wouldReplaceData(_url!.text)) {
                    final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                              title: const Text('Another server'),
                              content: Text('The local copy holds the logbook of\n${state.serverUrl}\n\n'
                                  'It will be removed and replaced by the logbook of the new server. Export it first if you want to keep it.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Replace')),
                              ],
                            ));
                    if (ok != true) return;
                  }
                  state.saveSettings(serverUrl: _url!.text, token: _token!.text, portalUrl: _portal!.text, virgoSearchToken: _virgo!.text, bhtomToken: _bhtom!.text);
                  state.savePortalLogin(user: _user!.text, password: _pass!.text, auto: _auto!, certName: _cert!.text);
                  nav.pop();
                  state.sync();
                },
                child: const Text('Save and sync'))),
        const Divider(height: 40),
        Text('Settings file', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 8, children: [
          FilledButton.tonalIcon(onPressed: () => _importSettings(state), icon: const Icon(Icons.upload_file, size: 18), label: const Text('Import settings')),
          OutlinedButton.icon(onPressed: () => _exportSettings(state), icon: const Icon(Icons.save_alt, size: 18), label: const Text('Export settings')),
        ]),
        const SizedBox(height: 6),
        Text('To set up another device, or this one again after an uninstall: the server, the tokens, the portal login and the email alerts, as saved here. '
            'The file holds the tokens and the portal password, not encrypted: keep it out of shared places.',
            style: Theme.of(context).textTheme.bodySmall),
        const Divider(height: 40),
        Text('Notifications on this device', style: Theme.of(context).textTheme.titleSmall),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('New candidate'),
            subtitle: Text('When a follow-up becomes a candidate; checked about every ${checkEvery.inMinutes} minutes, also when the application is closed'),
            value: state.notifyNew,
            onChanged: _notifyBusy || !notificationsSupported
                ? null
                : (v) async {
                    setState(() => _notifyBusy = true);
                    final why = await setNotifications(state, v);
                    if (!mounted) return;
                    setState(() {
                      _notifyBusy = false;
                      _notifyMessage = why ?? '';
                    });
                  }),
        if (_notifyMessage.isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(_notifyMessage, style: const TextStyle(color: Palette.serious))),
        Text(
            'This device asks the server itself: the server must be reachable from where the device is, so the portal session must be open, '
            'or "Log in automatically" set above. '
            '${Platform.isAndroid ? 'Android may space the checks further apart to save the battery.' : 'On Linux a systemd user timer makes the checks, while you are logged in.'}',
            style: Theme.of(context).textTheme.bodySmall),
        const Divider(height: 40),
        Text('Email alerts', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(controller: _mail, decoration: const InputDecoration(labelText: 'Address to alert', hintText: 'name@example.org', border: OutlineInputBorder()), keyboardType: TextInputType.emailAddress, autocorrect: false, enableSuggestions: false),
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('New candidate'),
            subtitle: const Text('When a follow-up becomes a candidate'),
            value: _mailNew!,
            onChanged: (v) => setState(() => _mailNew = v ?? false)),
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Candidate status updates'),
            subtitle: const Text('A step changes status, ready for a search, an alert joins or leaves, no longer a candidate'),
            value: _mailUpdates!,
            onChanged: (v) => setState(() => _mailUpdates = v ?? false)),
        Text(
            state.alertEmail.isEmpty || !(state.alertNew || state.alertUpdates)
                ? 'No email alert is set from this device.'
                : 'Set: ${state.alertEmail} receives ${[if (state.alertNew) 'new candidates', if (state.alertUpdates) 'status updates'].join(' and ')}.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        Text('The server sends the mails, also when this application is closed, and keeps the address. '
            'Untick both, or empty the address, and save to stop them.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Row(children: [
          FilledButton.tonalIcon(
              onPressed: _mailBusy
                  ? null
                  : () async {
                      setState(() => _mailBusy = true);
                      final r = await state.saveEmailAlerts(email: _mail!.text, onNew: _mailNew!, onUpdates: _mailUpdates!);
                      if (!mounted) return;
                      setState(() {
                        _mailBusy = false;
                        _mailOk = r.ok;
                        _mailMessage = r.message;
                      });
                    },
              icon: const Icon(Icons.mail_outline, size: 18),
              label: const Text('Save email alerts')),
          const SizedBox(width: 12),
          if (_mailMessage.isNotEmpty)
            Expanded(child: Text(_mailMessage, style: TextStyle(color: _mailOk ? null : Palette.serious))),
        ]),
        const Divider(height: 40),
        Text('Export the logbook', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String?>(
              value: _optical,
              items: [const DropdownMenuItem(value: null, child: Text('All entries')), for (final n in names) DropdownMenuItem(value: n, child: Text(n))],
              onChanged: (v) => setState(() => _optical = v)),
          ActionChip(
              avatar: const Icon(Icons.date_range, size: 18),
              label: Text(_range == null ? 'All dates' : '${fmtDay(_range!.start)} to ${fmtDay(_range!.end)}'),
              onPressed: () async {
                final r = await showDateRangePicker(context: context, firstDate: DateTime.utc(2015), lastDate: DateTime.now().add(const Duration(days: 1)), initialDateRange: _range);
                if (r != null) setState(() => _range = r);
              }),
          if (_range != null) IconButton(icon: const Icon(Icons.clear, size: 18), tooltip: 'All dates', onPressed: () => setState(() => _range = null)),
          SegmentedButton<bool>(
              segments: const [ButtonSegment(value: false, label: Text('JSON')), ButtonSegment(value: true, label: Text('CSV'))],
              selected: {_csv},
              onSelectionChanged: (s) => setState(() => _csv = s.first)),
          FilledButton.tonalIcon(onPressed: () => _export(state), icon: const Icon(Icons.download, size: 18), label: const Text('Export')),
        ]),
        const SizedBox(height: 6),
        Text('JSON keeps every value of each entry; CSV keeps the time, kind, names and summary.', style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}
