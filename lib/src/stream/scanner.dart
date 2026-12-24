import 'dart:typed_data';

import '../core/constants.dart';
import '../core/grammar.dart';

/// Finds MessagePack message boundaries in a chunked byte stream without
/// decoding any values.
///
/// It walks the shared wire-format grammar (see `core/grammar.dart`), the same
/// table `Unpacker.skip()` uses, so the two cannot disagree on framing.
///
/// The scanner is resumable: everything it needs between chunks is a handful
/// of counters, so a chunk may end anywhere (even inside a length prefix) and
/// no byte is ever looked at twice. The walk is flat rather than recursive,
/// because skipping only requires knowing how many values are still
/// outstanding, not how they nest.
final class MessagePackScanner {
  /// Values that still have to be read to complete the current message.
  var _pendingValues = 1;

  /// Payload bytes that still have to be skipped.
  var _pendingBytes = 0;

  /// Length-prefix bytes that still have to be read.
  var _pendingPrefix = 0;

  /// The length prefix accumulated so far.
  var _prefix = 0;

  /// The shape whose length prefix is being read.
  MpShape _shape = MpShape.single;

  /// Advances through [chunk] from [start].
  ///
  /// Returns the offset just past the current message if it ends within
  /// [chunk], and gets ready for the next one. Returns `-1` if the whole chunk
  /// was consumed and the message continues in the next chunk.
  ///
  /// Throws [FormatException] on a byte that cannot start a value.
  int scan(Uint8List chunk, int start) {
    final end = chunk.length;
    var pos = start;

    while (true) {
      if (_pendingBytes > 0) {
        final available = end - pos;
        if (_pendingBytes > available) {
          _pendingBytes -= available;
          return -1;
        }
        pos += _pendingBytes;
        _pendingBytes = 0;
      }

      while (_pendingPrefix > 0) {
        if (pos == end) {
          return -1;
        }
        // Not a shift: 32-bit lengths would turn negative in JavaScript.
        _prefix = _prefix * 256 + chunk[pos++];
        if (--_pendingPrefix == 0) {
          _applyPrefix();
        }
      }

      if (_pendingBytes > 0) {
        continue;
      }

      if (_pendingValues == 0) {
        _pendingValues = 1;
        return pos;
      }

      if (pos == end) {
        return -1;
      }

      _readHeader(chunk[pos++]);
    }
  }

  void _readHeader(int header) {
    _pendingValues--;

    final shape = mpShapes[header];
    switch (shape) {
      case MpShape.single:
        break;
      case MpShape.fixed:
        _pendingBytes = mpFixedSkip[header];
      case MpShape.fixExt:
        _pendingBytes = 1 + mpFixedSkip[header]; // type byte + data
      case MpShape.fixStr:
        _pendingBytes = header & fFixStrDataMask;
      case MpShape.fixArray:
        _pendingValues += header & fFixCountMask;
      case MpShape.fixMap:
        _pendingValues += (header & fFixCountMask) * 2;
      case MpShape.strBin8 || MpShape.ext8:
        _expectPrefix(shape, 1);
      case MpShape.strBin16 ||
          MpShape.ext16 ||
          MpShape.array16 ||
          MpShape.map16:
        _expectPrefix(shape, 2);
      case MpShape.strBin32 ||
          MpShape.ext32 ||
          MpShape.array32 ||
          MpShape.map32:
        _expectPrefix(shape, 4);
      case MpShape.neverUsed:
        throw const FormatException('Invalid MessagePack format byte 0xc1');
      case MpShape.unknown:
        throw FormatException(
          'Unknown MessagePack format byte '
          '0x${header.toRadixString(16).padLeft(2, '0')}',
        );
    }
  }

  void _expectPrefix(MpShape shape, int width) {
    _shape = shape;
    _prefix = 0;
    _pendingPrefix = width;
  }

  /// Applies a completed length prefix: either payload bytes or child values.
  void _applyPrefix() {
    switch (_shape) {
      case MpShape.array16 || MpShape.array32:
        _pendingValues += _prefix;
      case MpShape.map16 || MpShape.map32:
        _pendingValues += _prefix * 2;
      case MpShape.ext8 || MpShape.ext16 || MpShape.ext32:
        _pendingBytes = _prefix + 1; // data + type byte
      case _:
        _pendingBytes = _prefix;
    }
  }
}
