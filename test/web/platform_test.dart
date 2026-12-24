// Runs on every platform: `dart test` (VM), `dart test -p node` (dart2js) and
// `dart test -p node -c dart2wasm`. Keep every int literal within ±(2^53 - 1)
// so the file still compiles to JavaScript.
import 'package:pro_mpack/pro_mpack.dart';
import 'package:test/test.dart';

const _maxSafe = 9007199254740991;

void main() {
  group('round-trips on every platform', () {
    for (final value in [
      0,
      127,
      128,
      0xFFFFFFFF,
      0x100000000,
      1798122218924,
      _maxSafe,
      -1,
      -33,
      -0x80000000,
      -0x80000001,
      -1099511627776,
      -_maxSafe,
    ]) {
      test('int $value', () {
        expect(deserialize(serialize(value)), value);
        expect(Unpacker(buffer: serialize(value)).unpackInt(), value);
      });
    }

    for (final value in [1.5, -0.1, 1e300, -1e300, 5e-324]) {
      test('double $value', () => expect(deserialize(serialize(value)), value));
    }

    test('non-finite doubles', () {
      expect(deserialize(serialize(double.infinity)), double.infinity);
      expect(
        deserialize(serialize(double.negativeInfinity)),
        double.negativeInfinity,
      );
      expect(deserialize(serialize(double.nan)), isNaN);
    });

    test('integers above 32 bits use the same bytes everywhere', () {
      expect(serialize(1798122218924), [
        0xcf, 0x00, 0x00, 0x01, 0xA2, 0xA8, 0x6F, 0xA5, 0xAC, //
      ]);
      expect(serialize(-1099511627776), [
        0xd3, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0, 0, //
      ]);
    });

    for (final date in [
      DateTime.utc(2024),
      DateTime.utc(2024, 1, 1, 0, 0, 0, 123, 456),
      DateTime.utc(2200, 6, 15, 12, 30, 45, 1),
      DateTime.utc(2700, 1, 1, 0, 0, 59, 999, 999),
      DateTime.utc(9999, 12, 31, 23, 59, 59, 999, 999),
      DateTime.utc(1969, 12, 31, 23, 59, 59, 999, 999),
      DateTime.utc(1960),
      DateTime.utc(1200, 1, 1, 0, 0, 59, 999, 999),
      DateTime.utc(1, 1, 1, 0, 0, 0, 0, 1),
    ]) {
      test('DateTime $date', () => expect(deserialize(serialize(date)), date));
    }

    test('a local DateTime keeps its instant', () {
      final local = DateTime(2024, 7, 1, 12, 0, 0, 5, 7);
      expect(deserialize(serialize(local)), local.toUtc());
    });
  });
}
