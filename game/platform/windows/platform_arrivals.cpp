// Godot bindings for exact arrival arithmetic and native hospital services.
#include "gdextension_interface.h"
#include "platform_guard_abi.h"
#include <boost/multiprecision/gmp.hpp>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <boost/geometry.hpp>
#include <boost/graph/adjacency_list.hpp>
#include <boost/graph/max_cardinality_matching.hpp>
#include <boost/graph/connected_components.hpp>
#include <boost/graph/dijkstra_shortest_paths.hpp>
#include <boost/graph/depth_first_search.hpp>
#include <boost/graph/breadth_first_search.hpp>
#include <boost/iterator/counting_iterator.hpp>
#include <boost/iterator/filter_iterator.hpp>
#include <boost/iterator/function_output_iterator.hpp>
#include <boost/iterator/transform_iterator.hpp>
#include "platform_graph_reachability.h"
#include <queue>
#include "platform_json_stream.h"
#include <boost/geometry/index/rtree.hpp>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <exception>
#include <thread>
#include <set>
#include <tuple>
#include <stdexcept>
#include <string>
#include <vector>
#include <unordered_map>

extern "C" uint64_t ogh_current_thread_cpu_us(void);
extern "C" int ogh_monotonic_clock(int64_t* ticks, int64_t* frequency);

namespace {
using Q = boost::multiprecision::mpq_rational;
using Z = boost::multiprecision::mpz_int;
struct Raw { alignas(8) unsigned char data[OGH_VARIANT_SIZE]; };
struct Builtin { alignas(8) unsigned char data[8]; };
GDExtensionInterfaceVariantNewNil new_nil;
GDExtensionInterfaceVariantNewCopy new_copy;
GDExtensionInterfaceVariantDestroy destroy;
GDExtensionInterfaceVariantGetType type;
GDExtensionInterfaceStringNewWithUtf8Chars new_string;
GDExtensionInterfaceStringToUtf8Chars to_utf8;
GDExtensionInterfaceStringNameNewWithUtf8Chars new_name;
GDExtensionInterfaceDictionaryOperatorIndex dict_index;
GDExtensionInterfaceArrayOperatorIndexConst array_index;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
GDExtensionVariantFromTypeConstructorFunc from_type[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX];
GDExtensionTypeFromVariantConstructorFunc to_type[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX];
GDExtensionPtrConstructor construct[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX];
GDExtensionPtrDestructor destruct[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX];
GDExtensionPtrBuiltInMethod array_size, array_append, dictionary_keys, dictionary_get;
GDExtensionClassLibraryPtr library;
Builtin math_class;
Builtin ref_class;
GDExtensionInterfaceClassdbConstructObject3 construct_object;
GDExtensionInterfaceObjectSetInstance set_instance;
GDExtensionInterfaceObjectMethodBindPtrcall object_ptrcall;
GDExtensionMethodBindPtr notification;

struct V {
    Raw raw;
    V() { new_nil(&raw); }
    explicit V(GDExtensionConstVariantPtr source) { new_copy(&raw, source); }
    V(const V& other) { new_copy(&raw, &other.raw); }
    V& operator=(const V& other) {
        if (this != &other) { destroy(&raw); new_copy(&raw, &other.raw); }
        return *this;
    }
    ~V() { destroy(&raw); }
    static V typed(GDExtensionVariantType kind, const void* source) {
        V result; destroy(&result.raw); from_type[kind](&result.raw, const_cast<void*>(source)); return result;
    }
    static V text(const std::string& value) {
        Builtin string; new_string(&string, value.c_str());
        V result = typed(GDEXTENSION_VARIANT_TYPE_STRING, &string);
        destruct[GDEXTENSION_VARIANT_TYPE_STRING](&string); return result;
    }
    static V number(int64_t value) { return typed(GDEXTENSION_VARIANT_TYPE_INT, &value); }
    bool nil() const { return type(&raw) == GDEXTENSION_VARIANT_TYPE_NIL; }
    std::string text() const {
        Builtin string; to_type[GDEXTENSION_VARIANT_TYPE_STRING](&string, const_cast<Raw*>(&raw));
        int64_t length = to_utf8(&string, nullptr, 0);
        std::string result(static_cast<size_t>(length), '\0');
        to_utf8(&string, &result[0], length);
        destruct[GDEXTENSION_VARIANT_TYPE_STRING](&string); return result;
    }
    int64_t number() const { int64_t value; to_type[GDEXTENSION_VARIANT_TYPE_INT](&value, const_cast<Raw*>(&raw)); return value; }
};
template<GDExtensionVariantType Kind> struct B {
    Builtin raw;
    B() { construct[Kind](&raw, nullptr); }
    explicit B(const V& source) { to_type[Kind](&raw, const_cast<Raw*>(&source.raw)); }
    B(const B&) = delete;
    ~B() { destruct[Kind](&raw); }
    V value() const { return V::typed(Kind, &raw); }
};
struct A : B<GDEXTENSION_VARIANT_TYPE_ARRAY> {
    using B::B;
    int64_t size() const { int64_t size; array_size(const_cast<Builtin*>(&raw), nullptr, &size, 0); return size; }
    V at(int64_t index) const { return V(array_index(&raw, index)); }
    void append(const V& value) { const void* args[] = { &value.raw }; array_append(&raw, args, nullptr, 1); }
};
struct D : B<GDEXTENSION_VARIANT_TYPE_DICTIONARY> {
    using B::B;
    V get(const char* key) const {
        return get(V::text(key));
    }
    V get(const V& key) const {
        V result, fallback;
        const void* args[] = {&key.raw, &fallback.raw};
        dictionary_get(const_cast<Builtin*>(&raw), args, &result.raw, 2);
        return result;
    }
    void set(const char* key, const V& value) {
        V name = V::text(key); auto slot = dict_index(&raw, &name.raw);
        destroy(slot); new_copy(slot, &value.raw);
    }
    V keys() const { A keys; dictionary_keys(const_cast<Builtin*>(&raw), nullptr, &keys.raw, 0); return keys.value(); }
};

std::string rational_input(const V& value) {
    if (type(&value.raw) == GDEXTENSION_VARIANT_TYPE_INT) return std::to_string(value.number());
    if (type(&value.raw) != GDEXTENSION_VARIANT_TYPE_DICTIONARY) throw std::runtime_error("精确分数必须是整数或分数字典");
    D fraction(value); V numerator = fraction.get("n"), denominator = fraction.get("d");
    if (type(&numerator.raw) != GDEXTENSION_VARIANT_TYPE_STRING || type(&denominator.raw) != GDEXTENSION_VARIANT_TYPE_STRING)
        throw std::runtime_error("精确分数需要十进制文本");
    std::string n = numerator.text(), d = denominator.text();
    auto decimal = [](const std::string& text) {
        size_t first = !text.empty() && (text[0] == '-' || text[0] == '+') ? 1 : 0;
        return first < text.size() && std::all_of(text.begin() + first, text.end(), [](char digit) { return digit >= '0' && digit <= '9'; });
    };
    if (!decimal(n) || !decimal(d)) throw std::runtime_error("精确分数不是十进制整数");
    if (d.find_first_not_of("+-0") == std::string::npos) throw std::runtime_error("精确分数分母不能为零");
    return n + "/" + d;
}
Q rational(const V& value) {
    Q result(rational_input(value).c_str());
    // GMP's string assignment does not reduce fractions. Arithmetic assumes
    // canonical operands, and the saved decimal protocol requires them too.
    mpq_canonicalize(result.backend().data());
    return result;
}
V fraction(const Q& value) {
    D result;
    result.set("n", V::text(numerator(value).str()));
    result.set("d", V::text(denominator(value).str()));
    return result.value();
}
V failure(const std::string& reason) {
    D result;
    result.set("error", V::text("invalid_resource_model"));
    result.set("bottleneck", V::text(reason));
    return result.value();
}
V calculate_fraction(int operation, const V& first, const V& second) {
    Q a = rational(first), b = rational(second), result;
    switch (operation) {
        case 0: result = a; break;
        case 1: result = a + b; break;
        case 2: result = a - b; break;
        case 3: result = a * b; break;
        case 4: if (b == 0) throw std::runtime_error("分数除数为零"); result = a / b; break;
        case 5: result = a == b ? 0 : a < b ? -1 : 1; break;
        default: throw std::runtime_error("未知分数运算");
    }
    return fraction(result);
}
V calculate_integer(int operation, const V& first, const V& second) {
    Z a(first.text().c_str()), b(second.text().c_str()), result, remainder;
    switch (operation) {
        case 0: result = a + b; break;
        case 1: result = a * b; break;
        case 2: case 3:
            if (b == 0) throw std::runtime_error("整数除数为零");
            mpz_tdiv_qr(result.backend().data(), remainder.backend().data(), a.backend().data(), b.backend().data()); break;
        case 4: mpz_gcd(result.backend().data(), a.backend().data(), b.backend().data()); break;
        case 5: result = a == b ? 0 : a < b ? -1 : 1; break;
        default: throw std::runtime_error("未知整数运算");
    }
    D output; output.set("value", V::text(result.str())); output.set("remainder", V::text(remainder.str())); return output.value();
}
#include "platform_spatial_index.h"
#include "platform_route_queue.h"
#include "platform_bed_matching.h"
#include "platform_grid_component.h"
#include "platform_grid_distance.h"
#include "platform_unit_static_masks.h"
#include "platform_floor_graph.h"
#include "platform_entry_order.h"
#include "platform_environment_coverage.h"
#include "platform_public_regions.h"
#include "platform_room_components.h"
#include "platform_route_search.h"
#include "platform_json_stream.inc"
#include "platform_backup_zip.h"
enum Method { FRACTION, INTEGER, THREAD_CPU, MONOTONIC_CLOCK, PERSONAL_BED_MATCHING, GRID_COMPONENT, ROUTE_SEARCH, GRID_DISTANCE_FIELD, FLOOR_GRAPH_BUILD, UNIT_STATIC_MASKS, ENTRY_ORDER, PUBLIC_REGION_COMPONENTS, ENVIRONMENT_COVERAGE_MASKS, ENVIRONMENT_COVERAGE, GRID_STRUCTURAL_FIELDS, GRID_FIRST_DISABLED, ROOM_COMPONENTS };
struct MethodInfo { const char* name; Method method; std::vector<GDExtensionVariantType> arguments; };
MethodInfo methods[] = {
    {"room_components", ROOM_COMPONENTS, {GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"grid_first_disabled", GRID_FIRST_DISABLED, {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_INT}},
    {"grid_structural_fields", GRID_STRUCTURAL_FIELDS, {GDEXTENSION_VARIANT_TYPE_ARRAY}},
    {"environment_coverage_masks", ENVIRONMENT_COVERAGE_MASKS, {GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"environment_coverage", ENVIRONMENT_COVERAGE, {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"public_region_components", PUBLIC_REGION_COMPONENTS, {GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"entry_order", ENTRY_ORDER, {GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"floor_graph_build", FLOOR_GRAPH_BUILD, {GDEXTENSION_VARIANT_TYPE_OBJECT, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}},
    {"unit_static_masks", UNIT_STATIC_MASKS, {GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"grid_distance_field", GRID_DISTANCE_FIELD, {GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"route_search", ROUTE_SEARCH, {GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"grid_component", GRID_COMPONENT, {GDEXTENSION_VARIANT_TYPE_ARRAY, GDEXTENSION_VARIANT_TYPE_ARRAY, GDEXTENSION_VARIANT_TYPE_ARRAY, GDEXTENSION_VARIANT_TYPE_BOOL}},
    {"personal_bed_matching", PERSONAL_BED_MATCHING, {GDEXTENSION_VARIANT_TYPE_ARRAY, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"fraction", FRACTION, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_DICTIONARY, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"integer", INTEGER, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_STRING, GDEXTENSION_VARIANT_TYPE_STRING}},
    {"thread_cpu", THREAD_CPU, {}},
    {"monotonic_clock", MONOTONIC_CLOCK, {}},
};
V invoke(Method method, const std::vector<V>& args) {
    try {
        if (method == GRID_FIRST_DISABLED) return first_disabled_grid_origin(args[0], args[1], args[2]);
        if (method == GRID_STRUCTURAL_FIELDS) return solve_grid_structural_fields(args[0]);
        if (method == ENVIRONMENT_COVERAGE_MASKS) return build_environment_coverage_masks(args[0]);
        if (method == ENVIRONMENT_COVERAGE) return solve_environment_coverage(args[0], args[1]);
        if (method == PERSONAL_BED_MATCHING) return solve_personal_bed_matching(args[0], args[1]);
        if (method == GRID_COMPONENT) return solve_grid_component(args[0], args[1], args[2], args[3]);
        if (method == ROOM_COMPONENTS) return solve_room_components(args[0]);
        if (method == GRID_DISTANCE_FIELD) return solve_grid_distance_field(args[0], args[1], args[2], args[3]);
        if (method == FLOOR_GRAPH_BUILD) return build_floor_graph(args[0], args[1], args[2], args[3]);
        if (method == UNIT_STATIC_MASKS) return build_unit_static_masks(args[0]);
        if (method == ENTRY_ORDER) return solve_entry_order(args[0], args[1]);
        if (method == PUBLIC_REGION_COMPONENTS) return solve_public_region_components(args[0]);
        if (method == ROUTE_SEARCH) return solve_route_search(args[0]);
        if (method == FRACTION) return calculate_fraction(static_cast<int>(args[0].number()), args[1], args[2]);
        if (method == MONOTONIC_CLOCK) {
            int64_t ticks, frequency;
            if (!ogh_monotonic_clock(&ticks, &frequency)) return failure("单调时钟不可用");
            D result; result.set("qpc_ticks", V::number(ticks)); result.set("qpc_frequency", V::number(frequency));
            return result.value();
        }
        if (method == THREAD_CPU) {
            uint64_t elapsed = ogh_current_thread_cpu_us();
            if (elapsed == UINT64_MAX) return failure("线程 CPU 时间不可用");
            D result; result.set("cpu_us", V::number(static_cast<int64_t>(elapsed)));
            return result.value();
        }
        return calculate_integer(static_cast<int>(args[0].number()), args[1], args[2]);
    } catch (const std::exception& error) {
        if (method == GRID_DISTANCE_FIELD || method == GRID_STRUCTURAL_FIELDS) {
            D result; GDExtensionBool ok = false;
            result.set("ok", V::typed(GDEXTENSION_VARIANT_TYPE_BOOL, &ok));
            result.set("error", V::text(error.what())); return result.value();
        }
        return failure(error.what());
    }
}
void call(void* userdata, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
          GDExtensionInt count, GDExtensionVariantPtr returned, GDExtensionCallError* error) {
    auto& method = *static_cast<MethodInfo*>(userdata); error->error = GDEXTENSION_CALL_OK;
    std::vector<V> values;
    if (count != static_cast<int64_t>(method.arguments.size())) { error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; return; }
    for (int64_t i = 0; i < count; ++i) {
        if (type(args[i]) != method.arguments[i]) { error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; error->argument = static_cast<int32_t>(i); error->expected = method.arguments[i]; return; }
        values.emplace_back(args[i]);
    }
    V result = invoke(method.method, values); destroy(returned); new_copy(returned, &result.raw);
}
void ptrcall(void* userdata, GDExtensionClassInstancePtr, const GDExtensionConstTypePtr* args, GDExtensionTypePtr returned) {
    auto& method = *static_cast<MethodInfo*>(userdata); std::vector<V> values;
    for (size_t i = 0; i < method.arguments.size(); ++i) values.push_back(V::typed(method.arguments[i], args[i]));
    V result = invoke(method.method, values);
    destruct[GDEXTENSION_VARIANT_TYPE_DICTIONARY](returned);
    to_type[GDEXTENSION_VARIANT_TYPE_DICTIONARY](returned, &result.raw);
}
}

extern "C" void ogh_math_initialize(GDExtensionInterfaceGetProcAddress api, GDExtensionClassLibraryPtr owner) {
    library = owner;
#define LOAD(name, variable) variable = reinterpret_cast<decltype(variable)>(api(name))
    LOAD("variant_new_nil", new_nil); LOAD("variant_new_copy", new_copy); LOAD("variant_destroy", destroy);
    LOAD("variant_get_type", type); LOAD("string_new_with_utf8_chars", new_string); LOAD("string_to_utf8_chars", to_utf8);
    LOAD("string_name_new_with_utf8_chars", new_name); LOAD("dictionary_operator_index", dict_index);
    LOAD("array_operator_index_const", array_index);
    LOAD("classdb_register_extension_class6", register_class); LOAD("classdb_register_extension_class_method", register_method);
    LOAD("classdb_unregister_extension_class", unregister_class);
    LOAD("classdb_construct_object3", construct_object); LOAD("object_set_instance", set_instance);
    LOAD("object_method_bind_ptrcall", object_ptrcall);
    auto get_bind = reinterpret_cast<GDExtensionInterfaceClassdbGetMethodBind>(api("classdb_get_method_bind"));
    auto get_from = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(api("get_variant_from_type_constructor"));
    auto get_to = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(api("get_variant_to_type_constructor"));
    auto get_ctor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrConstructor>(api("variant_get_ptr_constructor"));
    auto get_dtor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(api("variant_get_ptr_destructor"));
    auto get_method = reinterpret_cast<GDExtensionInterfaceVariantGetPtrBuiltinMethod>(api("variant_get_ptr_builtin_method"));
    for (auto kind : {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_FLOAT, GDEXTENSION_VARIANT_TYPE_BOOL, GDEXTENSION_VARIANT_TYPE_STRING_NAME, GDEXTENSION_VARIANT_TYPE_CALLABLE, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY, GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, GDEXTENSION_VARIANT_TYPE_STRING, GDEXTENSION_VARIANT_TYPE_DICTIONARY, GDEXTENSION_VARIANT_TYPE_ARRAY}) {
        from_type[kind] = get_from(kind); to_type[kind] = get_to(kind);
        construct[kind] = get_ctor(kind, 0); destruct[kind] = get_dtor(kind);
    }
    from_type[GDEXTENSION_VARIANT_TYPE_OBJECT] = get_from(GDEXTENSION_VARIANT_TYPE_OBJECT);
    to_type[GDEXTENSION_VARIANT_TYPE_OBJECT] = get_to(GDEXTENSION_VARIANT_TYPE_OBJECT);
    // Rect2 is a POD input for unit masks and direct spatial queries.
    from_type[GDEXTENSION_VARIANT_TYPE_RECT2] = get_from(GDEXTENSION_VARIANT_TYPE_RECT2);
    to_type[GDEXTENSION_VARIANT_TYPE_RECT2] = get_to(GDEXTENSION_VARIANT_TYPE_RECT2);
    from_type[GDEXTENSION_VARIANT_TYPE_VECTOR2I] = get_from(GDEXTENSION_VARIANT_TYPE_VECTOR2I);
    to_type[GDEXTENSION_VARIANT_TYPE_VECTOR2I] = get_to(GDEXTENSION_VARIANT_TYPE_VECTOR2I);
    Builtin size_name, append_name, keys_name, get_name, object_name, notification_name, empty_name; Builtin hint;
    new_name(&size_name, "size"); new_name(&append_name, "append"); new_name(&keys_name, "keys");
    array_size = get_method(GDEXTENSION_VARIANT_TYPE_ARRAY, &size_name, OGH_ARRAY_SIZE_HASH);
    array_append = get_method(GDEXTENSION_VARIANT_TYPE_ARRAY, &append_name, OGH_ARRAY_APPEND_HASH);
    dictionary_keys = get_method(GDEXTENSION_VARIANT_TYPE_DICTIONARY, &keys_name, OGH_DICTIONARY_KEYS_HASH);
    new_name(&get_name, "get");
    dictionary_get = get_method(GDEXTENSION_VARIANT_TYPE_DICTIONARY, &get_name, OGH_DICTIONARY_GET_HASH);
    new_name(&math_class, "PlatformArrivalMath"); new_name(&ref_class, "RefCounted"); new_name(&empty_name, ""); new_string(&hint, "");
    new_name(&object_name, "Object"); new_name(&notification_name, "notification");
    notification = get_bind(&object_name, &notification_name, OGH_NOTIFICATION_HASH);
    GDExtensionClassCreationInfo6 info{}; info.is_exposed = 1; info.is_abstract = 1;
    register_class(owner, &math_class, &ref_class, &info);
    GDExtensionPropertyInfo output{}; output.type = GDEXTENSION_VARIANT_TYPE_DICTIONARY;
    output.name = &empty_name; output.class_name = &empty_name; output.hint_string = &hint; output.usage = 6;
    for (auto& entry : methods) {
        Builtin name; new_name(&name, entry.name);
        std::vector<GDExtensionPropertyInfo> arguments(entry.arguments.size(), output);
        std::vector<Builtin> argument_names(entry.arguments.size());
        std::vector<GDExtensionClassMethodArgumentMetadata> metadata(entry.arguments.size(), GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE);
        const char* names[] = {"operation", "first", "second", "options"};
        for (size_t i = 0; i < arguments.size(); ++i) {
            arguments[i].type = entry.arguments[i]; new_name(&argument_names[i], names[i]); arguments[i].name = &argument_names[i];
        }
        GDExtensionClassMethodInfo method{}; method.name = &name; method.method_userdata = &entry;
        method.call_func = call; method.ptrcall_func = ptrcall;
        method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
        method.has_return_value = 1; method.return_value_info = &output;
        method.argument_count = static_cast<uint32_t>(arguments.size()); method.arguments_info = arguments.data(); method.arguments_metadata = metadata.data();
        register_method(owner, &math_class, &method);
        for (Builtin& argument_name : argument_names) get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&argument_name);
        get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&name);
    }
    destruct[GDEXTENSION_VARIANT_TYPE_STRING](&hint);
    spatial_register(api);
    route_queue_register(api);
    json_register(api);
    route_search_initialize(api);
    backup_zip_register(api);
    grid_distance_initialize(api);
    unit_static_masks_initialize(api);
    floor_graph_initialize(api);
    entry_order_initialize(api);
    for (Builtin* name : {&size_name, &append_name, &keys_name, &get_name, &object_name, &notification_name, &empty_name}) get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(name);
#undef LOAD
}
extern "C" void ogh_math_deinitialize(GDExtensionInterfaceGetProcAddress api) {
    route_search_deinitialize(api);
    unregister_class(library, &backup_zip_class);
    route_queue_unregister(api);
    json_unregister(api);
    unregister_class(library, &spatial_class);
    unregister_class(library, &math_class);
    auto get_dtor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(api("variant_get_ptr_destructor"));
    get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&spatial_class);
    get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&backup_zip_class);
    get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&math_class);
    get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&ref_class);
}
