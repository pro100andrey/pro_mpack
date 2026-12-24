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
}
