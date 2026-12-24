import 'dart:convert';
import 'dart:typed_data';

import 'package:pro_mpack/pro_mpack.dart';
import 'package:test/test.dart';

void main() {
  group('Packer lifecycle', () {
    test('writing after takeBytes throws and leaks nothing', () {
      final p = Packer()..packInt(1);
      expect(p.takeBytes(), [1]);

      expect(() => p.packInt(2), throwsStateError);
      expect(() => p.pack('x'), throwsStateError);
      expect(p.takeBytes, throwsStateError);

      // The buffer went back to the pool; the next message must be clean.
      expect(serialize('next'), [0xa4, ...'next'.codeUnits]);
    });

    test('writing after dispose throws', () {
      final p = Packer()..dispose();
      expect(p.packNull, throwsStateError);
      expect(p.takeBytes, throwsStateError);
      expect(p.bytesWritten, 0);
    });

    test('a late dispose does not hand out a buffer that is in use', () {
      final first = Packer()..packInt(1);
      expect(first.takeBytes(), [1]);

      final second = Packer()..packString('second');
      first.dispose(); // must be a no-op
      final third = Packer()..packString('third');

      expect(deserialize(second.takeBytes()), 'second');
      expect(deserialize(third.takeBytes()), 'third');
    });

    test('takeBytes(dispose: false) keeps the packer usable', () {
      final p = Packer()..packInt(1);
      expect(p.takeBytes(dispose: false), [1]);

      p.packInt(2);
      expect(p.bytesWritten, 1);
      expect(p.takeBytes(), [2]);
    });

    test('takeBytes(copy: false) result survives later writes', () {
      final p = Packer()..packInt(1);
      final bytes = p.takeBytes(copy: false, dispose: false);
      p.packInt(2);
      expect(p.takeBytes(), [2]);
      expect(bytes, [1]);
    });
  });

  group('lazy iterables', () {
    test('are evaluated exactly once', () {
      var calls = 0;
      final evens = [1, 2, 3, 4].where((e) {
        calls++;
        return e.isEven;
      });

      expect(serialize(evens), [0x92, 2, 4]);
      expect(calls, 4);
    });

    test('stay well-formed when each pass yields a different length', () {
      var pass = 0;
      Iterable<int> shrinking() sync* {
        pass++;
        yield 1;
        if (pass == 1) {
          yield 2;
        }
      }

      expect(deserialize(serialize(shrinking())), [1, 2]);
    });

    test('sets and mapped lists encode as arrays', () {
      expect(serialize({1, 2}), [0x92, 1, 2]);
      expect(serialize([1, 2].map((e) => e * 2)), [0x92, 2, 4]);
    });
  });

  group('negative extension types', () {
    test('packExt writes the type as int8 for every header size', () {
      for (final size in [1, 2, 3, 4, 8, 16, 300, 70000]) {
        final viaBuilder = Packer()
          ..packExt(-5, (p) {
            for (var i = 0; i < size; i++) {
              p.packInt(1);
            }
          });
        final raw = Packer()
          ..packRawExtension(-5, Uint8List(size)..fillRange(0, size, 1));

        expect(viaBuilder.takeBytes(), raw.takeBytes(), reason: 'size $size');
      }
    });
  });
  group('extensions without a payload', () {
    test('leave no stray bytes behind', () {
      final p = Packer()
        ..packExt(5, (_) {})
        ..packInt(1);
      expect(p.takeBytes(), [0xc7, 0, 5, 1]);
    });

    test('round-trip through a codec, alone and in a group', () {
      final mp = MessagePack(
        extensions: (mp) => mp
          ..register<_Unit>(
            extId: 5,
            encoder: (_, _) {},
            decoder: (_, _) => const _Unit(),
          )
          ..registerGroup(
            extId: 6,
            builder: (g) => g.add<_OtherUnit>(
              subId: 1,
              encoder: (_, _) {},
              decoder: (_, _) => const _OtherUnit(),
            ),
          ),
      );

      expect(
        mp.unpack<dynamic>(mp.pack([const _Unit(), 1, const _OtherUnit(), 2])),
        [isA<_Unit>(), 1, isA<_OtherUnit>(), 2],
      );
    });
  });

  group('string headers', () {
    test('match the UTF-8 length around every limit', () {
      List<int> header(int n) => switch (n) {
        <= 31 => [0xa0 | n],
        <= 0xff => [0xd9, n],
        <= 0xffff => [0xda, n >> 8, n & 0xff],
        _ => [0xdb, n >> 24, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff],
      };

      for (final char in ['a', 'я', '世', '🚀']) {
        final width = utf8.encode(char).length;
        for (final limit in [0, 31, 0xff, 0xffff]) {
          for (var n = limit ~/ width - 1; n <= limit ~/ width + 1; n++) {
            if (n < 0) {
              continue;
            }
            // ASCII padding reaches the lengths that are not a multiple.
            for (var pad = 0; pad < width; pad++) {
              final text = char * n + 'x' * pad;
              final body = utf8.encode(text);
              final p = Packer()
                ..packInt(7)
                ..packString(text)
                ..packInt(9);
              expect(
                p.takeBytes(),
                [7, ...header(body.length), ...body, 9],
                reason: '$n × $char + $pad',
              );
            }
          }
        }
      }
    });
  });
}

class _Unit {
  const _Unit();
}

class _OtherUnit {
  const _OtherUnit();
}
