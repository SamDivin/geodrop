import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:geodrop_mobile/outbox.dart';

class FakeRemote implements SyncTransport {
  final manifests = <String, Map<String, dynamic>>{},
      chunks = <int, Uint8List>{};
  int completed = 0, calls = 0;
  int? loseChunk;
  bool loseCompletion = false, offline = false;
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    calls++;
    if (offline) throw const SocketException('airplane mode');
    if (path == 'uploads') {
      final id = body['clientId'] as String;
      final old = manifests[id];
      if (old != null && jsonEncode(old) != jsonEncode(body)) {
        throw StateError('Manifest mismatch');
      }
      manifests[id] = body;
      return {
        'id': 'upload-$id',
        'state': completed > 0 ? 'COMPLETE' : 'UPLOADING',
        'received': chunks.keys.toList(),
      };
    }
    if (path.endsWith('/chunks')) {
      final index = body['index'] as int,
          bytes = base64Decode(body['data'] as String);
      expect(sha(bytes), body['digest']);
      chunks[index] = bytes;
      if (loseChunk == index) {
        loseChunk = null;
        throw const SocketException('lost acknowledgement');
      }
      return {'received': index};
    }
    if (path.endsWith('/complete')) {
      final m = manifests.values.single;
      expect(chunks.length, m['chunkCount']);
      final image = BytesBuilder();
      for (var i = 0; i < chunks.length; i++) {
        image.add(chunks[i]!);
      }
      expect(sha(image.toBytes()), m['imageHash']);
      completed = 1;
      if (loseCompletion) {
        loseCompletion = false;
        throw const SocketException('lost final acknowledgement');
      }
      return {'id': 'inspection-once'};
    }
    throw StateError('Unexpected path');
  }
}

void main() {
  sqfliteFfiInit();
  late Directory temp;
  late Outbox box;
  late int now;
  late Uint8List jpeg;
  const origin = 'https://field.example', owner = 'amara';
  Future<String> capture() => box.capture(
    origin: origin,
    owner: owner,
    title: 'Roadside drainage',
    latitude: -1.95,
    longitude: 30.06,
    accuracyM: 4,
    jpeg: jpeg,
  );
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('geodrop-sqlite-');
    now = 1700000000000;
    box = await Outbox.open(
      '${temp.path}/outbox.sqlite',
      factory: databaseFactoryFfi,
      clock: () => now,
    );
    jpeg = Uint8List.fromList([
      255,
      216,
      ...List<int>.generate(74000, (i) => i % 251),
      255,
      217,
    ]);
  });
  tearDown(() async {
    await box.close();
    await temp.delete(recursive: true);
  });
  test('durably commits full JPEG, manifest and account scope before any network call', () async {
    final id = await capture();
    await box.close();
    box = await Outbox.open(
      '${temp.path}/outbox.sqlite',
      factory: databaseFactoryFfi,
      clock: () => now,
    );
    final row = (await box.list(origin, owner)).single;
    expect(row['id'], id);
    expect(row['image'], jpeg);
    expect(row['state'], 'PENDING');
    expect(await box.list(origin, 'eric'), isEmpty);
    expect(await box.list('https://other.example', owner), isEmpty);
  });
  test(
    'airplane mode keeps observations and backoff across reopen, then recovers',
    () async {
      await capture();
      final remote = FakeRemote()..offline = true;
      expect(await box.sync(origin, owner, remote), 0);
      final failed = (await box.list(origin, owner)).single;
      expect(failed['attempts'], 1);
      expect(failed['state'], 'PENDING');
      final calls = remote.calls;
      await box.close();
      box = await Outbox.open(
        '${temp.path}/outbox.sqlite',
        factory: databaseFactoryFfi,
        clock: () => now,
      );
      expect(await box.sync(origin, owner, remote), 0);
      expect(remote.calls, calls);
      now += 60000;
      remote.offline = false;
      expect(await box.sync(origin, owner, remote), 1);
      expect((await box.list(origin, owner)).single['state'], 'SYNCED');
    },
  );
  test('resumes accepted chunks after lost ACK and process restart without duplicate bytes', () async {
    await capture();
    final remote = FakeRemote()..loseChunk = 1;
    expect(await box.sync(origin, owner, remote), 0);
    expect(remote.chunks.keys, {0, 1});
    await box.close();
    box = await Outbox.open(
      '${temp.path}/outbox.sqlite',
      factory: databaseFactoryFfi,
      clock: () => now,
    );
    now += 60000;
    expect(await box.sync(origin, owner, remote), 1);
    expect(remote.manifests.length, 1);
    expect(remote.chunks.length, 3);
    expect((await box.list(origin, owner)).single['next_chunk'], 3);
  });
  test(
    'replays completion after server committed but final ACK was lost',
    () async {
      await capture();
      final remote = FakeRemote()..loseCompletion = true;
      expect(await box.sync(origin, owner, remote), 0);
      expect(remote.completed, 1);
      now += 60000;
      expect(await box.sync(origin, owner, remote), 1);
      expect(
        (await box.list(origin, owner)).single['server_id'],
        'inspection-once',
      );
      expect(remote.completed, 1);
      expect(await box.sync(origin, owner, remote), 0);
    },
  );
  test('leases serialize workers and reclaim a crashed SENDING row only after expiry', () async {
    final id = await capture();
    await box.db.update(
      'captures',
      {
        'state': 'SENDING',
        'lease_until': now + 60000,
        'lease_token': 'dead-process',
      },
      where: 'id=?',
      whereArgs: [id],
    );
    final remote = FakeRemote();
    expect(await box.sync(origin, owner, remote), 0);
    now += 60001;
    final result = await Future.wait([
      box.sync(origin, owner, remote),
      box.sync(origin, owner, remote),
    ]);
    expect(result.reduce((a, b) => a + b), 1);
    expect(remote.completed, 1);
  });
  test(
    'never syncs another account or another server and supports explicit retry',
    () async {
      final id = await capture();
      final remote = FakeRemote()..offline = true;
      expect(await box.sync(origin, 'eric', remote), 0);
      expect(await box.sync('https://other.example', owner, remote), 0);
      expect(remote.calls, 0);
      await box.sync(origin, owner, remote);
      await box.retry(id, origin, owner);
      remote.offline = false;
      expect(await box.sync(origin, owner, remote), 1);
    },
  );
  test('rejects malformed capture without partially inserting a row', () async {
    await expectLater(
      box.capture(
        origin: origin,
        owner: owner,
        title: 'x',
        latitude: 95,
        longitude: 30,
        accuracyM: 3,
        jpeg: jpeg,
      ),
      throwsArgumentError,
    );
    expect(await box.list(origin, owner), isEmpty);
  });
}
