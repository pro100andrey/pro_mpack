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

  // A controller rather than `async*`: a generator suspends and resumes for
  // every value it yields, which costs more than decoding a small message.
  @override
  Stream<dynamic> bind(Stream<List<int>> stream) {
    final controller = StreamController<dynamic>(sync: true);
    // Null until `listen` returns; a source may deliver data before that.
    StreamSubscription<List<int>>? source;
    var failed = false;

    void fail(Object error, StackTrace stackTrace) {
      if (failed) {
        return;
      }

      // Framing is lost after an error, so nothing further can be decoded.
      failed = true;
      unawaited(source?.cancel());
      controller.addError(error, stackTrace);
      unawaited(controller.close());
    }

    controller
      ..onListen = () {
        final decoder = _MessageAssembler(_mp, controller);
        source = stream.listen(
          (chunk) {
            if (failed) {
              return;
            }

            try {
              decoder.addChunk(chunk);
              // Decoders are user code and may throw anything.
              // ignore: avoid_catches_without_on_clauses
            } catch (error, stackTrace) {
              fail(error, stackTrace);
            }
          },
          onError: fail,
          onDone: () {
            if (failed) {
              return;
            }

            try {
              decoder.finish();
            } on MessagePackFormatException catch (error, stackTrace) {
              controller.addError(error, stackTrace);
            }
            unawaited(controller.close());
          },
        );

        if (failed) {
          unawaited(source?.cancel());
        }
      }
      ..onPause = (() => source?.pause())
      ..onResume = (() => source?.resume())
      ..onCancel = (() => source?.cancel());

    return controller.stream;
  }
}

/// Cuts incoming chunks into messages and sends the decoded values to a sink.
class _MessageAssembler {
  _MessageAssembler(this._mp, this._output);

  final MessagePack _mp;
  final StreamController<dynamic> _output;

  final _scanner = MessagePackScanner();

  /// Chunks of the message that has started but not ended yet. The builder
  /// never reuses a returned buffer, so decoded binary views stay intact.
  final _pending = BytesBuilder(copy: false);

  void addChunk(List<int> data) {
    final chunk = data is Uint8List ? data : Uint8List.fromList(data);
    var start = 0;

    // The listener may cancel while handling one of the values.
    while (start < chunk.length && _output.hasListener) {
      final end = _scanner.scan(chunk, start);

      if (end < 0) {
        _pending.add(Uint8List.sublistView(chunk, start));
        return;
      }

      var message = Uint8List.sublistView(chunk, start, end);
      if (_pending.isNotEmpty) {
        _pending.add(message);
        message = _pending.takeBytes();
      }

      start = end;
      _output.add(_mp.unpack<dynamic>(message));
    }
  }

  /// Checks that the source did not end inside a message.
  void finish() {
    if (_pending.isNotEmpty) {
      throw MessagePackFormatException(
        'The stream ended inside a message '
            '(${_pending.length} bytes of it were received).',
        'The connection or file was probably cut off.',
      );
    }
  }
}
