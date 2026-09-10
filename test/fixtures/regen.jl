#!/usr/bin/env julia
# Regenerate every test fixture under test/fixtures/pb/ from its
# .proto / .txtpb source. Requires `protoc` on PATH.
#
# Usage (from repo root):
#     julia test/fixtures/regen.jl
#
# Tests then load these binaries via `read(joinpath(FIXTURES, "<name>.pb"))`.
# Keeping the bytes on disk (instead of inlining UInt8 arrays in test files)
# makes tests independent of `protoc` at run time while still being
# regenerable from declarative inputs.

const HERE = @__DIR__
const PROTO = joinpath(HERE, "proto")
const TXTPB = joinpath(HERE, "txtpb")
const PB = joinpath(HERE, "pb")
# Test fixtures that import WKTs (e.g. `unittest_well_known_types.proto`)
# need protoc to find `google/protobuf/*.proto` somewhere — point it at
# our vendored copies under `gen/proto`. Always passing both paths is
# harmless for fixtures that don't import.
const WKT_PROTO = joinpath(HERE, "..", "..", "gen", "proto")

# (output_pb, source_proto, message, textproto_input).
# Each entry produces one binary by piping `txtpb` through
# `protoc --encode=<message>`.
const PAYLOADS = [
    ("sample_outer.pb", "sample.proto", "sample.Outer", "sample_outer.txtpb"),
    ("outer_maybe_zero.pb", "sample.proto", "sample.Outer", "outer_maybe_zero.txtpb"),
    ("outer_maybe_unset.pb", "sample.proto", "sample.Outer", "outer_maybe_unset.txtpb"),
    ("corpus_sample.pb", "corpus.proto", "corpus.Wide", "corpus_sample.txtpb"),
    ("maps_sample.pb", "maps.proto", "maps.Bag", "maps_sample.txtpb"),
    ("p2_full.pb", "p2.proto", "p2.Wrap", "p2_full.txtpb"),
    ("p2_minimal.pb", "p2.proto", "p2.Wrap", "p2_minimal.txtpb"),
    ("rep_sample.pb", "rep.proto", "rep.M", "rep_sample.txtpb"),
    ("maps_fx_sample.pb", "maps_fx.proto", "mfx.Bag", "maps_fx_sample.txtpb"),
    (
        "test_messages_proto2_full.pb",
        "test_messages_proto2_patched.proto",
        "protobuf_test_messages.proto2.TestAllTypesProto2",
        "test_messages_proto2_full.txtpb",
    ),
    (
        "test_messages_proto2_empty.pb",
        "test_messages_proto2_patched.proto",
        "protobuf_test_messages.proto2.TestAllTypesProto2",
        "test_messages_proto2_empty.txtpb",
    ),
    (
        "test_messages_proto3_full.pb",
        "test_messages_proto3.proto",
        "protobuf_test_messages.proto3.TestAllTypesProto3",
        "test_messages_proto3_full.txtpb",
    ),
    (
        "test_messages_proto3_empty.pb",
        "test_messages_proto3.proto",
        "protobuf_test_messages.proto3.TestAllTypesProto3",
        "test_messages_proto3_empty.txtpb",
    ),
]

# .proto files whose FileDescriptorSet we capture (as the codegen input
# fixture). Output name mirrors the proto name with `.pb` extension.
const DESCRIPTOR_SETS = [
    "sample.proto",
    "corpus.proto",
    "maps.proto",
    "p2.proto",
    "rep.proto",
    "maps_fx.proto",
    "test_messages_proto2_patched.proto",
    "test_messages_proto3.proto",
    "unittest_well_known_types.proto",
    "shadow.proto",
    # MWE for the `_pb_includes.jl` namespace-fragmentation bug.
    # `driver_cycle_a2.proto` transitively imports `driver_cycle_b.proto`
    # and `driver_cycle_a1.proto`; protoc's `--include_imports` pulls all
    # three into the FileDescriptorSet.
    "driver_cycle_a2.proto",
    # MWE for the package-aware topo sort: cross-package DAG that the
    # old alphabetical-batched sort would have interleaved. The a2 file
    # transitively imports both a1 and b, so `--include_imports` pulls
    # the full triple into the FileDescriptorSet.
    "driver_dag_a2.proto",
    # MWE for issue #14: a oneof with multiple arms sharing the same
    # message type. The generated `Union{...}` must deduplicate.
    "oneof_dup.proto",
    # Scalar `extend google.protobuf.EnumValueOptions` custom options on
    # enum values, backing the opt-in `enum_metadata` feature.
    "enum_meta.proto",
    # MWE for the nested-package driver bug: `nested_pkg.parent` is a
    # path-prefix of `nested_pkg.parent.child`. The inline emitter would
    # re-declare `module parent` as a fresh module when it reaches the
    # child, shadowing the parent's definitions. The child transitively
    # imports the parent, so `--include_imports` pulls both into the set.
    "nested_pkg_child.proto",
]

# .proto files captured WITH `--include_source_info`, so the FileDescriptorSet
# carries the `//` comments protoc otherwise strips. These back the docstring-
# retention tests. The sets above stay source-info-free to keep their bytes
# minimal and their golden output stable.
const DESCRIPTOR_SETS_WITH_SOURCE_INFO = ["docs.proto"]

function find_protoc()
    p = Sys.which("protoc")
    p === nothing && error("regen: `protoc` not found on PATH; install protobuf-compiler.")
    return p
end

function main()
    protoc = find_protoc()
    isdir(PB) || mkpath(PB)

    # `--include_imports` bundles transitive dependency descriptors into
    # the same FileDescriptorSet, so the codegen Universe sees imported
    # types (the WKT bindings, etc.) without a separate fetch.
    for proto in DESCRIPTOR_SETS
        out = joinpath(PB, replace(proto, r"\.proto$" => ".pb"))
        run(
            `$protoc --proto_path=$PROTO --proto_path=$WKT_PROTO --include_imports --descriptor_set_out=$out $proto`,
        )
        println("wrote $(relpath(out, HERE))")
    end

    # Same as above but `--include_source_info` retains the comments.
    for proto in DESCRIPTOR_SETS_WITH_SOURCE_INFO
        out = joinpath(PB, replace(proto, r"\.proto$" => ".pb"))
        run(
            `$protoc --proto_path=$PROTO --proto_path=$WKT_PROTO --include_imports --include_source_info --descriptor_set_out=$out $proto`,
        )
        println("wrote $(relpath(out, HERE))")
    end

    for (out_name, proto, msg, txtpb_name) in PAYLOADS
        out = joinpath(PB, out_name)
        in_path = joinpath(TXTPB, txtpb_name)
        cmd = pipeline(
            `$protoc --encode=$msg --proto_path=$PROTO --proto_path=$WKT_PROTO $proto`;
            stdin = in_path,
            stdout = out,
        )
        run(cmd)
        println("wrote $(relpath(out, HERE))")
    end
end

main()
