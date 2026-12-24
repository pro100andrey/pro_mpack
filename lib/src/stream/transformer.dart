import 'dart:async';
import 'dart:typed_data';

import '../core/exception.dart';
import '../message_pack.dart';
import 'scanner.dart';

/// A [StreamTransformer] that decodes a stream of MessagePack bytes
/// into a stream of Dart objects.
///
/// Chunk boundaries are irrelevant: a message may be split anywhere, and one
/// chunk may hold many messages. A resumable [MessagePackScanner] finds where
/// each message ends, looking at every byte once, and only complete messages
/// are decoded. A message that lies inside one chunk is decoded in place; one
/// that spans several chunks is first joined into a buffer of its own.
///
/// The incomplete message is held in memory until it ends, and its size is not
/// limited. Put your own limit in front when reading from untrusted peers.
///
/// The resulting stream ends with an error in these cases:
/// - [MessagePackFormatException] if the source ends inside a message;
/// - [FormatException] on a byte that cannot start a value;
/// - whatever `MessagePack.unpack` or the source stream throws.
///
/// `Socket` and `HttpRequest` are `Stream<Uint8List>`, so they need a cast:
///
/// ```dart
/// socket.cast<List<int>>().transform(mp.streamDecoder);
/// ```
class MessagePackStreamTransformer
    extends StreamTransformerBase<List<int>, dynamic> {
  /// Creates a new [MessagePackStreamTransformer] using the provided codec.
  const MessagePackStreamTransformer(this._mp);

  final MessagePack _mp;

  @override
  Stream<dynamic> bind(Stream<List<int>> stream) async* {
    final scanner = MessagePackScanner();
    // Chunks of the message that has started but not ended yet. The builder
    // never reuses a returned buffer, so decoded binary views stay intact.
    final pending = BytesBuilder(copy: false);

    await for (final data in stream) {
      final chunk = data is Uint8List ? data : Uint8List.fromList(data);
      var start = 0;

      while (start < chunk.length) {
        final end = scanner.scan(chunk, start);

        if (end < 0) {
          pending.add(Uint8List.sublistView(chunk, start));
          break;
        }

        var message = Uint8List.sublistView(chunk, start, end);
        if (pending.isNotEmpty) {
          pending.add(message);
          message = pending.takeBytes();
        }

        start = end;
        yield _mp.unpack<dynamic>(message);
      }
    }

    if (pending.isNotEmpty) {
      throw MessagePackFormatException(
        'The stream ended inside a message '
            '(${pending.length} bytes of it were received).',
        'The connection or file was probably cut off.',
      );
    }
  }
}
