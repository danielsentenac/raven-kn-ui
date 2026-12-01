/// Notification of a new candidate on this device, also when the application is closed.
///
/// Nothing is pushed to the device: the system runs a short check from time to time
/// (WorkManager on Android, a systemd user timer on Linux), which reads the list of
/// follow-ups ([AppState.checkNewCandidates]) and shows a notification for each one
/// that became a candidate since the last reading.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';
import 'package:workmanager_linux/workmanager_linux.dart';

import 'archive.dart';
import 'state.dart';

const _task = 'check-candidates', _unique = 'raven-kn-candidates';

/// Time between two checks. Android does not go below 15 minutes, and waits longer
/// when it saves the battery.
const checkEvery = Duration(minutes: 15);

/// Counts the notifications opened while the application runs: the shell then shows the candidates.
final notificationOpened = ValueNotifier<int>(0);

final _plugin = FlutterLocalNotificationsPlugin();
bool _ready = false;

Future<String> databasePath() async {
  final dir = await getApplicationSupportDirectory();
  await Directory(dir.path).create(recursive: true);
  return p.join(dir.path, 'logbook.sqlite');
}

Future<void> _init() async {
  if (_ready) return;
  await _plugin.initialize(
      settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_candidate'),
          linux: LinuxInitializationSettings(defaultActionName: 'Open')),
      onDidReceiveNotificationResponse: (_) => notificationOpened.value++);
  _ready = true;
}

/// Title and text of the notification of the follow-up [f] that became a candidate.
(String, String) candidateText(Map<String, dynamic> f) {
  final reasons = ((f['reasons'] as List?) ?? const []).cast<String>();
  return ('New candidate: ${f['title'] ?? f['name'] ?? f['id']}', reasons.join('; '));
}

Future<void> _show(Map<String, dynamic> f) async {
  await _init();
  final (title, body) = candidateText(f);
  await _plugin.show(
      id: (f['id'] as String).hashCode & 0x7fffffff, // one per follow-up
      title: title,
      body: body,
      payload: f['id'] as String,
      notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails('candidates', 'New candidates',
              channelDescription: 'A follow-up of the pipeline became a candidate',
              importance: Importance.high,
              priority: Priority.high,
              styleInformation: BigTextStyleInformation(body)),
          linux: const LinuxNotificationDetails(urgency: LinuxNotificationUrgency.critical)));
}

/// What the system runs when the application is closed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Future<bool> check(String task, Map<String, dynamic>? input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final archive = Archive.open(await databasePath());
    try {
      archive.db.execute('PRAGMA busy_timeout = 5000'); // the application may be syncing
      final state = AppState(archive);
      if (!state.notifyNew) return true;
      for (final f in await state.checkNewCandidates()) {
        await _show(f);
      }
      return true;
    } finally {
      archive.close();
    }
  }

  if (Platform.isLinux) {
    WorkmanagerLinux.executeTask(check);
  } else {
    Workmanager().executeTask(check);
  }
}

/// On Linux the timer starts the application with arguments that ask for the check
/// alone, without window: true when that was the case (the process then ends here).
Future<bool> ranAsBackgroundCheck(List<String> args) async =>
    Platform.isLinux && await WorkmanagerLinux.maybeRunBackgroundTask(args, callbackDispatcher);

bool get notificationsSupported => Platform.isAndroid || Platform.isLinux;

/// Switches the periodic check on or off. Returns null when done, else why not.
Future<String?> setNotifications(AppState state, bool on) async {
  if (!notificationsSupported) return 'Notifications are not available on this system.';
  try {
    if (on) {
      await _init();
      if (Platform.isAndroid) {
        final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        if (await android?.requestNotificationsPermission() == false) {
          return 'Android does not let this application show notifications: allow them in the system settings.';
        }
      }
      await _register(replace: true);
    } else {
      await Workmanager().cancelByUniqueName(_unique);
    }
    state.setNotifyNew(on);
    return null;
  } catch (e) {
    return on ? 'The periodic check could not be set: $e' : 'The periodic check could not be removed: $e';
  }
}

Future<void> _register({required bool replace}) async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(_unique, _task,
      frequency: checkEvery,
      // Linux: the timer counts from the previous check, so the first one needs its own start
      initialDelay: Platform.isLinux ? const Duration(minutes: 1) : null,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: replace ? ExistingPeriodicWorkPolicy.replace : ExistingPeriodicWorkPolicy.keep);
}

/// At the opening of the application: the answer to a tapped notification, and on
/// Android the periodic check set again if the system lost it.
Future<void> startNotifications(AppState state) async {
  if (!notificationsSupported || !state.notifyNew) return;
  try {
    await _init();
    if (Platform.isAndroid) {
      if ((await _plugin.getNotificationAppLaunchDetails())?.didNotificationLaunchApp == true) notificationOpened.value++;
      await _register(replace: false);
    }
  } catch (_) {
    // the application works without them; Settings says why when the switch is used
  }
}
