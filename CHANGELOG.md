<!-- markdownlint-disable-file MD025 -->

# 3.3.0

- **Fix**: `DateTime` values far from 1970 that have a fractional second no longer shift by a second. `9999-12-31 23:59:59.999999` used to be encoded as `10000-01-01 00:00:00.999999`. Data written by earlier versions with such dates is already wrong and is not corrected on read.
- **Fix**: JavaScript builds can encode and decode integers above 32 bits, `DateTime` with milliseconds or before 1970, infinities and large doubles. All of these used to throw. Requires `pro_binary` 6.2.0.
- **Fix**: `streamDecoder` reports a `MessagePackFormatException` when the source ends inside a message. The incomplete message used to be dropped silently.
- **Fix**: `streamDecoder` no longer rescans a message from its first byte on every chunk, which made large fragmented messages quadratically slow.
- **Fix**: Using a `Packer` after `takeBytes()` or `dispose()` throws a `StateError`. It used to write into a pooled buffer and could corrupt an unrelated message. Repeated `dispose()` is now a safe no-op instead of giving one buffer to two packers.
- **Fix**: Extensions with a negative id can be encoded; they used to throw a `RangeError`. Registering `-1`, which could never work because it is the built-in timestamp, now throws a `MessagePackConfigurationException`.
- **Fix**: Registering an extension takes effect even if encoding that type was attempted earlier, and replacing or adding a registration also applies to subtypes already resolved through a `polymorphic` one.
- **Fix**: Registering a type with an extension id that is already taken no longer has a side effect. It threw, but if the exception was caught, values of that type were encoded under the id of the other extension.
- **Fix**: Lazy iterables are evaluated once instead of twice. An iterable that produced a different length the second time resulted in malformed output.
- **Fix**: An extension whose encoder writes nothing is encoded correctly. It used to leave stray zero bytes in the output, which were then read as extra values.
- **Changed**: `unpackArrayOf<T>()` and `unpackMapOf<K, V>()` return a real `List<T>` or `Map<K, V>` instead of a lazy `cast` view, so an element of the wrong type throws a `TypeError` while decoding instead of on first access. For a nil or a value of another type they throw a `MessagePackFormatException`.
- **Performance**: In native builds a small document takes about a third fewer CPU instructions to encode and a fifth fewer to decode, `unpackArrayOf<int>()` about a third fewer, and `streamDecoder` about 40% fewer per small message. A few cases take 3-6% more: packing a single small integer, packing extensions with a payload of a few bytes, and decoding long lists of doubles.
- **Performance**: `Unpacker.skip()` is not recursive any more, so deeply nested data cannot overflow the stack there.
- **Docs**: Corrected examples that did not compile, and claims about allocations, web support and exceptions. Documented decoding behaviour, web limits and performance tips.
- **Tests**: Added a cross-platform suite that CI runs on the VM, dart2js and dart2wasm.

# 3.2.0

**Update Deps**: meta: '>=1.18.0 <2.0.0'

# 3.1.1

- **Update**: Updated dependencies to the latest versions to ensure compatibility and stability.

# 3.1.0

- **Feat**: Incremental (field-by-field) codec primitives. `Packer.packMapLength` / `packArrayLength` write just a collection header, and `Unpacker.unpackMapLength` / `unpackArrayLength` read just the count — so a schema-driven generator can encode/decode a struct one entry at a time with the typed packers, with no intermediate `Map`/`List`. `Unpacker.skip()` advances past one complete value (recursively), letting decoders drop unknown fields for forward compatibility.
- **Feat**: `MessagePack.packAll` / `unpackAll` — registry-aware encoding/decoding of multiple values per buffer (the codec-instance counterpart of the top-level `serializeAll` / `deserializeAll`).
- **Feat**: `Unpacker.unpackMapOf<K, V>()` — typed map decode, mirroring `unpackArrayOf<T>()`.
- **Feat**: `Packer.encode` / `encodeAll` — static helpers that own the buffer-pool lifecycle (acquire → pack → release), used by `serialize`, `serializeAll`, `MessagePack.pack` and `packAll`.
- **Performance**: Strings are encoded in a single UTF-8 pass via the Reserve & Backpatch pattern (previously the string was scanned twice — once to size the header, once to write). No change for short/ASCII strings; a clear win on long strings.
- **Internal**: Behaviour-preserving consolidation of the core — one home each for the wire-format grammar (shared by `Unpacker.skip()` and `MessagePackScanner`), the Timestamp codec, the ext-header format table, and the extension registry (`ExtensionRegistry`). Encoded bytes and decoded values are byte-for-byte identical; the decode hot path is unchanged and allocation-free.
- **Examples / Docs**: New [Incremental Codecs](example/incremental/) example and README recipe covering the field-by-field primitives.

All changes are additive — no existing signatures, encoded bytes, or documented behaviour change.

# 3.0.0+1

- **Fix**: README.md

# 3.0.0

- **Feat**: Introduced zero-allocation streaming capabilities. Added `MessagePackStreamTransformer` (`streamDecoder`) to seamlessly reconstruct fragmented chunks byte-by-byte without allocating temporary buffers.
- **Feat**: Massive API modernization. Introduced `MessagePackScanner` as an abstract final class, replaced `Object` with `dynamic` for better type flexibility, added `unpackAs<T>()`, and added configuration for `allowOverwrite` and `unhandledTypes`.
- **Performance**: Significant performance improvements across the entire encoder and decoder. Eliminated temporary memory allocations for extension packing by implementing the *Reserve & Backpatch* pattern.
- **Examples**: Replaced simple examples with four robust, real-world runnable architectures: Basic Usage, Extensions in Depth, Advanced Network Streaming, and Big Data File Streaming.
- **Docs**: Completely restructured the main `README.md` and inline documentation.
- **Fix**: Resolved internal type-checking bugs in `_checkType<T>()` and other minor edge-cases.

# 2.1.0

- **Feat**: Introduced a high-level `MessagePack` API (`lib/src/message_pack.dart`) offering a builder-style interface. This includes support for declarative and imperative custom extensions, polymorphic group registration (`registerGroup`), and seamless integration with the Dart `Codec` interface.
- **Feat**: Added a new robust and exhaustive `MessagePackException` hierarchy (`lib/src/core/exception.dart`) for granular error handling.
- Update dependencies to the latest versions

# 2.0.2

- Update dependencies to the latest versions

# 2.0.1

- Update dependencies to the latest versions

# 2.0.0

- Update dependencies to the latest versions, min sdk: ^3.6.0

# 1.1.1

- Update dependencies to the latest versions to ensure compatibility and stability.

# 1.1.0

- Fix: Expanded test coverage to improve validation across a broader range of edge cases, enhancing overall reliability.
- Fix: Resolved test failures following dependency updates, ensuring compatibility and stability with the latest versions.
- Docs: Updated documentation to include new properties.
- Feat: Added initialBufferSize parameter to the serializer constructor, enabling customized buffer size for optimized memory management.
- Update: Updated dependencies to the latest versions to ensure compatibility and stability.

# 1.0.2

- Update documentation.
- Update dependencies.

# 1.0.1

- Update documentation.

# 1.0.0

- Initial version.
