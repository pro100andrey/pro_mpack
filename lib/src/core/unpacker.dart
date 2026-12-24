/// MessagePack deserializer.
///
/// This library provides the [Unpacker] class, which is a low-level,
/// high-performance
/// MessagePack decoder.
library;

import 'dart:typed_data';

import 'package:pro_binary/pro_binary.dart';

import 'constants.dart';
import 'exception.dart';
import 'grammar.dart';
import 'timestamp.dart';

/// Called by the [Unpacker] when it encounters a MessagePack ext type.
///
/// * [type]: The extension type code (-128..127).
/// * [length]: The byte length of the extension payload.
/// * [unpacker]: The unpacker to read the payload from.
///
/// Should return the decoded Dart object.
typedef DecodeExt = dynamic Function(int type, int length, Unpacker unpacker);

/// Internal unpacker state for the [Unpacker] extension type.
typedef _UnpackerState = ({BinaryReader reader, dynamic decodeExt});

/// Shared empty buffer for default initialization.
final _emptyBuffer = Uint8List(0);

/// A high-performance MessagePack deserializer.
///
/// [Unpacker] is implemented as an `extension type` over a [BinaryReader] from
/// `pro_binary`.
///
/// **Features:**
/// - **Typed or dynamic**: `unpackX` methods for known shapes, [unpack] for
///   everything else, [skip] to pass over a value without decoding it.
/// - **Buffer Reuse**: Supports [rebind] to switch buffers without
///   re-allocating the reader or unpacker instances.
///
/// Example:
/// ```dart
/// final unpacker = Unpacker(buffer: bytes);
/// final data = unpacker.unpack();
/// ```
extension type Unpacker._(_UnpackerState _st) {
  /// Creates a new [Unpacker] for the given [buffer].
  ///
  /// * [decodeExt]: Optional callback for decoding custom extension types.
  Unpacker({
    required Uint8List buffer,
    DecodeExt? decodeExt,
  }) : _st = (reader: BinaryReader(buffer), decodeExt: decodeExt);

  /// Creates an [Unpacker] with an empty buffer, ready to be [rebind]-ed.
  Unpacker.withEmptyBuffer({
    DecodeExt? decodeExt,
  }) : _st = (
         reader: BinaryReader(_emptyBuffer),
         decodeExt: decodeExt,
       );

  /// The underlying [BinaryReader].
  @pragma('vm:prefer-inline')
  BinaryReader get _rd => _st.reader;

  /// The current read position in the underlying buffer.
  @pragma('vm:prefer-inline')
  int get offset => _rd.offset;

  /// The custom extension decoder callback.
  @pragma('vm:prefer-inline')
  DecodeExt? get _ext => _st.decodeExt as DecodeExt?;

  /// Whether there are more bytes to read in the current buffer.
  @pragma('vm:prefer-inline')
  bool get hasBytesAvailable => _rd.availableBytes > 0;

  /// Reads [length] bytes directly from the underlying buffer.
  ///
  /// Returns a view, not a copy; see [unpackBinary].
  @pragma('vm:prefer-inline')
  Uint8List readBytes(int length) => _rd.readBytes(length);

  /// Reads all bytes from the current position to the end of the buffer.
  ///
  /// Despite being a getter this **consumes** them: a second call returns an
  /// empty list. Returns a view, not a copy; see [unpackBinary].
  @pragma('vm:prefer-inline')
  Uint8List get remainingBytes => _rd.readRemainingBytes();

  /// Unpacks the next value as an integer.
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  int? unpackInt() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackInt(header);
  }

  /// Unpacks the next value as a double (float 32 or float 64).
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  double? unpackDouble() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackDouble(header);
  }

  /// Unpacks the next value as a boolean.
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  bool? unpackBool() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackBool(header);
  }

  /// Unpacks the next value as a [String].
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  String? unpackString() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackString(header);
  }

  /// Unpacks the next value as binary data ([Uint8List]).
  ///
  /// The result is a view of the source buffer: it changes if that buffer does,
  /// and keeps the whole buffer in memory while it is alive. Use
  /// `Uint8List.fromList` to detach it.
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  Uint8List? unpackBinary() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackBinary(header);
  }

  /// Unpacks the next value as an array ([List]).
  ///
  /// The list has a fixed length (an empty one is unmodifiable); call
  /// `toList()` to get a growable copy.
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  List<dynamic>? unpackArray() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackArray(header);
  }

  /// Unpacks the next value as an array of a specific type [T].
  ///
  /// The result is a real fixed-length `List<T>`. An element of the wrong type
  /// throws a [TypeError] right away.
  ///
  /// Throws [MessagePackFormatException] if the next value is not an array,
  /// including nil; for a nullable array use [unpackArray].
  List<T> unpackArrayOf<T>() {
    final length = unpackArrayLength();

    // `generate` writes into the list it creates without re-checking the
    // element type on every store, which a loop over `List<T>` cannot avoid.
    return List<T>.generate(length, (_) => unpack() as T, growable: false);
  }

  /// Unpacks the next value as a [Map].
  ///
  /// If a key occurs more than once, the last value wins. An empty map is
  /// unmodifiable.
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  Map<dynamic, dynamic>? unpackMap() {
    final header = _rd.readUint8();

    return header == fNil ? null : _unpackMap(header);
  }

  /// Unpacks the next value as a map with keys of type [K] and values of type
  /// [V].
  ///
  /// The result is a real, modifiable `Map<K, V>`. A key or value of the wrong
  /// type throws a [TypeError] right away.
  ///
  /// Throws [MessagePackFormatException] if the next value is not a map,
  /// including nil; for a nullable map use [unpackMap].
  Map<K, V> unpackMapOf<K, V>() {
    final length = unpackMapLength();
    final map = <K, V>{};

    for (var i = 0; i < length; i++) {
      final key = unpack() as K;
      map[key] = unpack() as V;
    }

    return map;
  }

  /// Reads only the next array header and returns its element count.
  ///
  /// The caller must then read exactly that many values with the typed unpack
  /// methods. This is the low-level dual of [unpackArray] for decoding an array
  /// element-by-element without materializing a [List]. It does not handle
  /// `nil` — a nullable array is the caller's concern.
  ///
  /// Throws [MessagePackFormatException] if the next header is not an array.
  @pragma('vm:prefer-inline')
  int unpackArrayLength() => _arrayLength(_rd.readUint8());

  /// Reads only the next map header and returns its entry count.
  ///
  /// The caller must then read exactly that many key/value pairs with the typed
  /// unpack methods. This is the low-level dual of [unpackMap] for decoding a
  /// map entry-by-entry without materializing a [Map]. It does not handle
  /// `nil` — a nullable map is the caller's concern.
  ///
  /// Throws [MessagePackFormatException] if the next header is not a map.
  @pragma('vm:prefer-inline')
  int unpackMapLength() => _mapLength(_rd.readUint8());

  /// Unpacks the next value as a MessagePack timestamp extension ([DateTime]).
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  DateTime? unpackTimestamp() => unpackExt<DateTime?>();

  /// Unpacks the next value as a custom extension type [T].
  ///
  /// Returns `null` if the value is a MessagePack nil byte.
  @pragma('vm:prefer-inline')
  T unpackExt<T>() {
    final header = _rd.readUint8();

    return (header == fNil ? null : _unpackExt(header)) as T;
  }

  /// Unpacks the next value as the expected type [T].
  ///
  /// Throws a [TypeError] if the unpacked value cannot be cast to [T].
  @pragma('vm:prefer-inline')
  T unpackAs<T>() => unpack() as T;

  /// Unpacks the next object from the buffer, automatically detecting its type.
  ///
  /// This is the primary method for decoding any MessagePack-encoded value.
  ///
  /// An extension type is passed to the `decodeExt` callback; without one its
  /// payload is skipped and the result is `null`. A `uint 64` above 2^63 - 1
  /// comes back negative on native and WebAssembly, and any integer outside
  /// ±(2^53 - 1) throws [UnsupportedError] in JavaScript.
  ///
  /// Throws [MessagePackFormatException] if the buffer is empty or contains
  /// invalid MessagePack data.
  /// Throws [RangeError] if the buffer is exhausted prematurely mid-value, and
  /// [FormatException] if a string is not valid UTF-8.
  @pragma('vm:never-inline')
  dynamic unpack() {
    if (!hasBytesAvailable) {
      throw const MessagePackFormatException('No more data to unpack');
    }

    final header = _rd.readUint8();

    // The formats that carry their value or length in the header itself: most
    // of real data, and separable with a few comparisons.
    if (header <= limitInt8) {
      return header;
    }
    if (header >= fNegFixIntPrefix) {
      return header - 256;
    }
    if (header >= fFixStrPrefix && header <= fFixStrEnd) {
      return _rd.readString(header & fFixStrDataMask);
    }
    if (header < fFixArrayPrefix) {
      return _readMap(header & fFixCountMask);
    }
    if (header <= fFixArrayEnd) {
      return _readArray(header & fFixCountMask);
    }

    // What is left is 0xc0..0xdf. Plain constant cases let the compiler use a
    // jump table; `a || b` patterns would turn into a chain of comparisons.
    switch (header) {
      case fNil:
        return null;
      case fFalse:
        return false;
      case fTrue:
        return true;
      case fBin8:
      case fBin16:
      case fBin32:
        return _unpackBinary(header);
      case fFloat32:
        return _rd.readFloat32();
      case fFloat64:
        return _rd.readFloat64();
      case fUint8:
        return _rd.readUint8();
      case fUint16:
        return _rd.readUint16();
      case fUint32:
        return _rd.readUint32();
      case fUint64:
        return _rd.readUint64();
      case fInt8:
        return _rd.readInt8();
      case fInt16:
        return _rd.readInt16();
      case fInt32:
        return _rd.readInt32();
      case fInt64:
        return _rd.readInt64();
      case fStr8:
        return _rd.readString(_rd.readUint8());
      case fStr16:
        return _rd.readString(_rd.readUint16());
      case fStr32:
        return _rd.readString(_rd.readUint32());
      case fArray16:
        return _readArray(_rd.readUint16());
      case fArray32:
        return _readArray(_rd.readUint32());
      case fMap16:
        return _readMap(_rd.readUint16());
      case fMap32:
        return _readMap(_rd.readUint32());
      case fFixExt1:
      case fFixExt2:
      case fFixExt4:
      case fFixExt8:
      case fFixExt16:
      case fExt8:
      case fExt16:
      case fExt32:
        return _unpackExt(header);
      default:
        throw const MessagePackFormatException(
          'Invalid format byte 0xc1 (never used)',
        );
    }
  }

  /// Advances past exactly one complete value of any type (scalar, string,
  /// binary, array, map, ext, nil), leaving the reader positioned at the next
  /// value. For an array or map it skips the header and all nested elements,
  /// however deep they are.
  ///
  /// This is the buffered counterpart of [unpack] — it walks the same shared
  /// wire-format grammar but advances the offset instead of materializing a
  /// value. Use it to drop the value under an unrecognised key.
  ///
  /// Throws [MessagePackFormatException] on a reserved (`0xc1`) or unknown
  /// header byte, and [RangeError] if the buffer is exhausted mid-value.
  void skip() {
    // Values still to be passed over. Nesting needs no stack: a container just
    // adds its children to the count.
    var pending = 1;

    while (pending > 0) {
      pending--;
      final header = _rd.readUint8();

      switch (mpShapes[header]) {
        case MpShape.single:
          break;
        case MpShape.fixed:
          _rd.skip(mpFixedSkip[header]);
        case MpShape.fixExt:
          _rd.skip(1 + mpFixedSkip[header]); // type byte + data
        case MpShape.fixStr:
          _rd.skip(header & fFixStrDataMask);
        case MpShape.strBin8:
          _rd.skip(_rd.readUint8());
        case MpShape.strBin16:
          _rd.skip(_rd.readUint16());
        case MpShape.strBin32:
          _rd.skip(_rd.readUint32());
        case MpShape.fixArray:
          pending += header & fFixCountMask;
        case MpShape.array16:
          pending += _rd.readUint16();
        case MpShape.array32:
          pending += _rd.readUint32();
        case MpShape.fixMap:
          pending += (header & fFixCountMask) * 2;
        case MpShape.map16:
          pending += _rd.readUint16() * 2;
        case MpShape.map32:
          pending += _rd.readUint32() * 2;
        case MpShape.ext8:
          _rd.skip(_rd.readUint8() + 1); // data + type byte
        case MpShape.ext16:
          _rd.skip(_rd.readUint16() + 1);
        case MpShape.ext32:
          _rd.skip(_rd.readUint32() + 1);
        case MpShape.neverUsed:
          throw const MessagePackFormatException(
            'Invalid format byte 0xc1 (never used)',
          );
        case MpShape.unknown:
          final hex = header.toRadixString(16).padLeft(2, '0');
          throw MessagePackFormatException('Unknown format byte: 0x$hex');
      }
    }
  }

  /// Internal: Decodes an integer based on its header.
  @pragma('vm:prefer-inline')
  int _unpackInt(int header) => switch (header) {
    <= limitInt8 => header,
    >= fNegFixIntPrefix => header - 256,
    fUint8 => _rd.readUint8(),
    fUint16 => _rd.readUint16(),
    fUint32 => _rd.readUint32(),
    fUint64 => _rd.readUint64(),
    fInt8 => _rd.readInt8(),
    fInt16 => _rd.readInt16(),
    fInt32 => _rd.readInt32(),
    fInt64 => _rd.readInt64(),
    _ => _throwExpected('integer', header),
  };

  /// Internal: Decodes a float or double based on its header.
  @pragma('vm:prefer-inline')
  double _unpackDouble(int header) => switch (header) {
    fFloat32 => _rd.readFloat32(),
    fFloat64 => _rd.readFloat64(),
    _ => _throwExpected('float/double', header),
  };

  /// Internal: Decodes a boolean based on its header.
  @pragma('vm:prefer-inline')
  bool _unpackBool(int header) => switch (header) {
    fTrue => true,
    fFalse => false,
    _ => _throwExpected('bool', header),
  };

  /// Internal: Decodes a string based on its header.
  @pragma('vm:prefer-inline')
  String _unpackString(int header) {
    final len = switch (header) {
      >= fFixStrPrefix && <= fFixStrEnd => header & fFixStrDataMask,
      fStr8 => _rd.readUint8(),
      fStr16 => _rd.readUint16(),
      fStr32 => _rd.readUint32(),
      _ => _throwExpected('string', header),
    };

    return _rd.readString(len);
  }

  /// Internal: Decodes binary data based on its header.
  @pragma('vm:prefer-inline')
  Uint8List _unpackBinary(int header) {
    final len = switch (header) {
      fBin8 => _rd.readUint8(),
      fBin16 => _rd.readUint16(),
      fBin32 => _rd.readUint32(),
      _ => _throwExpected('binary', header),
    };

    return _rd.readBytes(len);
  }

  /// Internal: Reads an array header's element count.
  @pragma('vm:prefer-inline')
  int _arrayLength(int header) => switch (header) {
    >= fFixArrayPrefix && <= fFixArrayEnd => header & fFixCountMask,
    fArray16 => _rd.readUint16(),
    fArray32 => _rd.readUint32(),
    _ => _throwExpected('array', header),
  };

  /// Internal: Reads a map header's entry count.
  @pragma('vm:prefer-inline')
  int _mapLength(int header) => switch (header) {
    >= fFixMapPrefix && <= fFixMapEnd => header & fFixCountMask,
    fMap16 => _rd.readUint16(),
    fMap32 => _rd.readUint32(),
    _ => _throwExpected('map', header),
  };

  /// Internal: Decodes an array based on its header.
  @pragma('vm:prefer-inline')
  List<dynamic> _unpackArray(int header) => _readArray(_arrayLength(header));

  /// Internal: Decodes [len] array elements.
  @pragma('vm:never-inline')
  List<dynamic> _readArray(int len) {
    if (len == 0) {
      return const [];
    }

    final list = List<dynamic>.filled(len, null);
    for (var i = 0; i < len; i++) {
      list[i] = unpack();
    }

    return list;
  }

  /// Internal: Decodes a map based on its header.
  @pragma('vm:prefer-inline')
  Map<dynamic, dynamic> _unpackMap(int header) => _readMap(_mapLength(header));

  /// Internal: Decodes [len] map entries.
  @pragma('vm:never-inline')
  Map<dynamic, dynamic> _readMap(int len) {
    if (len == 0) {
      return const {};
    }

    final map = <dynamic, dynamic>{};
    for (var i = 0; i < len; i++) {
      final k = unpack();
      final v = unpack();
      map[k] = v;
    }

    return map;
  }

  /// Internal: Decodes an extension payload of a given length.
  @pragma('vm:never-inline')
  dynamic _unpackExt(int header) {
    final len = switch (header) {
      fFixExt1 => 1,
      fFixExt2 => 2,
      fFixExt4 => 4,
      fFixExt8 => 8,
      fFixExt16 => 16,
      fExt8 => _rd.readUint8(),
      fExt16 => _rd.readUint16(),
      fExt32 => _rd.readUint32(),
      _ => _throwExpected('extension', header),
    };

    final extType = _rd.readInt8();
    if (extType == extTypeTimestamp) {
      return _unpackTimestamp(len);
    }

    final expectedEnd = _rd.offset + len;
    final result = _ext?.call(extType, len, this);

    if (_rd.offset != expectedEnd) {
      _rd.seek(expectedEnd);
    }

    return result;
  }

  /// Internal: Helper to throw a [MessagePackFormatException] when an
  /// unexpected
  /// byte is encountered.
  @pragma('vm:prefer-inline')
  Never _throwExpected(String expectedType, int actualHeader) {
    throw MessagePackFormatException(
      'Expected $expectedType format, but found byte: '
      '0x${actualHeader.toRadixString(16).padLeft(2, '0')}',
    );
  }

  /// Internal: Decodes a MessagePack timestamp extension via the
  /// [MessagePackTimestamp] codec.
  @pragma('vm:prefer-inline')
  DateTime _unpackTimestamp(int length) =>
      MessagePackTimestamp.decode(_rd, length);

  /// Rebinds the underlying [BinaryReader] to a new [buffer] without creating
  /// a new [Unpacker] instance.
  ///
  /// This is an advanced optimization to minimize object allocations during
  /// repetitive decoding tasks or nested decoding (e.g., in extension groups).
  @pragma('vm:prefer-inline')
  void rebind(Uint8List buffer) => _rd.rebind(buffer);
}
