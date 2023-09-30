import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

String sha(Uint8List bytes) => sha256.convert(bytes).toString();
String uuid() {
  final b = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

abstract interface class SyncTransport {
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body);
}

class Outbox {
  final Database db;
  final int Function() now;
  Outbox._(this.db, this.now);
  static Future<Outbox> open(
    String path, {
    DatabaseFactory? factory,
    int Function()? clock,
  }) async {
    final database = await (factory ?? databaseFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE captures(id TEXT PRIMARY KEY,origin TEXT NOT NULL,owner TEXT NOT NULL,manifest TEXT NOT NULL,image BLOB NOT NULL,state TEXT NOT NULL DEFAULT \'PENDING\',upload_id TEXT,server_id TEXT,next_chunk INTEGER NOT NULL DEFAULT 0,attempts INTEGER NOT NULL DEFAULT 0,next_at INTEGER NOT NULL DEFAULT 0,lease_until INTEGER NOT NULL DEFAULT 0,lease_token TEXT,error TEXT,created_at INTEGER NOT NULL)',
          );
          await db.execute(
            'CREATE INDEX capture_ready ON captures(origin,owner,state,next_at)',
          );
        },
      ),
    );
    return Outbox._(
      database,
      clock ?? () => DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<String> capture({
    required String origin,
    required String owner,
    required String title,
    required double latitude,
    required double longitude,
    required double accuracyM,
    required Uint8List jpeg,
  }) async {
    if (title.trim().length < 3 ||
        title.trim().length > 140 ||
        !latitude.isFinite ||
        latitude.abs() > 90 ||
        !longitude.isFinite ||
        longitude.abs() > 180 ||
        !accuracyM.isFinite ||
        accuracyM < 0 ||
        accuracyM > 10000 ||
        jpeg.length < 4 ||
        jpeg.length > 2097152 ||
        jpeg[0] != 255 ||
        jpeg[1] != 216 ||
        jpeg[jpeg.length - 2] != 255 ||
        jpeg.last != 217) {
      throw ArgumentError('Invalid capture');
    }
    final id = uuid(),
        manifest = {
          'clientId': id,
          'title': title.trim(),
          'latitude': latitude,
          'longitude': longitude,
          'accuracyM': accuracyM,
          'capturedAt': DateTime.fromMillisecondsSinceEpoch(
            now(),
            isUtc: true,
          ).toIso8601String(),
          'imageHash': sha(jpeg),
          'imageBytes': jpeg.length,
          'chunkCount': (jpeg.length / 32768).ceil(),
        };
    await db.transaction(
      (tx) => tx.insert('captures', {
        'id': id,
        'origin': origin,
        'owner': owner,
        'manifest': jsonEncode(manifest),
        'image': jpeg,
        'created_at': now(),
      }),
    );
    return id;
  }

  Future<List<Map<String, Object?>>> list(String origin, String owner) =>
      db.query(
        'captures',
        where: 'origin=? AND owner=?',
        whereArgs: [origin, owner],
        orderBy: 'created_at DESC',
      );
  Future<void> retry(String id, String origin, String owner) => db
      .update(
        'captures',
        {'next_at': 0, 'error': null},
        where: "id=? AND origin=? AND owner=? AND state='PENDING'",
        whereArgs: [id, origin, owner],
      )
      .then((_) {});
  Future<Map<String, Object?>?> _claim(
    String origin,
    String owner,
    String token,
  ) => db.transaction((tx) async {
    final rows = await tx.query(
      'captures',
      where: "origin=? AND owner=? AND state!='SYNCED' AND next_at<=? AND lease_until<=?",
      whereArgs: [origin, owner, now(), now()],
      orderBy: 'created_at',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    await tx.update(
      'captures',
      {'state': 'SENDING', 'lease_until': now() + 60000, 'lease_token': token},
      where: 'id=?',
      whereArgs: [row['id']],
    );
    return row;
  }, exclusive: true);
  Future<void> _checkpoint(
    String id,
    String token,
    Map<String, Object?> values,
  ) async {
    final n = await db.update(
      'captures',
      {...values, 'lease_until': now() + 60000},
      where: 'id=? AND lease_token=?',
      whereArgs: [id, token],
    );
    if (n != 1) throw StateError('Sync lease lost');
  }

  Future<int> sync(
    String origin,
    String owner,
    SyncTransport transport, {
    int limit = 20,
  }) async {
    var completed = 0;
    for (var job = 0; job < limit; job++) {
      final token = uuid(), row = await _claim(origin, owner, token);
      if (row == null) break;
      final id = row['id'] as String;
      try {
        final manifest =
                jsonDecode(row['manifest'] as String) as Map<String, dynamic>,
            bytes = row['image'] as Uint8List;
        final upload = await transport.post('uploads', manifest),
            uploadId = upload['id'] as String,
            received = Set<int>.from(upload['received'] as List);
        await _checkpoint(id, token, {'upload_id': uploadId, 'error': null});
        for (var i = 0; i < (manifest['chunkCount'] as int); i++) {
          if (!received.contains(i)) {
            final chunk = Uint8List.sublistView(
              bytes,
              i * 32768,
              min((i + 1) * 32768, bytes.length),
            );
            await transport.post('uploads/$uploadId/chunks', {
              'index': i,
              'digest': sha(chunk),
              'data': base64Encode(chunk),
            });
          }
          await _checkpoint(id, token, {'next_chunk': i + 1});
        }
        final response = await transport.post('uploads/$uploadId/complete', {});
        await _checkpoint(id, token, {
          'state': 'SYNCED',
          'server_id': response['id'] as String,
          'lease_until': 0,
          'error': null,
        });
        await db.update(
          'captures',
          {'lease_until': 0, 'lease_token': null},
          where: 'id=? AND lease_token=?',
          whereArgs: [id, token],
        );
        completed++;
      } catch (e) {
        final attempts = (row['attempts'] as int) + 1,
            delay = min(3600000, 1000 * (1 << min(attempts, 12)));
        await db.update(
          'captures',
          {
            'state': 'PENDING',
            'attempts': attempts,
            'next_at': now() + delay,
            'lease_until': 0,
            'lease_token': null,
            'error': e.toString().substring(0, min(e.toString().length, 250)),
          },
          where: 'id=? AND lease_token=?',
          whereArgs: [id, token],
        );
        break;
      }
    }
    return completed;
  }

  Future<void> close() => db.close();
}
