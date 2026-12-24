/// MessagePack serializer.
///
/// This library provides the [Packer] class, which is a low-level,
/// high-performance
/// MessagePack encoder.
library;

import 'dart:typed_data';

import 'package:pro_binary/pro_binary.dart';

import 'constants.dart';
import 'exception.dart';
import 'timestamp.dart';

/// Called by the [Packer] when it encounters a type it cannot natively
/// handle.
///
/// Writes the extension data directly to the provided [packer] and returns
/// `true` if handled, or `false` if the object is not a registered custom type.
typedef EncodeExt = bool Function(dynamic value, Packer packer);

/// A wrapper for explicitly serializing a [double] as a 32-bit float.
///
/// In MessagePack, Dart's `double` type (64-bit) is serialized as `float 64`
/// by default. Use [Float] to force serialization as `float 32`, saving 4 bytes
/// when full 64-bit precision is not required.
///
/// Example:
/// ```dart
/// packer.pack(Float(3.14)); // Encoded as float 32
/// ```
class Float {
  /// Creates a [Float] wrapper for the given [value].
  Float(this.value);

  /// The underlying double value.
  final double value;

  @override
  String toString() => 'Float($value)';
}

/// Internal packer state structure for the [Packer] extension type.
typedef _PackerState = ({BinaryWriter writer, dynamic encodeExt});

/// The single ext-header format table: maps an extension payload [length] to
/// its `(marker, headerSize)`. Consulted by both ext-write strategies — the
/// reserve-then-adjust path in [endExt] and the forward-write path in
/// `_writeExtHeader` — so the two cannot disagree on framing.
///
/// `headerSize` is the total header byte count including the marker and the
/// 1-byte type: `2` for fixext (no length field), `3`/`4`/`6` for ext8/16/32.
/// Lengths above [limitUint16] map to ext32; callers that cannot shift handle
/// the `> limitUint32` overflow themselves.
@pragma('vm:prefer-inline')
(int marker, int headerSize) _extHeaderFor(int length) => switch (length) {
  1 => (fFixExt1, 2),
  2 => (fFixExt2, 2),
  4 => (fFixExt4, 2),
  8 => (fFixExt8, 2),
  16 => (fFixExt16, 2),
  <= limitUint8 => (fExt8, 3),
  <= limitUint16 => (fExt16, 4),
  _ => (fExt32, 6),
};

/// Space reserved for an ext header before its payload is known: the size of an
/// ext8 header, which fits most objects and then needs no adjustment.
const _extHeaderReserve = 3;

/// Starts an extension whose payload is about to be written to [packer] and
/// returns the position to pass to [endExt].
///
/// Together they do what [Packer.packExt] does without a builder closure. Not
/// exported from `pro_mpack.dart`: leaving out [endExt] corrupts the output.
@pragma('vm:prefer-inline')
int beginExt(Packer packer) => packer._wr.reserve(_extHeaderReserve);

/// Completes the extension started at [start] by [beginExt]: picks the smallest
/// header for the payload and moves the payload if that differs from the
/// reserve.
void endExt(Packer packer, int type, int start) {
  final wr = packer._wr;
  final payloadStart = start + _extHeaderReserve;
  final payloadLength = wr.bytesWritten - payloadStart;

  final (marker, headerSize) = _extHeaderFor(payloadLength);

  if (headerSize < _extHeaderReserve) {
    wr.shiftBytes(payloadStart, wr.bytesWritten, start + headerSize);
  } else if (headerSize > _extHeaderReserve) {
    wr.insertGap(payloadStart, headerSize - _extHeaderReserve);
  }

  wr.setUint8(start, marker);

  switch (headerSize) {
    case 2:
      wr.setInt8(start + 1, type);
    case 3:
      wr
        ..setUint8(start + 1, payloadLength)
        ..setInt8(start + 2, type);
    case 4:
      wr
        ..setUint16(start + 1, payloadLength)
        ..setInt8(start + 3, type);
    case 6:
      wr
        ..setUint32(start + 1, payloadLength)
        ..setInt8(start + 5, type);
  }
}

/// A high-performance MessagePack serializer.
///
/// [Packer] uses a [BinaryWriter] from `pro_binary` to encode Dart objects
/// into the MessagePack binary format. It utilizes a pool-based buffer
/// strategy via `BinaryWriterPool` to minimize memory allocations.
///
/// **Usage:**
/// 1. Create a [Packer] (acquires a writer from the pool).
/// 2. Use [pack] to encode one or more objects.
/// 3. Call [takeBytes] to get the result and release the buffer back to the
/// pool.
///
/// Example:
/// ```dart
/// final packer = Packer();
/// packer.pack({'key': 'value', 'list': [1, 2, 3]});
/// final bytes = packer.takeBytes();
/// ```
extension type Packer._(_PackerState _st) {
  /// Creates a new [Packer] instance.
  ///
  /// * [encodeExt]: Optional callback for encoding custom extension types.
  /// * [initialBufferSize]: The initial capacity of the internal buffer.
  ///   The buffer will grow automatically if needed.
  Packer({EncodeExt? encodeExt, int initialBufferSize = 1024})
    : _st = (
        writer: BinaryWriterPool.acquire(initialBufferSize),
        encodeExt: encodeExt,
      );

  /// Encodes a single [value] to bytes, owning the full pool lifecycle.
  ///
  /// Acquires a [Packer], packs [value], returns its bytes, and always releases
  /// the buffer back to the pool — even on error. Use this instead of the
  /// acquire/`takeBytes`/`finally dispose` dance by hand.
  @pragma('vm:prefer-inline')
  static Uint8List encode(
    dynamic value, {
    EncodeExt? encodeExt,
    int initialBufferSize = 1024,
  }) {
    final p = Packer(
      encodeExt: encodeExt,
      initialBufferSize: initialBufferSize,
    );
    try {
      p.pack(value);
      return p.takeBytes();
    } finally {
      p.dispose();
    }
  }

  /// Encodes a sequence of [values] into one buffer, owning the pool lifecycle.
  ///
  /// The values are concatenated with no top-level array; the buffer is always
  /// released back to the pool, even on error.
  static Uint8List encodeAll(
    Iterable<dynamic> values, {
    EncodeExt? encodeExt,
    int initialBufferSize = 1024,
  }) {
    final p = Packer(
      encodeExt: encodeExt,
      initialBufferSize: initialBufferSize,
    );
    try {
      for (final value in values) {
        p.pack(value);
      }
      return p.takeBytes();
    } finally {
      p.dispose();
    }
  }

  /// The underlying [BinaryWriter].
  ///
  /// Releasing it detaches its buffer, so a disposed [Packer] throws a
  /// [StateError] instead of writing into a buffer that is in use elsewhere.
  @pragma('vm:prefer-inline')
  BinaryWriter get _wr => _st.writer;

  /// The custom extension encoder callback.
  @pragma('vm:prefer-inline')
  EncodeExt? get _ext => _st.encodeExt as EncodeExt?;

  /// The number of bytes currently written to the internal buffer.
  @pragma('vm:prefer-inline')
  int get bytesWritten => _wr.bytesWritten;

  /// Packs a boolean [value].
  @pragma('vm:prefer-inline')
  void packBool(bool? value) => value == null ? packNull() : _packBool(value);

  /// Packs an integer [value].
  @pragma('vm:prefer-inline')
  void packInt(int? value) => value == null ? packNull() : _packInt(value);

  /// Packs a [Float] wrapper as a 32-bit float.
  @pragma('vm:prefer-inline')
  void packFloat(Float? value) =>
      value == null ? packNull() : _packFloat(value);

  /// Packs a double as a 64-bit float.
  @pragma('vm:prefer-inline')
  void packDouble(double? value) =>
      value == null ? packNull() : _packDouble(value);

  /// Packs a [String] [value] using UTF-8 encoding.
  ///
  /// Throws [MessagePackSizeException] if byte length exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packString(String? value) =>
      value == null ? packNull() : _packString(value);

  /// Packs a binary [value].
  ///
  /// Throws [MessagePackSizeException] if length exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packBinary(Uint8List? value) =>
      value == null ? packNull() : _packBinary(value);

  /// Packs a [value] as a MessagePack array.
  ///
  /// A lazy iterable is evaluated once, into a temporary list.
  ///
  /// Throws [MessagePackSizeException] if length exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packArray(Iterable<dynamic>? value) =>
      value == null ? packNull() : _packArray(value);

  /// Packs a [Map] as a MessagePack map.
  ///
  /// Throws [MessagePackSizeException] if number of entries exceeds
  /// [limitUint32].
  @pragma('vm:prefer-inline')
  void packMap(Map<dynamic, dynamic>? value) =>
      value == null ? packNull() : _packMap(value);

  /// Writes only the MessagePack array header for an array of [count] elements
  /// (`fixarray`/`array16`/`array32`).
  ///
  /// The caller must then write exactly [count] values with the typed pack
  /// methods. This is the low-level dual of [packArray] for encoding an array
  /// element-by-element without building an intermediate collection; the bytes
  /// are identical to [packArray] over the equivalent values.
  ///
  /// Throws [MessagePackSizeException] if [count] exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packArrayLength(int count) {
    switch (count) {
      case <= 15:
        _wr.writeUint8(fFixArrayPrefix | count);
      case <= limitUint16:
        _wr.writeTaggedUint16(fArray16, count);
      case <= limitUint32:
        _wr.writeTaggedUint32(fArray32, count);
      default:
        throw const MessagePackSizeException(
          'Array is too big to be serialized with MessagePack.',
          'Ensure the Iterable has no more than 4,294,967,295 elements.',
        );
    }
  }

  /// Writes only the MessagePack map header for a map of [count] entries
  /// (`fixmap`/`map16`/`map32`).
  ///
  /// The caller must then write exactly [count] key/value pairs with the typed
  /// pack methods. This is the low-level dual of [packMap] for encoding a map
  /// entry-by-entry without building an intermediate collection; the bytes are
  /// identical to [packMap] over the equivalent entries.
  ///
  /// Throws [MessagePackSizeException] if [count] exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packMapLength(int count) {
    switch (count) {
      case <= 15:
        _wr.writeUint8(fFixMapPrefix | count);
      case <= limitUint16:
        _wr.writeTaggedUint16(fMap16, count);
      case <= limitUint32:
        _wr.writeTaggedUint32(fMap32, count);
      default:
        throw const MessagePackSizeException(
          'Map is too big to be serialized with MessagePack.',
          'Ensure the Map has no more than 4,294,967,295 key-value pairs.',
        );
    }
  }

  /// Packs a [DateTime] [value] using the standard MessagePack timestamp
  /// extension.
  ///
  /// Automatically chooses between 32-bit, 64-bit, and 96-bit timestamp formats
  /// based on the value's range and precision.
  @pragma('vm:prefer-inline')
  void packTimestamp(DateTime? value) =>
      value == null ? packNull() : _packTimestamp(value);

  //Base

  /// Encodes [value] into MessagePack format and writes it to the buffer.
  ///
  /// Supports all standard MessagePack types:
  /// - `null` → nil
  /// - `bool` → true/false
  /// - `int` → positive/negative fixint, uint8-64, int8-64
  /// - `double` → float 64
  /// - [Float] → float 32
  /// - `String` → fixstr, str8-32
  /// - `Uint8List`/`ByteData` → bin8-32
  /// - `Iterable` → fixarray, array16-32
  /// - `Map` → fixmap, map16-32
  /// - `DateTime` → timestamp extension (-1)
  /// - Custom types via [EncodeExt]
  ///
  /// Throws a [MessagePackUnsupportedTypeException] if the value type is not
  /// natively supported and no [EncodeExt] was provided or handled the type.
  /// Throws a [MessagePackSizeException] if a string or collection exceeds
  /// the 4GB MessagePack limit.
  @pragma('vm:never-inline')
  void pack(dynamic value) {
    switch (value) {
      case null:
        packNull();
      case bool():
        _packBool(value);
      case int():
        // In JavaScript a large or infinite double also matches `int`.
        if (isJsNumbers &&
            (value > limitJsSafeInt || value < -limitJsSafeInt)) {
          _packDouble(value.toDouble());
        } else {
          _packInt(value);
        }
      case Float():
        _packFloat(value);
      case double():
        _packDouble(value);
      case String():
        _packString(value);
      case Uint8List():
        _packBinary(value);
      case Iterable():
        _packArray(value);
      case ByteData():
        _packBinary(
          value.buffer.asUint8List(
            value.offsetInBytes,
            value.lengthInBytes,
          ),
        );
      case Map():
        _packMap(value);
      case DateTime():
        _packTimestamp(value);
      case _:
        // Callback writes directly to this Packer if it handles the type.
        if (_ext != null && (_ext!).call(value, this)) {
          return;
        }

        throw MessagePackUnsupportedTypeException(
          value.runtimeType,
          "Don't know how to serialize type ${value.runtimeType}",
          'Register an extension for this type.',
        );
    }
  }

  /// Packs a `null` value.
  @pragma('vm:prefer-inline')
  void packNull() {
    _wr.writeUint8(fNil);
  }

  /// Packs a custom extension payload.
  ///
  /// The [builder] receives the current [Packer] to write the payload.
  /// The payload is written straight into the output buffer; its header is
  /// filled in afterwards, once the payload size is known.
  void packExt(int type, void Function(Packer) builder) {
    if (type < -128 || type > 127) {
      throw const MessagePackConfigurationException(
        'Type must be in the range of -128 to 127.',
        'Ensure your custom extension ID is between -128 and 127.',
      );
    }

    final start = beginExt(this);
    builder(this);
    endExt(this, type, start);
  }

  /// Writes a MessagePack ext format with the given [type] and [data].
  ///
  /// * [type]: Extension type ID (-128..127).
  /// * [data]: Raw binary payload for the extension.
  ///
  /// Throws [MessagePackConfigurationException] if [type] is out of range.
  /// Throws [MessagePackSizeException] if [data] length exceeds [limitUint32].
  @pragma('vm:prefer-inline')
  void packRawExtension(int type, Uint8List data) {
    if (type < -128 || type > 127) {
      throw const MessagePackConfigurationException(
        'Type must be in the range of -128 to 127.',
        'Ensure your custom extension ID is between -128 and 127.',
      );
    }

    _writeExtHeader(type, data.length);
    _wr.writeBytes(data);
  }

  @pragma('vm:prefer-inline')
  void _writeExtHeader(int type, int length) {
    if (length > limitUint32) {
      throw const MessagePackSizeException(
        'Extension payload is too large.',
        'Ensure the encoded extension data size does not '
            'exceed 4,294,967,295 bytes.',
      );
    }

    final (marker, headerSize) = _extHeaderFor(length);

    _wr.writeUint8(marker);
    switch (headerSize) {
      case 3:
        _wr.writeUint8(length);
      case 4:
        _wr.writeUint16(length);
      case 6:
        _wr.writeUint32(length);
      // headerSize 2 → fixext, no length field
    }

    _wr.writeInt8(type);
  }

  /// Packs a boolean [value].
  @pragma('vm:prefer-inline')
  void _packBool(bool value) {
    _wr.writeUint8(value ? fTrue : fFalse);
  }

  /// Packs an integer [value].
  @pragma('vm:prefer-inline')
  void _packInt(int value) {
    value >= 0 ? _packPositiveInt(value) : _packNegativeInt(value);
  }

  /// Internal: Packs a positive integer using the most compact format.
  @pragma('vm:prefer-inline')
  void _packPositiveInt(int value) {
    switch (value) {
      case <= limitInt8:
        _wr.writeUint8(value);
      case <= limitUint8:
        _wr.writeTaggedUint8(fUint8, value);
      case <= limitUint16:
        _wr.writeTaggedUint16(fUint16, value);
      case <= limitUint32:
        _wr.writeTaggedUint32(fUint32, value);
      default:
        _wr.writeTaggedUint64(fUint64, value);
    }
  }

  /// Internal: Packs a negative integer using the most compact format.
  @pragma('vm:prefer-inline')
  void _packNegativeInt(int value) {
    switch (value) {
      case >= limitNegFixInt:
        _wr.writeInt8(value);
      case >= limitNegInt8:
        _wr.writeTaggedInt8(fInt8, value);
      case >= limitNegInt16:
        _wr.writeTaggedInt16(fInt16, value);
      case >= limitNegInt32:
        _wr.writeTaggedInt32(fInt32, value);
      default:
        _wr.writeTaggedInt64(fInt64, value);
    }
  }

  /// Packs a [Float] wrapper as a 32-bit float.
  @pragma('vm:prefer-inline')
  void _packFloat(Float value) {
    _wr.writeTaggedFloat32(fFloat32, value.value);
  }

  /// Packs a double as a 64-bit float.
  @pragma('vm:prefer-inline')
  void _packDouble(double value) {
    _wr.writeTaggedFloat64(fFloat64, value);
  }

  /// Packs a [String] [value] using UTF-8 encoding.
  ///
  /// The header size depends on the UTF-8 length, which is only known once the
  /// string is encoded. Instead of scanning it twice, assume one byte per
  /// UTF-16 unit, which is exact for ASCII, and make room afterwards in the
  /// rare case when the real length needs a larger header.
  ///
  /// Throws [MessagePackSizeException] if byte length exceeds [limitUint32].
  @pragma('vm:never-inline')
  void _packString(String value) {
    final guess = _stringHeaderSize(value.length);
    final start = _wr.reserve(guess);
    _wr.writeString(value);

    final length = _wr.bytesWritten - start - guess;
    if (length > limitUint32) {
      throw const MessagePackSizeException(
        'String is too long to be serialized with MessagePack.',
        'Ensure string byte length does not exceed 4,294,967,295 bytes.',
      );
    }

    final headerSize = _stringHeaderSize(length);
    if (headerSize != guess) {
      _wr.insertGap(start + guess, headerSize - guess);
    }

    switch (headerSize) {
      case 1:
        _wr.setUint8(start, fFixStrPrefix | length);
      case 2:
        _wr
          ..setUint8(start, fStr8)
          ..setUint8(start + 1, length);
      case 3:
        _wr
          ..setUint8(start, fStr16)
          ..setUint16(start + 1, length);
      default:
        _wr
          ..setUint8(start, fStr32)
          ..setUint32(start + 1, length);
    }
  }

  /// Header size for a string of [length] UTF-8 bytes, marker included.
  @pragma('vm:prefer-inline')
  static int _stringHeaderSize(int length) => switch (length) {
    <= 31 => 1,
    <= limitUint8 => 2,
    <= limitUint16 => 3,
    _ => 5,
  };

  /// Packs a binary [value].
  ///
  /// Throws [MessagePackSizeException] if length exceeds [limitUint32].
  @pragma('vm:never-inline')
  void _packBinary(Uint8List value) {
    final length = value.length;

    switch (length) {
      case <= limitUint8:
        _wr.writeTaggedUint8(fBin8, length);
      case <= limitUint16:
        _wr.writeTaggedUint16(fBin16, length);
      case <= limitUint32:
        _wr.writeTaggedUint32(fBin32, length);
      default:
        throw const MessagePackSizeException(
          'Binary data is too long to be serialized with MessagePack.',
          'Ensure Uint8List size does not exceed 4,294,967,295 bytes.',
        );
    }

    _wr.writeBytes(value);
  }

  /// Packs a [value] as a MessagePack array.
  ///
  /// Throws [MessagePackSizeException] if length exceeds [limitUint32].
  @pragma('vm:never-inline')
  void _packArray(Iterable<dynamic> value) {
    // The header needs the length up front, and asking a lazy iterable for it
    // runs the whole iterable. Evaluate it once, so that callbacks do not run
    // twice and the header always matches the elements.
    final list = value is List ? value : value.toList(growable: false);
    final length = list.length;
    packArrayLength(length);

    for (var i = 0; i < length; i++) {
      pack(list[i]);
    }
  }

  /// Packs a [Map] as a MessagePack map.
  ///
  /// Throws [MessagePackSizeException] if number of entries exceeds
  /// [limitUint32].
  @pragma('vm:never-inline')
  void _packMap(Map<dynamic, dynamic> value) {
    packMapLength(value.length);

    // Unlike iterating `entries`, this does not allocate a MapEntry per pair.
    value.forEach((key, item) {
      pack(key);
      pack(item);
    });
  }

  /// Packs a [DateTime] [value] using the standard MessagePack timestamp
  /// extension.
  ///
  /// Automatically chooses between 32-bit, 64-bit, and 96-bit timestamp formats
  /// based on the value's range and precision.
  @pragma('vm:never-inline')
  void _packTimestamp(DateTime value) {
    MessagePackTimestamp.encode(_wr, value);
  }

  /// Appends [bytes] directly to the buffer without any encoding.
  ///
  /// Use this only when [bytes] are already in MessagePack format. This is
  /// highly efficient for concatenating pre-encoded fragments.
  @pragma('vm:prefer-inline')
  void appendRaw(Uint8List bytes) {
    _wr.writeBytes(bytes);
  }

  /// Returns the serialized bytes and releases the internal buffer back to the
  /// pool.
  ///
  /// * [copy]: If `true` (default), returns an exact-size copy and keeps the
  ///   internal buffer for reuse. If `false`, hands the internal buffer over
  ///   without copying and allocates a new one for the packer, so the result
  ///   stays valid whatever happens next. That pays off for large messages;
  ///   for small ones the default is faster.
  /// * [dispose]: If `true` (default), the internal buffer is returned to the
  ///   pool and this [Packer] is disposed: packing more values or taking the
  ///   bytes again throws a [StateError]. Set to `false` to keep writing to the
  ///   same packer (useful for streaming).
  @pragma('vm:prefer-inline')
  Uint8List takeBytes({bool copy = true, bool dispose = true}) {
    try {
      final result = _wr.takeBytes(copy: copy);
      return result;
    } finally {
      if (dispose) {
        BinaryWriterPool.release(_wr);
      }
    }
  }

  /// Releases internal resources back to the pool without returning any data.
  ///
  /// Call this when you need to abandon the serializer (e.g., after an error).
  /// Safe to call more than once, and after [takeBytes].
  @pragma('vm:prefer-inline')
  void dispose() {
    BinaryWriterPool.release(_wr);
  }
}
