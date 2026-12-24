import 'dart:typed_data';

import 'package:pro_mpack/pro_mpack.dart';
import 'package:test/test.dart';

void main() {
  Unpacker unpacker(Object? value) => Unpacker(buffer: serialize(value));

  group('unpackArrayOf', () {
    test('returns a real typed list', () {
      final list = unpacker([1, 2, 3]).unpackArrayOf<int>();
      expect(list, [1, 2, 3]);
      expect(list.runtimeType, List<int>.empty().runtimeType);
      expect(unpacker(<int>[]).unpackArrayOf<int>(), isEmpty);
      expect(unpacker([1, null]).unpackArrayOf<int?>(), [1, null]);
    });

    test('rejects a wrong element, nil and other types while decoding', () {
      expect(
        () => unpacker([1, 'x']).unpackArrayOf<int>(),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => unpacker(null).unpackArrayOf<int>(),
        throwsA(isA<MessagePackFormatException>()),
      );
      expect(
        () => unpacker({1: 2}).unpackArrayOf<int>(),
        throwsA(isA<MessagePackFormatException>()),
      );
    });
  });

  group('unpackMapOf', () {
    test('returns a real typed, modifiable map', () {
      final map = unpacker({'a': 1, 'b': 2}).unpackMapOf<String, int>();
      expect(map, {'a': 1, 'b': 2});
      expect(map, isA<Map<String, int>>());
      map['c'] = 3;
      expect(map.keys, ['a', 'b', 'c']);

      final empty = unpacker(<String, int>{}).unpackMapOf<String, int>();
      empty['x'] = 1;
      expect(empty, {'x': 1});
    });

    test('rejects a wrong key, a wrong value and nil while decoding', () {
      expect(
        () => unpacker({1: 1}).unpackMapOf<String, int>(),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => unpacker({'a': 'x'}).unpackMapOf<String, int>(),
        throwsA(isA<TypeError>()),
      );
      expect(
        () => unpacker(null).unpackMapOf<String, int>(),
        throwsA(isA<MessagePackFormatException>()),
      );
    });
  });

  group('skip', () {
    test('passes over nesting of any depth', () {
      final bytes = Uint8List.fromList([
        ...List.filled(1000000, 0x91),
        0xc0,
        42,
      ]);
      final u = Unpacker(buffer: bytes)..skip();
      expect(u.unpackInt(), 42);
    });

    test('stops exactly after nested containers', () {
      final u = Unpacker(
        buffer: serializeAll([
          {
            'a': [
              1,
              {'b': <int>[]},
              [<String, int>{}, 'x' * 300],
            ],
            'c': DateTime.utc(2024),
          },
          'next',
        ]),
      )..skip();
      expect(u.unpackString(), 'next');
      expect(u.hasBytesAvailable, isFalse);
    });
  });

  test('unpack handles every header byte', () {
    for (var header = 0; header <= 0xff; header++) {
      // Zeros are a valid length, payload and child value for all formats
      // except timestamps, which are not reachable with type byte 0.
      final bytes = Uint8List(64)..[0] = header;
      if (header == 0xc1) {
        expect(
          () => Unpacker(buffer: bytes).unpack(),
          throwsA(isA<MessagePackFormatException>()),
        );
        continue;
      }

      final decoded = Unpacker(buffer: bytes)..unpack();
      final skipped = Unpacker(buffer: bytes)..skip();
      expect(
        decoded.offset,
        skipped.offset,
        reason: '0x${header.toRadixString(16)}',
      );
    }
  });
}
