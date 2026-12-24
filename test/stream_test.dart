import 'dart:async';
import 'dart:typed_data';

import 'package:pro_mpack/pro_mpack.dart';
import 'package:test/test.dart';

class Point {
  Point(this.x, this.y);

  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Point &&
          runtimeType == other.runtimeType &&
          x == other.x &&
          y == other.y;

  @override
  int get hashCode => x.hashCode ^ y.hashCode;
}

void main() {
  group('MessagePackStreamTransformer', () {
    late MessagePack mp;

    setUp(() {
      mp = MessagePack();
    });

    test('decodes simple streaming values', () async {
      final controller = StreamController<List<int>>();
      final stream = controller.stream.transform(mp.streamDecoder);

      final results = <dynamic>[];
      final subscription = stream.listen(results.add);

      controller
        ..add(mp.pack(123))
        ..add(mp.pack('hello'))
        ..add(mp.pack([1, 2, 3]));

      await controller.close();
      await subscription.cancel();

      expect(results, [
        123,
        'hello',
        [1, 2, 3],
      ]);
    });

    test('decodes values split across chunks', () async {
      final controller = StreamController<List<int>>();
      final stream = controller.stream.transform(mp.streamDecoder);

      final results = <dynamic>[];
      final subscription = stream.listen(results.add);

      final payload1 = mp.pack('this is a relatively long string');
      final payload2 = mp.pack({
        'key': 'value',
        'nested': [1, 2, 3],
      });

      final combined = Uint8List.fromList([...payload1, ...payload2]);

      // Feed byte by byte to force edge cases in the scanner
      for (final byte in combined) {
        controller.add([byte]);
        await Future<dynamic>.delayed(Duration.zero); // yield to event loop
      }

      await controller.close();
      await subscription.cancel();

      expect(results, [
        'this is a relatively long string',
        {
          'key': 'value',
          'nested': [1, 2, 3],
        },
      ]);
    });

    test('recovers from incomplete chunks gracefully', () async {
      final controller = StreamController<List<int>>();
      final stream = controller.stream.transform(mp.streamDecoder);

      final results = <dynamic>[];
      final subscription = stream.listen(results.add);

      final payload = mp.pack(List.generate(100, (i) => i));

      // Split payload in half
      final half = payload.length ~/ 2;

      controller.add(payload.sublist(0, half));
      await Future<dynamic>.delayed(const Duration(milliseconds: 10));
      expect(results, isEmpty, reason: 'Should not emit partial array');

      controller.add(payload.sublist(half));
      await controller.close();
      await subscription.cancel();

      expect(results, hasLength(1));
      expect(results.first, hasLength(100));
    });

    test('handles custom extensions in stream', () async {
      final mpCustom = MessagePack(
        extensions: (mp) {
          mp.register<Point>(
            extId: 10,
            encoder: (p, pk) {
              pk
                ..packInt(p.x)
                ..packInt(p.y);
            },
            decoder: (u, l) {
              final x = u.unpackInt()!;
              final y = u.unpackInt()!;
              return Point(x, y);
            },
          );
        },
      );

      final controller = StreamController<List<int>>();
      final stream = controller.stream.transform(mpCustom.streamDecoder);

      final results = <dynamic>[];
      final subscription = stream.listen(results.add);

      final point = Point(10, 20);
      final payload = mpCustom.pack(point);

      controller.add(payload);
      await controller.close();
      await subscription.cancel();

      expect(results, [point]);
    });

    test('reports a stream that ends inside a message', () async {
      final bytes = mp.packAll([
        1,
        {'a': 'hello'},
      ]);

      // Every cut inside the second message, header bytes included.
      for (var cut = 2; cut < bytes.length; cut++) {
        await expectLater(
          Stream<List<int>>.value(
            bytes.sublist(0, cut),
          ).transform(mp.streamDecoder),
          emitsInOrder([1, emitsError(isA<MessagePackFormatException>())]),
          reason: 'cut at $cut',
        );
      }
    });

    test('completes normally on a message boundary', () async {
      expect(
        await Stream<List<int>>.value(
          mp.packAll([1, 2]),
        ).transform(mp.streamDecoder).toList(),
        [1, 2],
      );
      expect(
        await const Stream<List<int>>.empty()
            .transform(mp.streamDecoder)
            .toList(),
        isEmpty,
      );
    });

    test('finds the same boundaries for every chunk size', () async {
      final custom = MessagePack(
        extensions: (mp) => mp.register<Point>(
          extId: 10,
          encoder: (p, pk) => pk
            ..packInt(p.x)
            ..packInt(p.y),
          decoder: (u, l) => Point(u.unpackInt()!, u.unpackInt()!),
        ),
      );
      // One value per wire shape: every length-prefix width and nesting kind.
      final values = <Object?>[
        null, true, 1, -1, 200, 70000, 1.5, Float(1.5), //
        '', 'short', 'x' * 40, 'y' * 300, 'z' * 70000,
        Uint8List(3), Uint8List(300), Uint8List(70000),
        <Object?>[],
        [
          1,
          [
            2,
            [3],
          ],
        ],
        List.filled(20, 7),
        List.filled(70000, 7),
        <Object?, Object?>{},
        {
          'k': {
            'n': [1, 2],
          },
        },
        {for (var i = 0; i < 20; i++) i: '$i'},
        DateTime.utc(2024), DateTime.utc(1960), Point(1, 2), Point(70000, -9),
        [
          Point(1, 2),
          {'p': Point(3, 4)},
        ],
      ];
      final bytes = custom.packAll(values);
      final expected = custom.unpackAll(bytes);

      for (final size in [1, 2, 3, 7, 64, 1000, 65536, bytes.length]) {
        final chunks = [
          for (var i = 0; i < bytes.length; i += size)
            bytes.sublist(i, (i + size).clamp(0, bytes.length)),
        ];
        expect(
          await Stream<List<int>>.fromIterable(
            chunks,
          ).transform(custom.streamDecoder).toList(),
          expected,
          reason: 'chunk size $size',
        );
      }
    });

    test('decoded binaries are not overwritten by later chunks', () async {
      final a = Uint8List(50)..fillRange(0, 50, 1);
      final b = Uint8List(50)..fillRange(0, 50, 2);
      final bytes = mp.packAll([a, b]);
      final chunks = [
        for (var i = 0; i < bytes.length; i += 9)
          bytes.sublist(i, (i + 9).clamp(0, bytes.length)),
      ];

      final out = await Stream<List<int>>.fromIterable(
        chunks,
      ).transform(mp.streamDecoder).toList();
      expect(out, [a, b]);
    });

    test('scan cost does not grow with the number of chunks', () async {
      // 64-byte chunks over ~850 KB. Rescanning from the start of the message
      // on every chunk takes tens of seconds here; one pass takes ~20 ms.
      final list = List.generate(200000, (i) => i);
      final bytes = mp.pack(list);
      final chunks = [
        for (var i = 0; i < bytes.length; i += 64)
          Uint8List.sublistView(bytes, i, (i + 64).clamp(0, bytes.length)),
      ];

      final out = await Stream<List<int>>.fromIterable(
        chunks,
      ).transform(mp.streamDecoder).toList();
      expect(out.single, list);
    }, timeout: const Timeout(Duration(seconds: 8)));

    test('rejects the reserved byte 0xc1', () async {
      await expectLater(
        Stream<List<int>>.value([1, 0xc1]).transform(mp.streamDecoder),
        emitsInOrder([1, emitsError(isA<FormatException>()), emitsDone]),
      );
    });
  });
}
