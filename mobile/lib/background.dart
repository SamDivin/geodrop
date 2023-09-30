import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:workmanager/workmanager.dart';

import 'outbox.dart';
import 'network.dart';

const credentialsKey = 'geodrop.credentials.v1';
Future<Outbox> openMobileOutbox() async =>
    Outbox.open(p.join(await getDatabasesPath(), 'geodrop-v1.sqlite'));
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final raw = await const FlutterSecureStorage().read(key: credentialsKey);
    if (raw == null) return true;
    final c = jsonDecode(raw) as Map<String, dynamic>,
        outbox = await openMobileOutbox(),
        api = ApiTransport(c['origin'], c['token']);
    try {
      await outbox.sync(c['origin'], c['owner'], api);
      return true;
    } finally {
      api.close();
      await outbox.close();
    }
  });
}

Future<void> configureBackground() async {
  if (Platform.isAndroid) {
    await Workmanager().initialize(backgroundDispatcher);
    await Workmanager().registerPeriodicTask(
      'geodrop-outbox',
      'sync',
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }
}

Future<void> requestBackgroundSync() async {
  if (Platform.isAndroid) {
    await Workmanager().registerOneOffTask(
      'geodrop-outbox-now',
      'sync',
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
  }
}
