# Shared reflection infrastructure used by the JSON and text-format
# companion packages (ProtocGenJSON.jl / ProtocGenText.jl) and by the
# codegen bootstrap. None of the code in this file depends on a
# format-specific library (no JSON.jl, no Base64); it is pure schema
# metadata + an FQN → Julia type registry.
#
# Codegen emits `PB.register_message_type(fqn, T)` per message at
# module-load time, `PB.json_field_names` / `PB.required_field_names` /
# `PB.oneof_field_types` / `PB.field_numbers` per message, and a
# `PB._decode_json_message(::Abstract, json)` forwarding for abstract
# cycle supertypes. The trait stubs live in `ProtocGen.jl`; the registry,
# the shared enum/field helpers, the per-type decode tables, and the
# `_decode_json_message` no-op stub live here so the generated files
# resolve cleanly whether or not a format package is loaded.

import Base.ScopedValues: ScopedValue, with

# -----------------------------------------------------------------------------
# Message-type registry — FQN ("google.protobuf.Timestamp") → Julia type.
# Codegen emits a `register_message_type` call per message, populating this
# at module-load time. `Any.type_url` carries the FQN, and `lookup_message_type`
# is the reverse direction the format walkers use to decode embedded messages.
#
# The active table is the `REGISTRY` scoped value. Outside any `with`
# block, `REGISTRY[]` returns the process-global default table that
# bootstrap-time `register_message_type` calls populate during package
# load. Tests (and any other context that needs FQN isolation) wrap a
# block with `with(REGISTRY => build_registry())` to swap in a fresh
# table for the dynamic extent of the eval — that sidesteps the "two
# distinct definitions share an FQN" guard when re-`eval`-ing codegen
# output into a fresh anonymous module.
# -----------------------------------------------------------------------------

"""
    build_registry() -> Dict{String,Type}

Allocate a fresh FQN → type table. Used to seed `REGISTRY`'s default
and to mint isolated tables for `with(REGISTRY => build_registry()) do … end`
blocks.
"""
function build_registry()
    return Dict{String,Type}()
end

const REGISTRY = ScopedValue(build_registry())

"""
    register_message_type(fqn, T)

Associate `fqn` (e.g. `"google.protobuf.Timestamp"`) with the Julia type
`T` in the currently-active registry — the `with(REGISTRY => …)` overlay
if one is in scope, otherwise the process-global default table. Called
from generated `*_pb.jl` files at module-load time; user code typically
doesn't need to call this directly.

Re-registering the same `(fqn, T)` pair is a silent no-op (covers Revise
edits and re-`using` a precompiled package). Re-registering the same `fqn`
to a *different* Julia type throws — that means two distinct proto
definitions share an FQN and the active registry can't represent both.
Callers that need to round-trip both must either (a) wrap each `eval` in
its own `with(REGISTRY => build_registry())` scope, or (b) pass a
per-call `registry` argument to the format package's encode/decode.
"""
function register_message_type(fqn::AbstractString, ::Type{T}) where {T}
    key = String(fqn)
    registry = REGISTRY[]
    existing = get(registry, key, nothing)
    if existing === T
        return nothing
    elseif existing !== nothing
        throw(_duplicate_fqn_error(key, existing, T))
    end
    registry[key] = T
    return nothing
end

function _duplicate_fqn_error(key, existing, T)
    return ArgumentError(
        """
        protobuf FQN $(repr(key)) is already registered to $(existing); refusing to overwrite with $(T.name.name).
        Two distinct proto definitions share this FQN — wrap each eval in `with(ProtocGen.REGISTRY => ProtocGen.build_registry())`, or pass a per-call `registry` to the format package's encode/decode to disambiguate.""",
    )
end

"""
    unregister_message_type(fqn) -> Bool

Drop `fqn` from the currently-active registry; returns `true` if the
entry existed. Rarely needed now that registries can be scoped per
`with`-block — the preferred test isolation is `with(REGISTRY => build_registry())`
around the eval, which gives the scoped table its own lifetime.
"""
function unregister_message_type(fqn::AbstractString)
    return pop!(REGISTRY[], String(fqn), nothing) !== nothing
end

"""
    lookup_message_type(fqn; registry=nothing) -> Union{Type,Nothing}

Reverse of `register_message_type`. Returns `nothing` if no type was
registered under that FQN — typically because the user hasn't loaded
the proto module that defines it.

If `registry` is non-`nothing`, *only* that table is consulted (no
fallback to the active registry). This matches Go's resolver semantics
and lets callers fully control FQN → type resolution when they need to.
With `registry === nothing` the call reads from the active registry,
which is the `REGISTRY[]` overlay if a `with` block is in scope and the
process-global table otherwise.
"""
function lookup_message_type(
    fqn::AbstractString;
    registry::Union{Nothing,AbstractDict} = nothing,
)
    return get(@something(registry, REGISTRY[]), String(fqn), nothing)
end

# -----------------------------------------------------------------------------
# Enum name resolution — shared by the JSON and text codecs so the two
# can't drift on prefix, alias, or undeclared-value handling.
# -----------------------------------------------------------------------------

# Per-enum metadata: the proto wire-side prefix that codegen stripped from
# each value's Julia identifier (e.g. `"FEATURE_TYPE_"` for an enum whose
# values were `FEATURE_TYPE_FOO`/`FEATURE_TYPE_BAR`, leaving the Julia names
# `FOO` / `BAR`). Codegen emits an overload per stripped enum; the abstract
# default returns "" so verbatim-named enums and hand-written subtypes work
# unchanged. Read by the format walkers to (re)attach the prefix at the wire
# boundary.
function _enum_proto_prefix(::Type{<:Base.Enum})
    return ""
end

# The proto field name for a Julia struct field. Identical except when the
# proto name collides with a Julia keyword and codegen mangled it to
# `var"#end"` (`_jl_fieldname` in codegen.jl) — strip the marker to recover
# the wire name. (`#unknown_fields` never reaches this: every walk skips
# it first.)
function _proto_field_name(jl_name::Symbol)
    s = String(jl_name)
    return startswith(s, '#') ? SubString(s, 2) : SubString(s, 1)
end

# Wire name of `v`: the canonical declared name (EnumX's `Symbol`
# canonicalizes aliases) with the codegen-stripped prefix reattached, or
# `nothing` for a numeric value outside the declared set (which both wire
# forms render as a number instead).
function _enum_wire_name(v::Base.Enum)
    name = try
        Symbol(v)
    catch
        nothing
    end
    name === nothing && return nothing
    return string(_enum_proto_prefix(typeof(v)), name)
end

# Inverse: resolve a wire name — or, as ergonomic slack, the bare stripped
# form matching the Julia identifier — to a value of `E`; `nothing` when
# the name isn't declared.
function _enum_from_wire_name(::Type{E}, s::AbstractString) where {E<:Base.Enum}
    prefix = _enum_proto_prefix(E)
    name = startswith(s, prefix) ? SubString(s, lastindex(prefix) + 1) : SubString(s, 1)
    v = try
        getfield(parentmodule(E), Symbol(name))
    catch
        nothing
    end
    return v isa E ? v : nothing
end

# -----------------------------------------------------------------------------
# Per-message-type decode tables. These depend only on `T`, so they're
# built once and memoized — decoding N instances of a message costs one
# reflection walk, not N. Shared by the JSON and text decoders.
# -----------------------------------------------------------------------------

struct _FieldTables
    # JSON key → Julia field name. Accepts both the camelCase `json_name`
    # form and the original proto (snake_case) name, per the JSON spec.
    json_to_jl::Dict{String,Symbol}
    # proto field name → Julia field name (what the text format uses).
    proto_to_jl::Dict{String,Symbol}
    # oneof member name → (parent field, member type).
    oneof_members::Dict{Symbol,Tuple{Symbol,Type}}
end

const _FIELD_TABLES = IdDict{Type,_FieldTables}()
const _FIELD_TABLES_LOCK = ReentrantLock()

function _field_tables(::Type{T}) where {T<:AbstractProtoBufMessage}
    return lock(_FIELD_TABLES_LOCK) do
        get!(_FIELD_TABLES, T) do
            keys = json_field_names(T)
            json_to_jl = Dict{String,Symbol}()
            proto_to_jl = Dict{String,Symbol}()
            for jl_name in propertynames(keys)
                proto = String(_proto_field_name(jl_name))
                json_to_jl[getproperty(keys, jl_name)] = jl_name
                json_to_jl[proto] = jl_name
                proto_to_jl[proto] = jl_name
            end
            oneofs = oneof_field_types(T)
            members = Dict{Symbol,Tuple{Symbol,Type}}()
            for parent in propertynames(oneofs)
                mts = getproperty(oneofs, parent)
                for m in propertynames(mts)
                    members[m] = (parent, getproperty(mts, m))
                end
            end
            _FieldTables(json_to_jl, proto_to_jl, members)
        end
    end
end

# -----------------------------------------------------------------------------
# `_decode_json_message` stub. Codegen emits a forwarding method per
# abstract-cycle supertype (Struct / Value / ListValue) that calls
# `PB._decode_json_message(ConcreteT, json; kw...)`. The real method is
# defined by the ProtocGenJSON companion package; this bare `function …
# end` makes the generated forwarding resolve at load time even when the
# JSON package isn't loaded. Calling it without ProtocGenJSON loaded is
# a clean `MethodError` — the format package supplies the concrete
# `::Type{T}, ::AbstractDict` method.
# -----------------------------------------------------------------------------
function _decode_json_message end
