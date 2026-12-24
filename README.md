# pro_mpack

[![pub package](https://img.shields.io/pub/v/pro_mpack.svg)](https://pub.dev/packages/pro_mpack)
[![Dart CI](https://github.com/pro100andrey/pro_mpack/actions/workflows/dart.yml/badge.svg)](https://github.com/pro100andrey/pro_mpack/actions/workflows/dart.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)

**High-performance MessagePack serializer and deserializer for Dart.**

MessagePack is an efficient binary serialization format that's smaller and faster than JSON. `pro_mpack` provides a modern, clean implementation of the [MessagePack specification](https://github.com/msgpack/msgpack/blob/master/spec.md) optimized for real-time streaming, high-frequency network protocols, and Big Data processing.

## Table of Contents

- [pro\_mpack](#pro_mpack)
  - [Table of Contents](#table-of-contents)
  - [Key Features](#key-features)
  - [Installation](#installation)
  - [Quick Start](#quick-start)
  - [Recipes \& Patterns](#recipes--patterns)
    - [1. Declarative Extensions (Recommended)](#1-declarative-extensions-recommended)
    - [2. Sub-registries (Extension Groups)](#2-sub-registries-extension-groups)
    - [3. Streaming (Async Data)](#3-streaming-async-data)
    - [4. Big Data File Streaming (Batched Writes)](#4-big-data-file-streaming-batched-writes)
    - [5. Field-by-Field Codecs (Schema / Codegen)](#5-field-by-field-codecs-schema--codegen)
  - [Examples](#examples)
  - [API Overview](#api-overview)
  - [Decoding Behaviour](#decoding-behaviour)
  - [Web Support](#web-support)
  - [Error Handling](#error-handling)
  - [Performance Tips](#performance-tips)
  - [License](#license)

## Key Features

- **Fast:** Built on top of `pro_binary`. Reuses pooled output buffers between calls and encodes UTF-8 strings in a single pass.
- **Streaming:** `MessagePackStreamTransformer` reassembles messages from chunks split at any byte. Each byte is scanned once, however fragmented the input is.
- **Incremental (Field-by-Field) Codecs:** Low-level `packMapLength`/`packArrayLength`, `unpackMapLength`/`unpackArrayLength`, and `Unpacker.skip()` let schema-driven code generators encode and decode structs one field at a time with the typed packers — no intermediate `Map`/`List` is built, and unknown fields are skipped for forward compatibility.
- **Seamless Extensions:** Powerful Declarative and Imperative API for custom types.
- **Extension Groups:** Bypass the strict 256-ID limit of MessagePack by grouping related sub-types logically under a single Extension ID.
- **Modern Dart 3:** Strict typing, `sealed` exception hierarchy with actionable suggestions, exhaustive pattern matching support.
- **Float Control:** Wrap `double` values in `Float` to force 32-bit serialization and save memory payload.
- **Cross-Platform:** 100% pure Dart, tested on the Dart VM, WebAssembly and JavaScript. See [Web Support](#web-support) for the limits of JavaScript numbers.

## Installation

Add `pro_mpack` to your `pubspec.yaml`:

```yaml
dependencies:
  pro_mpack: ^3.3.0
```

Or add it using the command line:

```bash
dart pub add pro_mpack
```

## Quick Start

For high performance and recurring use, create a reusable `MessagePack` instance.

```dart
import 'package:pro_mpack/pro_mpack.dart';

void main() {
  final mp = MessagePack();

  final data = {
    'name': 'Dart 🚀',
    'version': 3.5,
    'tags': ['fast', 'cross-platform', 'typesafe']
  };

  // Serialize
  final bytes = mp.pack(data);
  print('Serialized to ${bytes.length} bytes');

  // Deserialize
  final decoded = mp.unpack(bytes);
  print(decoded);
}
```

For simple one-off serialization, you can use the top-level declarative functions:

```dart
final bytes = serialize({'key': 'value', 'count': 42});
final decoded = deserialize(bytes);

// They also support on-the-fly custom extensions!
final tokenBytes = serialize(
  Token('abc'),
  encodeExt: (value, packer) {
    if (value is Token) {
      packer.packExt(99, (p) => p.packString(value.value));
      return true;
    }
    return false;
  },
);
```

## Recipes & Patterns

### 1. Declarative Extensions (Recommended)

Configure your application's data protocol in one place. Perfect for complex models, third-party classes, and IoT telemetry.

```dart
final mp = MessagePack(
  extensions: (config) {
    config.register<BigInt>(
      extId: 1,
      // Use polymorphic: true for types like BigInt that hide behind internal implementations (e.g. _BigIntImpl)
      polymorphic: true,
      encoder: (number, packer) => packer.packString(number.toString()),
      decoder: (unpacker, length) => BigInt.parse(unpacker.unpackString()!),
    );
  },
);

final hugeNumber = BigInt.parse('10000000000000000000000000');
final bytes = mp.pack(hugeNumber); // Natively serialized via Extension ID 1!
```

### 2. Sub-registries (Extension Groups)

MessagePack restricts extension IDs to the `-128 to 127` range. `registerGroup` solves this by letting you group multiple subtypes under a single ID using internal subIds.

```dart
mp.registerGroup(
  extId: 2,
  builder: (group) {
    group.add<Address>(
      subId: 1,
      encoder: (addr, packer) => packer
        ..packString(addr.city)
        ..packString(addr.street),
      decoder: (unpacker, length) => Address(
        city: unpacker.unpackString()!,
        street: unpacker.unpackString()!,
      ),
    );
    group.add<User>(
      subId: 2,
      encoder: (user, packer) => packer
        ..packString(user.name)
        ..packArray(user.addresses), // Automatically encodes nested Address objects!
      decoder: (unpacker, length) => User(
        name: unpacker.unpackString()!,
        // Decodes straight into a List<Address>
        addresses: unpacker.unpackArrayOf<Address>(),
      ),
    );
  },
);
```

### 3. Streaming (Async Data)

When reading from TCP sockets or files, a message rarely matches a chunk. `streamDecoder` finds the message boundaries for you: a chunk may end anywhere, or contain many messages.

```dart
// 1. We simulate a highly fragmented TCP socket stream
final socket = StreamController<List<int>>();

// 2. Attach the MessagePack stream decoder
final messageStream = socket.stream.transform(mp.streamDecoder);

// 3. Listen for fully decoded objects seamlessly
messageStream.listen((object) {
  print('Received Object: $object');
});

// Even if you send data 1 byte at a time, streamDecoder will reconstruct it!
socket.add([0x81]); // Start map
socket.add([0xA4]); // String 'name' header
// ...
```

`Socket` and `HttpRequest` are streams of `Uint8List`, so cast them first: `socket.cast<List<int>>().transform(mp.streamDecoder)`.

If the source ends in the middle of a message, the stream reports a `MessagePackFormatException`. The size of a single message is not limited, so add your own limit when reading from untrusted peers.

### 4. Big Data File Streaming (Batched Writes)

When generating huge files, keep one `Packer` and flush it in batches: its buffer is reused, and the sink gets a few large writes instead of many small ones.

```dart
// Writing Phase
final packerStream = Packer(initialBufferSize: 65536);

for (var i = 0; i < 1000000; i++) {
  packerStream.packArray([ timestamp, price, volume ]);

  // Batch writes to avoid ios.add I/O overhead (flush approx every 64k)
  if (packerStream.bytesWritten >= 64000) {
    // takeBytes(dispose: false) flushes the buffer but reuses the Packer!
    ios.add(packerStream.takeBytes(dispose: false)); 
  }
}
// Final flush
if (packerStream.bytesWritten > 0) ios.add(packerStream.takeBytes());

// Reading Phase (Incremental, O(1) Memory)
final tickStream = file.openRead().transform(mp.streamDecoder);
await for (final tick in tickStream) {
  // Only the current record and chunk are held in memory.
}
```

### 5. Field-by-Field Codecs (Schema / Codegen)

When the shape of a struct is known statically (e.g. a code generator emitting a codec per class), you can frame a map or array and stream its entries with the **typed** packers — without building an intermediate `Map`/`List` and without re-dispatching every value through the generic `pack()`. `Unpacker.skip()` drops unknown fields, so old readers stay compatible with newer writers.

```dart
// Encode a struct as `{ fieldId: value }` — no intermediate Map allocated.
void encode(Sensor s, Packer p) {
  p
    ..packMapLength(3)        // exactly three fields follow
    ..packInt(1)..packInt(s.id)
    ..packInt(2)..packString(s.label)
    ..packInt(3)..packBool(s.calibrated);
}

// Decode field-by-field; skip ids this version doesn't know.
Sensor decode(Unpacker u) {
  var id = 0; var label = ''; var calibrated = false;
  final fields = u.unpackMapLength();
  for (var i = 0; i < fields; i++) {
    switch (u.unpackInt()) {
      case 1: id = u.unpackInt()!;
      case 2: label = u.unpackString()!;
      case 3: calibrated = u.unpackBool()!;
      default: u.skip();      // unknown field → forward compatible
    }
  }
  return Sensor(id: id, label: label, calibrated: calibrated);
}
```

For batch protocols, `serializeAll`/`deserializeAll` (top-level) and `MessagePack.packAll`/`unpackAll` (registry-aware) concatenate multiple values into one buffer. Decode typed collections directly with `unpackArrayOf<T>()` and `unpackMapOf<K, V>()`.

## Examples

Explore the [example](example/) directory for complete, runnable architectures:

- [Basic Usage](example/basic/): Standard serialization, Maps, Lists, and reusable instances.
- [Extensions in Depth](example/extensions/): Complex polymorphic types (`BigInt`), nested groups (`User`, `Address`), and type-safe decoding (`unpackArrayOf<T>`).
- [Incremental Codecs](example/incremental/): Field-by-field struct encoding with `packMapLength`/`unpackMapLength`, forward-compatible `skip()`, and typed `unpackMapOf<K, V>`.
- [Advanced Network Streaming](example/network_streaming/): A simulated IoT Telemetry protocol handling extreme network fragmentation.
- [File Streaming (Big Data)](example/file_streaming/): Real-world massive binary data structures with custom Headers, Magic Bytes, and batch writing.

## API Overview

For complete and detailed API documentation, visit the [official pub.dev API reference](https://pub.dev/documentation/pro_mpack/latest/pro_mpack/).

| Component | Description |
| --------- | ----------- |
| **`MessagePack`** | The main codec instance. Maintains a fast `O(1)` cache of all registered extensions and serializers. |
| **`Packer`** | The low-level encoder. Borrows its buffer from an internal pool and returns it on `takeBytes()` or `dispose()`; after that any further write throws a `StateError`. Includes `packMapLength`/`packArrayLength` for framing collections, and `Packer.encode`/`encodeAll` helpers. |
| **`Unpacker`** | The low-level decoder. Reads primitive structures directly, frames collections with `unpackMapLength`/`unpackArrayLength`, decodes typed collections via `unpackArrayOf<T>`/`unpackMapOf<K, V>`, and drops unknown values with `skip()`. |
| **`streamDecoder`** | A `StreamTransformer` that pieces together fragmented chunks of `MessagePack` data. |
| **`serialize`/`deserialize`** | Top-level global functions for one-off convenience parsing. `serializeAll`/`deserializeAll` (and `MessagePack.packAll`/`unpackAll`) handle multiple values per buffer. |

## Decoding Behaviour

What you get back is not always the exact type you put in:

| Encoded | Decoded as |
| ------- | ---------- |
| `List`, `Set`, any `Iterable` | Fixed-length `List<dynamic>`; an empty one is unmodifiable. Lazy iterables are evaluated once. |
| `Map` | `Map<dynamic, dynamic>`; an empty one is unmodifiable. If a key repeats, the last value wins. |
| `Uint8List`, `ByteData` | `Uint8List` **view** of the input. It changes with the input and keeps it in memory; use `Uint8List.fromList` to detach it. |
| `DateTime` | UTC `DateTime` with microsecond precision. |
| `Float` | `double` |
| `uint 64` above 2^63 - 1 (from other languages) | A negative `int`, because Dart has no unsigned 64-bit type. |
| Unknown extension | `null` with `deserialize`, a `MessagePackConfigurationException` with `MessagePack`. |

`unpackArrayOf<T>()` and `unpackMapOf<K, V>()` build a real `List<T>` or `Map<K, V>`; an element of the wrong type throws a `TypeError` while decoding.

## Web Support

WebAssembly behaves like native. When compiled to JavaScript, `int` and `double` are the same type, so:

- Integers are exact within ±(2^53 - 1). Decoding a larger one throws an `UnsupportedError` instead of rounding it.
- `pack(1.0)` is encoded as the integer `1`, because the two cannot be told apart. If the receiver expects a float, use `packDouble(1.0)`.

## Error Handling

`pro_mpack` reports its own errors through a `sealed` exception hierarchy with actionable suggestions. Corrupted input can also surface as two core Dart types, so catch these as well when the bytes come from outside:

- `RangeError`: the data ends in the middle of a value;
- `FormatException`: a string is not valid UTF-8, or a stream contains an invalid format byte.

```dart
try {
  final result = deserialize(corruptedBytes);
} on MessagePackException catch (e) {
  // Use pattern matching for exhaustive error handling
  switch (e) {
    case MessagePackFormatException():
      print('Binary data is invalid: ${e.message}');
    case MessagePackUnsupportedTypeException():
      print('No encoder for type: ${e.unsupportedType}');
    case MessagePackSizeException():
      print('Data exceeds 4GB limit: ${e.message}');
    case MessagePackConfigurationException():
      print('Invalid extension setup: ${e.message}');
  }
  
  if (e.suggestion != null) print('💡 Suggestion: ${e.suggestion}');
} on RangeError {
  print('Binary data is truncated');
} on FormatException catch (e) {
  print('Binary data is invalid: ${e.message}');
}
```

Nesting depth is not limited: extremely deep input ends in a `StackOverflowError`. Keep that in mind for untrusted data.

## Performance Tips

- **Many small messages:** keep one `Packer` and call `takeBytes(dispose: false)` after each. For tiny values this is about 3× faster than `serialize`. Likewise, keep one `Unpacker` and switch buffers with `rebind`.
- **Map keys:** in our tests, objects keyed by `int` decode about 3× faster than the same objects keyed by strings, and take less space. See [Field-by-Field Codecs](#5-field-by-field-codecs-schema--codegen).
- **Numeric arrays:** a `Float64List` is packed as an ordinary array, one value at a time. As a binary blob it encodes about 3.5× faster. The bytes keep the byte order of the machine, so use it only if both sides agree on it:

  ```dart
  final bytes = serialize(Uint8List.sublistView(samples));
  // Copying aligns the data, which Float64List requires.
  final decoded = Float64List.sublistView(
    Uint8List.fromList(deserialize(bytes) as Uint8List),
  );
  ```

- **`takeBytes(copy: false)`** avoids a copy but has to allocate a new buffer. Use it for large messages only.

Measure on your own data. The benchmarks in this repository run with:

```bash
dart run benchmark_harness:bench --flavor aot --target benchmark/serializer_benchmark.dart
dart run benchmark_harness:bench --flavor aot --target benchmark/deserializer_benchmark.dart
```

## License

MIT License. See [LICENSE](./LICENSE) for details.
