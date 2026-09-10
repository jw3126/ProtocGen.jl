module ProtocGen

import EnumX
import BufferedStreams
import OrderedCollections: OrderedDict
import StructHelpers
const SH = StructHelpers
using TOML

const PACKAGE_VERSION = let
    project = TOML.parsefile(joinpath(@__DIR__, "..", "Project.toml"))
    VersionNumber(project["version"])
end

struct OneOf{T}
    name::Symbol
    value::T
end
SH.@batteries OneOf typesalt = 0x354681b8d92379e3

"""
    DecodeError(msg)

Thrown by generated `decode` methods when a wire-format invariant is violated
that the decoder can describe — e.g., a proto2 `required` field is missing
from the input. Distinct from `EOFError` and the codec's lower-level errors.
"""
struct DecodeError <: Exception
    msg::String
end

function Base.showerror(io::IO, e::DecodeError)
    print(io, "DecodeError: ", e.msg)
end

function Base.getindex(t::OneOf)
    return t.value
end
function Base.Pair(t::OneOf)
    return t.name => t.value
end

include("codec/Codecs.jl")

# OneOf-vs-OneOf merge: per the protobuf spec, when multiple members
# of the same oneof appear on the wire, only the last seen member is
# set. So when two top-level messages are merged, `s2`'s active member
# replaces `s1`'s. Defined here (not inside Codecs) because `OneOf` is
# declared in this module.
@inline Codecs._merge_structs(::OneOf, s2::OneOf) = s2

import .Codecs
import .Codecs:
    _decode,
    _decode!,
    _encode,
    AbstractProtoDecoder,
    AbstractProtoEncoder,
    ProtoDecoder,
    ProtoEncoder,
    BufferedVector,
    message_done,
    decode_tag,
    _encoded_size,
    _skip_and_capture!

abstract type AbstractProtoBufMessage end

function reserved_fields(::Type{T}) where {T}
    return (names = String[], numbers = Union{Int,UnitRange{Int}}[])
end

function extendable_field_numbers(::Type{T}) where {T}
    return Union{Int,UnitRange{Int}}[]
end

function oneof_field_types(::Type{T}) where {T}
    return (;)
end

function field_numbers(::Type{T}) where {T}
    return (;)
end

# Julia field names of the message's proto2 `required` fields. Codegen
# emits a method only for messages that have any. Required fields carry
# presence but are bare-typed, so the JSON/text printers use this to emit
# them even at their default value (the binary encoder always emits
# them); without it a printed message could be rejected by a strict
# parser as missing required fields.
function required_field_names(::Type{T}) where {T}
    return ()
end

# Maps each Julia field name → the JSON key it serializes to. Codegen
# emits a method per generated message reading the (already populated)
# `json_name` from the FieldDescriptor; the default-empty NamedTuple
# returned here means "use the Julia field name verbatim" — useful for
# in-process / hand-written types that haven't been through codegen.
function json_field_names(::Type{T}) where {T}
    return (;)
end

# Reflection infrastructure shared by the JSON / text-format companion
# packages (ProtocGenJSON.jl / ProtocGenText.jl): the FQN → Julia type
# registry, the codegen-emitted `register_message_type` target, the
# shared enum/field-name helpers, the per-type decode tables, and the
# `_decode_json_message` no-op stub. None of this depends on a
# format-specific library. Loaded *before* `gen/google/google.jl`
# because the bootstrap generated files call `PB.register_message_type`
# at module-load time, so the registry must already exist. The trait
# stubs above (`json_field_names`, `oneof_field_types`, …) and
# `AbstractProtoBufMessage` must already be in scope because
# `_field_tables` references them.
include("reflection.jl")

# Public binary codec surface. The underscore-prefixed `_encode` /
# `_decode` are the wire-level workhorses used by generated code; users
# should not have to touch `ProtoEncoder` / `ProtoDecoder` at all.
function encode(io::IO, msg::AbstractProtoBufMessage)
    _encode(ProtoEncoder(io), msg)
    return io
end

function encode(msg::AbstractProtoBufMessage)
    buf = IOBuffer()
    _encode(ProtoEncoder(buf), msg)
    return take!(buf)
end

function decode(io::IO, ::Type{T}) where {T<:AbstractProtoBufMessage}
    return _decode(ProtoDecoder(io), T)
end

function decode(bytes::AbstractVector{UInt8}, ::Type{T}) where {T<:AbstractProtoBufMessage}
    return _decode(ProtoDecoder(IOBuffer(bytes)), T)
end

include("../gen/google/google.jl")

include("codegen.jl")
include("plugin.jl")
include("plugin_app.jl")
include("wkt.jl")
include("rpc.jl")
include("testing.jl")

"""
    enum_metadata(x) -> NamedTuple

Return the custom protobuf options attached to enum value `x` as a `NamedTuple`.

Methods are generated (one per enum) only when codegen runs with
`[codegen] enum_metadata = true` *and* the proto tree declares at least one
scalar `extend google.protobuf.EnumValueOptions { … }` field. For an enum whose
values set one or more of those options, the returned `NamedTuple` has a fixed,
type-stable shape: one entry per declared option, filled with the value set on
`x` or that option's default when unset. An enum that sets none of the options
gets a method too — it returns the empty `NamedTuple` `(;)`. Calling this on an
enum from a module that generated no methods at all (the proto tree declares no
such extension) is a `MethodError` by design.
"""
function enum_metadata end

export encode, decode
export enum_metadata
export OneOf, AbstractProtoBufMessage, DecodeError, OrderedDict
export reserved_fields,
    extendable_field_numbers,
    oneof_field_types,
    field_numbers,
    json_field_names,
    required_field_names
# Reflection / FQN registry — shared with the ProtocGenJSON /
# ProtocGenText companion packages and used by codegen-emitted
# `register_message_type` calls.
export build_registry,
    REGISTRY,
    register_message_type,
    unregister_message_type,
    lookup_message_type
export AbstractRpcTransport, RpcError, StatusCode

end # module
