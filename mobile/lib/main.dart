import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'background.dart';
import 'network.dart';
import 'outbox.dart';

Uint8List compressImage(Uint8List source) {
  final decoded = img.decodeImage(source);
  if (decoded == null) throw ArgumentError('Unsupported photo');
  final upright = img.bakeOrientation(decoded),
      resized = (upright.width <= 1280 && upright.height <= 1280)
          ? upright
          : img.copyResize(
              upright,
              width: upright.width >= upright.height ? 1280 : null,
              height: upright.height > upright.width ? 1280 : null,
              maintainAspect: true,
            );
  return Uint8List.fromList(img.encodeJpg(resized, quality: 72));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await configureBackground();
  runApp(const GeoDropApp());
}

class GeoDropApp extends StatelessWidget {
  const GeoDropApp({super.key, this.home});
  final Widget? home;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'GeoDrop',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'Roboto',
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff33568f)),
      scaffoldBackgroundColor: const Color(0xfff0f3f7),
      cardTheme: const CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(28)),
        ),
      ),
    ),
    home: home ?? const FieldScreen(),
  );
}

class FieldScreen extends StatefulWidget {
  const FieldScreen({super.key, this.suppliedOutbox, this.suppliedCredentials});
  final Outbox? suppliedOutbox;
  final Map<String, dynamic>? suppliedCredentials;
  @override
  State<FieldScreen> createState() => _FieldState();
}

class _FieldState extends State<FieldScreen> with WidgetsBindingObserver {
  final origin = TextEditingController(),
      owner = TextEditingController(text: 'amara'),
      password = TextEditingController(),
      title = TextEditingController();
  final storage = const FlutterSecureStorage();
  Outbox? outbox;
  Map<String, dynamic>? credentials;
  List<Map<String, Object?>> rows = [];
  Uint8List? photo;
  Position? position;
  bool busy = false;
  String message = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  Future<void> _open() async {
    outbox = widget.suppliedOutbox ?? await openMobileOutbox();
    final raw = widget.suppliedCredentials != null
        ? jsonEncode(widget.suppliedCredentials)
        : await storage.read(key: credentialsKey);
    if (raw != null) {
      credentials = jsonDecode(raw);
      origin.text = credentials!['origin'];
      owner.text = credentials!['owner'];
    }
    await refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    origin.dispose();
    owner.dispose();
    password.dispose();
    title.dispose();
    if (widget.suppliedOutbox == null) {
      outbox?.close();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && credentials != null && !busy) {
      run(sync);
    }
  }

  Future<void> refresh() async {
    if (outbox == null) return;
    final c = credentials;
    final items = c == null
        ? <Map<String, Object?>>[]
        : await outbox!.list(c['origin'], c['owner']);
    if (mounted) setState(() => rows = items);
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh();
      }
    }
  }

  Future<void> login() async {
    final server = canonicalOrigin(origin.text);
    if (!kDebugMode && Uri.parse(server).scheme != 'https') {
      throw StateError('Release builds require HTTPS');
    }
    final response = await http
        .post(
          Uri.parse('$server/apps/geodrop/api/session'),
          headers: {
            'Content-Type': 'application/json',
            'X-Requested-With': 'progression',
          },
          body: jsonEncode({
            'userId': owner.text.trim(),
            'password': password.text,
            'channel': 'mobile',
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 201) {
      throw StateError('Sign-in failed (${response.statusCode})');
    }
    final body = jsonDecode(response.body);
    credentials = {
      'origin': server,
      'owner': body['user']['id'],
      'token': body['token'],
    };
    await storage.write(key: credentialsKey, value: jsonEncode(credentials));
    password.clear();
    await requestBackgroundSync();
    setState(
      () =>
          message = 'Field session ready. Capture stays local until verified.',
    );
  }

  Future<void> capturePhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (picked == null) return;
    final bytes = await compute(compressImage, await picked.readAsBytes());
    if (bytes.length > 2097152) {
      throw StateError('Photo too large after compression');
    }
    setState(() => photo = bytes);
  }

  Future<void> locate() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Enable device location');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw StateError('Location permission required');
    }
    final fix = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 30),
      ),
    );
    setState(() => position = fix);
  }

  Future<void> save() async {
    final c = credentials, p = position;
    if (c == null || p == null || photo == null || outbox == null) {
      throw StateError('Photo, GPS and a field session are required');
    }
    if (DateTime.now().difference(p.timestamp).inMinutes > 10) {
      throw StateError('Refresh the GPS fix before capture');
    }
    await outbox!.capture(
      origin: c['origin'],
      owner: c['owner'],
      title: title.text,
      latitude: p.latitude,
      longitude: p.longitude,
      accuracyM: p.accuracy,
      jpeg: photo!,
    );
    title.clear();
    setState(() {
      photo = null;
      position = null;
      message = 'Saved to SQLite. Safe to close the app or lose signal.';
    });
    await requestBackgroundSync();
  }

  Future<void> sync() async {
    final c = credentials;
    if (c == null || outbox == null) return;
    final api = ApiTransport(c['origin'], c['token']);
    try {
      final n = await outbox!.sync(c['origin'], c['owner'], api);
      if (mounted) {
        setState(
          () => message =
              '$n observations verified. Pending items keep their retry state.',
        );
      }
    } finally {
      api.close();
    }
  }

  Widget panel(Widget child, {bool dark = false}) => Card(
    color: dark ? const Color(0xff263f6b) : Colors.white,
    child: Padding(padding: const EdgeInsets.all(24), child: child),
  );
  Widget caption(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 10,
      letterSpacing: 2,
      color: Color(0xff7787a1),
      fontWeight: FontWeight.bold,
    ),
  );
  Widget cta(String text, VoidCallback? action) => FilledButton(
    onPressed: busy ? null : action,
    style: FilledButton.styleFrom(
      minimumSize: const Size(double.infinity, 52),
      padding: const EdgeInsets.fromLTRB(22, 8, 9, 8),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(text)),
        const SizedBox(width: 8),
        const CircleAvatar(
          radius: 17,
          backgroundColor: Color(0x22ffffff),
          child: Icon(Icons.north_east, size: 18, color: Colors.white),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final pending = rows.where((r) => r['state'] != 'SYNCED').length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text(
          'geo.drop',
          style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -1),
        ),
        actions: [
          if (credentials != null)
            IconButton(
              tooltip: 'Sign out · local captures remain',
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await storage.delete(key: credentialsKey);
                      credentials = null;
                      await refresh();
                      setState(() {});
                    }),
              icon: const Icon(Icons.logout),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            caption('FIELD NOTES / KIGALI'),
            const SizedBox(height: 15),
            const Text(
              'Go further.\nLose nothing.',
              style: TextStyle(
                fontSize: 48,
                height: 1,
                letterSpacing: -2,
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(height: 22),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(message, semanticsLabel: message),
              ),
            if (busy) const LinearProgressIndicator(),
            if (credentials == null)
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    caption('YOUR SECURE FIELD SESSION'),
                    TextField(
                      controller: origin,
                      decoration: const InputDecoration(
                        labelText: 'API origin · https://…',
                      ),
                      keyboardType: TextInputType.url,
                    ),
                    TextField(
                      controller: owner,
                      decoration: const InputDecoration(
                        labelText: 'Inspector ID',
                      ),
                    ),
                    TextField(
                      controller: password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                    ),
                    const SizedBox(height: 24),
                    cta('Enter the field', () => run(login)),
                    const SizedBox(height: 12),
                    const Text(
                      'Sign in online once. Your outbox is isolated by server and account.',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              )
            else ...[
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    caption('YOUR LOCAL OUTBOX'),
                    Text(
                      '$pending',
                      style: const TextStyle(
                        fontSize: 64,
                        height: 1.4,
                        color: Colors.white,
                      ),
                    ),
                    const Text(
                      'observations waiting to make it home',
                      style: TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 22),
                    cta('Sync now', () => run(sync)),
                    const SizedBox(height: 12),
                    const Text(
                      'SQLite first. 32 KiB chunks. No duplicate inspections.',
                      style: TextStyle(fontSize: 10, color: Colors.white60),
                    ),
                  ],
                ),
                dark: true,
              ),
              const SizedBox(height: 20),
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    caption('NEW OBSERVATION'),
                    const SizedBox(height: 10),
                    const Text(
                      'A detail worth keeping.',
                      style: TextStyle(fontSize: 24, letterSpacing: -1),
                    ),
                    TextField(
                      controller: title,
                      maxLength: 140,
                      decoration: const InputDecoration(
                        labelText: 'Inspection title',
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (photo != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.memory(
                          photo!,
                          height: 160,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    Wrap(
                      spacing: 10,
                      children: [
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => run(capturePhoto),
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: Text(
                            photo == null ? 'Take photo' : 'Retake photo',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => run(locate),
                          icon: const Icon(Icons.gps_fixed),
                          label: Text(
                            position == null ? 'Get GPS fix' : 'Refresh GPS',
                          ),
                        ),
                      ],
                    ),
                    if (position != null)
                      Text(
                        '${position!.latitude.toStringAsFixed(5)}, ${position!.longitude.toStringAsFixed(5)} · ±${position!.accuracy.round()}m',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                        ),
                      ),
                    const SizedBox(height: 16),
                    cta(
                      'Save safely offline',
                      photo != null && position != null
                          ? () => run(save)
                          : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    caption('NOTHING LEFT BEHIND'),
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text('Your first field note starts above.'),
                      ),
                    for (final r in rows)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          r['state'] == 'SYNCED'
                              ? Icons.verified_outlined
                              : Icons.cloud_upload_outlined,
                        ),
                        title: Text(
                          (jsonDecode(r['manifest'] as String) as Map)['title'],
                        ),
                        subtitle: Text(
                          r['error'] as String? ??
                              '${r['state']} · ${r['next_chunk']} chunks checkpointed',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: r['state'] == 'PENDING'
                            ? IconButton(
                                tooltip: 'Retry now',
                                icon: const Icon(Icons.refresh),
                                onPressed: busy
                                    ? null
                                    : () => run(() async {
                                        await outbox!.retry(
                                          r['id'] as String,
                                          credentials!['origin'],
                                          credentials!['owner'],
                                        );
                                        await sync();
                                      }),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Android: constrained WorkManager retry; scheduling is OS-controlled. iOS: foreground/resume sync only in this build.',
                style: TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ],
            const SizedBox(height: 25),
            caption('21 / 48 · FLUTTER + SQLITE + POSTGIS'),
          ],
        ),
      ),
    );
  }
}
