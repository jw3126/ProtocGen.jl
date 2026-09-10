# [ProtocGen.jl](https://github.com/jw3126/ProtocGen.jl)

<p align="center">
  <img src="docs/src/assets/logo.png" alt="ProtocGen.jl" width="320">
</p>

[![CI](https://github.com/jw3126/ProtocGen.jl/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/jw3126/ProtocGen.jl/actions/workflows/ci.yml)

Julia code generator for Protocol Buffers.
It is meant to be used as a protoc plugin.
Passes the official required proto2 and proto3 [conformance tests](https://github.com/protocolbuffers/protobuf/tree/c06e6b41d66d6d380427d29ef95ba59991866bf4/conformance) for the **binary wire format** (the only allowlisted failures are proto2 group fields, which ProtocGen deliberately doesn't support). JSON and text-format conformance is covered by the companion packages [ProtocGenJSON.jl](https://github.com/jw3126/ProtocGenJSON.jl) and [ProtocGenText.jl](https://github.com/jw3126/ProtocGenText.jl).

## Install

Install `protoc-gen-julia` binary:

```julia
julia> using Pkg
pkg> app add ProtocGen
```

## Usage

```sh
cd examples
mkdir out

protoc --julia_out=out addressbook.proto
```

where

```proto
// addressbook.proto
syntax = "proto3";

package tutorial;

import "google/protobuf/timestamp.proto";

enum PhoneType {
    PHONE_TYPE_UNSPECIFIED = 0;
    PHONE_TYPE_MOBILE = 1;
    PHONE_TYPE_HOME = 2;
    PHONE_TYPE_WORK = 3;
}

message PhoneNumber {
    string number = 1;
    PhoneType type = 2;
}

message Person {
    string name = 1;
    int32 id = 2;
    optional string email = 3;
    repeated PhoneNumber phones = 4;
    google.protobuf.Timestamp last_updated = 5;
}

message AddressBook {
    repeated Person people = 1;
}
```

This generates `out/addressbook_pb.jl`. It depends on the
`ProtocGen.jl` package:

```julia
include("out/addressbook_pb.jl")

person = Person(
    name = "Alice",
    id = Int32(42),
    email = "alice@example.com",
    phones = [
        PhoneNumber(number = "+1-555-0100", type = PhoneType.MOBILE),
        PhoneNumber(number = "+1-555-0101", type = PhoneType.WORK),
    ],
    last_updated = google_protobuf.Timestamp(seconds = Int64(1_715_000_000)),
)

# Binary wire format
bytes = encode(person)
@assert decode(bytes, Person) == person
```

## JSON & text format

The canonical protobuf [JSON mapping](https://protobuf.dev/programming-guides/json/)
and [text format](https://protobuf.dev/reference/protobuf/textformat-spec/)
(textproto) live in the companion packages
[ProtocGenJSON.jl](https://github.com/jw3126/ProtocGenJSON.jl) and
[ProtocGenText.jl](https://github.com/jw3126/ProtocGenText.jl). Both depend
on `ProtocGen` and reuse its reflection infrastructure (the FQN registry,
field/enum metadata, per-type decode tables). Install the one you need and
`using` it alongside `ProtocGen`:

```julia
using ProtocGen, ProtocGenJSON
js = encode_json(person)
@assert decode_json(Person, js) == person

using ProtocGenText
txt = encode_text(person)
@assert decode_text(Person, txt) == person
```

## Docstring retention

Comments in your `.proto` can be carried into the generated Julia as
docstrings. It is opt-in via a TOML config file passed to the plugin:

```toml
# protocgen.toml
[codegen]
docstrings = true
```

```sh
protoc --julia_out=out --julia_opt=config=protocgen.toml addressbook.proto
```

With it enabled:

- A comment above a **message** becomes the struct docstring, and every
  field is listed in a `# Fields` section so `?MyMessage` shows them
  (no dependency on DocStringExtensions).
- A comment above an **enum** becomes its docstring, and a comment above
  an **enum value** becomes a queryable docstring — `?MyEnum.VALUE` works.
- A comment above a **oneof** documents the generated union field, with
  its members listed as sub-bullets.

```proto
// A single book in the catalog.
message Book {
    // International Standard Book Number, 13-digit form.
    string isbn = 1;
}
```

```julia
"""
A single book in the catalog.

# Fields
- `isbn::String`: International Standard Book Number, 13-digit form.
"""
struct Book <: PB.AbstractProtoBufMessage
    isbn::String
    var"#unknown_fields"::Vector{UInt8}
end
```

Leaving the flag unset (the default) generates byte-for-byte the same
output as before. See `examples/docstrings/` for a fuller example.

## Alternatives

[ProtoBuf.jl](https://github.com/JuliaIO/ProtoBuf.jl) is a good alternative.
It is meant to be used as a julia package, not protoc plugin.

## Acknowledgement

The wire codec under `src/codec/` is copied with light modifications
from [ProtoBuf.jl](https://github.com/JuliaIO/ProtoBuf.jl)
(MIT-licensed, © 2022 RelationalAI / Tomáš Drvoštěp / contributors).
ProtoBuf.jl is the long-running Julia Protocol Buffers library; this
package takes a different architectural route (descriptor-driven, with
proto3 `optional` presence and proto2 `required` semantics fixed) but
stands on its codec. See [LICENSE.md](LICENSE.md).
