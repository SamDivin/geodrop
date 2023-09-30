import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:geodrop_mobile/main.dart';
import 'package:geodrop_mobile/network.dart';

void main() {
  test(
    'compresses and resizes a real camera-sized image into a bounded JPEG',
    () {
      final source = img.Image(width: 2400, height: 1600);
      img.fill(source, color: img.ColorRgb8(70, 120, 90));
      final compressed = compressImage(
        Uint8List.fromList(img.encodePng(source)),
      );
      final decoded = img.decodeJpg(compressed)!;
      expect(decoded.width, 1280);
      expect(decoded.height, 853);
      expect(compressed.length, lessThan(2097152));
    },
  );
  test('normalizes origins and rejects credential-bearing, path and non-HTTP origins', () {
    expect(canonicalOrigin('https://field.example/'), 'https://field.example');
    for (final input in [
      'file:///tmp',
      'https://user:pass@field.example',
      'https://field.example/path',
      'https://field.example?key=1',
    ]) {
      expect(() => canonicalOrigin(input), throwsArgumentError);
    }
  });
}
