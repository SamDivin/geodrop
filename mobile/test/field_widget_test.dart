import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:geodrop_mobile/main.dart';
import 'package:geodrop_mobile/outbox.dart';

void main() {
  testWidgets(
    'native field interface renders its durable pending count and queue at 360px',
    (tester) async {
      sqfliteFfiInit();
      late Directory temp;
      late Outbox box;
      await tester.runAsync(() async {
        final fontPath = Platform.environment['GEODROP_TEST_FONT'];
        if (fontPath != null) {
          final loader = FontLoader('Roboto')
            ..addFont(
              File(fontPath).readAsBytes().then((b) => ByteData.sublistView(b)),
            );
          await loader.load();
          final icons = FontLoader(Icons.north_east.fontFamily!)
            ..addFont(
              File('${File(fontPath).parent.path}/MaterialIcons-Regular.otf')
                  .readAsBytes()
                  .then((b) => ByteData.sublistView(b)),
            );
          await icons.load();
        }
        temp = await Directory.systemTemp.createTemp('geodrop-widget-');
        box = await Outbox.open(
          '${temp.path}/local.sqlite',
          factory: databaseFactoryFfi,
        );
        await box.capture(
          origin: 'https://field.example',
          owner: 'amara',
          title: 'Roadside drainage',
          latitude: -1.95,
          longitude: 30.06,
          accuracyM: 4,
          jpeg: Uint8List.fromList([255, 216, 42, 255, 217]),
        );
      });
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      final boundaryKey = GlobalKey();
      try {
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: GeoDropApp(
              home: FieldScreen(
                suppliedOutbox: box,
                suppliedCredentials: const {
                  'origin': 'https://field.example',
                  'owner': 'amara',
                  'token': 'test-only-placeholder',
                },
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('observations waiting to make it home'),
          findsOneWidget,
        );
        expect(find.text('1'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final output = Platform.environment['GEODROP_SCREENSHOT_PATH'];
        if (output != null) {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(output).writeAsBytes(png!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.drag(find.byType(ListView).first, const Offset(0, -1000));
        await tester.pumpAndSettle();
        expect(find.text('Roadside drainage'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());

        await tester.runAsync(() async {
          await box.close();

          await temp.delete(recursive: true);
        });
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      }
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
