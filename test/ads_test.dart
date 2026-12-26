import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/ads.dart';
import 'package:liveza_mobile/api.dart';

void main() {
  test('reconoce imágenes por sus bytes, no por el nombre', () {
    expect(isImageBytes([0xFF, 0xD8, 0xFF, 0xE0]), isTrue);
    expect(isImageBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), isTrue);
    expect(isImageBytes('RIFF0000WEBP'.codeUnits), isTrue);
    expect(isImageBytes([0, 0, 0, 24, ...'ftypheic'.codeUnits]), isTrue);
    expect(isImageBytes('%PDF-1.7 ....'.codeUnits), isFalse);
    expect(isImageBytes('MZ\u0090\u0000'.codeUnits), isFalse);
    expect(isImageBytes([]), isFalse);
    expect(isVideoBytes([0, 0, 0, 24, ...'ftypisom'.codeUnits]), isTrue);
    expect(isVideoBytes([0, 0, 0, 24, ...'ftypheic'.codeUnits]), isFalse);
  });

  test('los montos no aceptan negativos, cero, letras ni decimales', () {
    for (final bad in ['', '-50', '0', '19', '5001', '12.5', 'abc']) {
      expect(amountError(bad), isNotNull, reason: bad);
    }
    expect(amountError('110'), isNull);
    expect(amountError('110', min: 111), isNotNull);
  });
}
