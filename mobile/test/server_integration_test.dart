import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:geodrop_mobile/outbox.dart';
import 'package:geodrop_mobile/network.dart';

class LostAck implements SyncTransport {
  final ApiTransport api;
  bool loseChunk = true, loseComplete = true;
  LostAck(this.api);
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final result = await api.post(path, body);
    if (path.endsWith('/chunks') && body['index'] == 1 && loseChunk) {
      loseChunk = false;
      throw const SocketException(
        'simulated connection loss after server accepted chunk',
      );
    }
    if (path.endsWith('/complete') && loseComplete) {
      loseComplete = false;
      throw const SocketException(
        'simulated response loss after PostgreSQL commit',
      );
    }
    return result;
  }
}

void main() {
  final server = Platform.environment['GEODROP_TEST_ORIGIN'];
  test(
    'real Flutter SQLite outbox -> NestJS -> PostGIS survives lost chunk/final ACK and reopen',
    () async {
      sqfliteFfiInit();
      final response = await http.post(
        Uri.parse('$server/apps/geodrop/api/session'),
        headers: {
          'Content-Type': 'application/json',
          'X-Requested-With': 'progression',
        },
        body: jsonEncode({
          'userId': 'amara',
          'password': 'demo-progress2023',
          'channel': 'mobile',
        }),
      );
      expect(response.statusCode, 201);
      final token = jsonDecode(response.body)['token'] as String,
          api = ApiTransport(server!, token),
          remote = LostAck(api),
          temp = await Directory.systemTemp.createTemp('geodrop-real-');
      var now = DateTime.now().millisecondsSinceEpoch;
      var box = await Outbox.open(
        '${temp.path}/outbox.sqlite',
        factory: databaseFactoryFfi,
        clock: () => now,
      );
      try {
        final bytes = await File('../tests/fixtures/site.jpg').readAsBytes();
        final clientId = await box.capture(
          origin: server,
          owner: 'amara',
          title: 'Native SQLite restart integration',
          latitude: -1.95,
          longitude: 30.06,
          accuracyM: 4.5,
          jpeg: bytes,
        );
        expect(await box.sync(server, 'amara', remote), 0);
        await box.close();
        box = await Outbox.open(
          '${temp.path}/outbox.sqlite',
          factory: databaseFactoryFfi,
          clock: () => now,
        );
        now += 60000;
        expect(
          await box.sync(server, 'amara', remote),
          0,
        ); // lost completion ACK after real commit
        await box.close();
        box = await Outbox.open(
          '${temp.path}/outbox.sqlite',
          factory: databaseFactoryFfi,
          clock: () => now,
        );
        now += 60000;
        expect(await box.sync(server, 'amara', remote), 1);
        final row = (await box.list(server, 'amara')).single;
        expect(row['id'], clientId);
        expect(row['state'], 'SYNCED');
        expect(row['server_id'], isNotNull);
        final listing = await http.get(
              Uri.parse('$server/apps/geodrop/api/inspections'),
              headers: {'Authorization': 'Bearer $token'},
            ),
            body = jsonDecode(listing.body);
        final matches = (body['inspections'] as List)
            .where((r) => r['id'] == row['server_id'])
            .toList();
        expect(matches.length, 1);
        expect(matches.single['image_hash'], sha(bytes));
        expect(body['spatialEngine'], 'PostGIS geography / GiST');
        final near = await http.get(
          Uri.parse(
            '$server/apps/geodrop/api/nearby?lat=-1.95&lon=30.06&radius=50',
          ),
          headers: {'Authorization': 'Bearer $token'},
        );
        expect(
          (jsonDecode(near.body)['inspections'] as List).any(
            (i) => i['id'] == row['server_id'],
          ),
          isTrue,
        );
        final image = await http.get(
          Uri.parse(
            '$server/apps/geodrop/api/inspections/${row['server_id']}/image',
          ),
          headers: {'Authorization': 'Bearer $token'},
        );
        expect(sha(image.bodyBytes), sha(bytes));
      } finally {
        await box.close();
        api.close();
        await temp.delete(recursive: true);
      }
    },
    skip: server == null
        ? 'Set GEODROP_TEST_ORIGIN to a disposable PostGIS-backed Nest service'
        : false,
  );
}
