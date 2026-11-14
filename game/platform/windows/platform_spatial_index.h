// Included inside the bridge namespace after the shared Variant adapters.
// Boost owns the spatial tree. The adapter only maps floor/identity/rectangles.
namespace bg = boost::geometry;
namespace bgi = boost::geometry::index;
using SpatialPoint = bg::model::d2::point_xy<double>;
using SpatialBox = bg::model::box<SpatialPoint>;
struct SpatialInstance {
    struct Record {
        int64_t floor;
        SpatialBox bounds;
        V identifier;
    };
    using Records = std::map<std::string, Record>;
    using Entry = Records::value_type;
    using Tree = bgi::rtree<std::pair<SpatialBox, const Entry*>, bgi::quadratic<16>>;
    // Map nodes keep their addresses through insertions. Remove their tree
    // entries first so every query can read the original Godot identifier.
    V ids_key = V::text("ids");
    Records records;
    std::map<int64_t, Tree> floors;
    void remove(const std::string& id) {
        auto found = records.find(id);
        if (found == records.end()) return;
        auto floor = floors.find(found->second.floor);
        floor->second.remove({found->second.bounds, &*found});
        if (floor->second.empty()) floors.erase(floor);
        records.erase(found);
    }
};
Builtin spatial_class;
double spatial_number(const V& value) {
    double number;
    if (type(&value.raw) == GDEXTENSION_VARIANT_TYPE_INT) number = static_cast<double>(value.number());
    else if (type(&value.raw) == GDEXTENSION_VARIANT_TYPE_FLOAT)
        to_type[GDEXTENSION_VARIANT_TYPE_FLOAT](&number, const_cast<Raw*>(&value.raw));
    else throw std::runtime_error("Spatial coordinates must be numbers");
    if (!std::isfinite(number)) throw std::runtime_error("Spatial coordinates must be finite");
    return number;
}
SpatialBox spatial_box(const V& raw) {
    A values(raw);
    if (values.size() != 4) throw std::runtime_error("Spatial rectangle requires four coordinates");
    double x = spatial_number(values.at(0)), y = spatial_number(values.at(1));
    double width = spatial_number(values.at(2)), height = spatial_number(values.at(3));
    if (width < 0 || height < 0) throw std::runtime_error("Spatial rectangle has negative size");
    return {{x, y}, {x + width, y + height}};
}
SpatialBox spatial_rect(const V& value) {
    // The pinned engine uses Rect2's four-float ABI. Promote each component
    // before adding extents, exactly like the original Array -> double path.
    struct RawRect { float x, y, width, height; } raw;
    to_type[GDEXTENSION_VARIANT_TYPE_RECT2](&raw, const_cast<Raw*>(&value.raw));
    double x = raw.x, y = raw.y, width = raw.width, height = raw.height;
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(width) || !std::isfinite(height))
        throw std::runtime_error("Spatial coordinates must be finite");
    if (width < 0 || height < 0) throw std::runtime_error("Spatial rectangle has negative size");
    return {{x, y}, {x + width, y + height}};
}
// A floor layout already owns all its rectangles. Pack them into one Boost
// tree and publish both maps together only after every record validates.
void spatial_build_floor(SpatialInstance& instance, int64_t floor, const D& rectangles) {
    if (!instance.records.empty()) throw std::runtime_error("Bulk load requires an empty spatial index");
    SpatialInstance prepared;
    A keys(rectangles.keys());
    const int64_t count = keys.size();
    std::vector<SpatialInstance::Tree::value_type> entries;
    entries.reserve(count);
    for (int64_t i = 0; i < count; ++i) {
        V id = keys.at(i);
        V bounds = rectangles.get(id);
        if (type(&id.raw) != GDEXTENSION_VARIANT_TYPE_STRING || type(&bounds.raw) != GDEXTENSION_VARIANT_TYPE_RECT2)
            throw std::runtime_error("Spatial layout requires string identities and Rect2 bounds");
        auto box = spatial_rect(bounds);
        auto entry = prepared.records.emplace(id.text(), SpatialInstance::Record{floor, box, id}).first;
        entries.emplace_back(box, &*entry);
    }
    if (!entries.empty()) prepared.floors.try_emplace(floor, entries.begin(), entries.end());
    instance.records.swap(prepared.records);
    instance.floors.swap(prepared.floors);
}
enum class SpatialMethod { CLEAR, BUILD_FLOOR, UPDATE, UPDATE_RECT, REMOVE, QUERY, QUERY_MANY, QUERY_RECT, RECT_IDS };
struct SpatialMethodInfo { const char* name; SpatialMethod method; std::vector<GDExtensionVariantType> arguments; };
SpatialMethodInfo spatial_methods[] = {
    {"clear", SpatialMethod::CLEAR, {}},
    {"build_floor", SpatialMethod::BUILD_FLOOR, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_DICTIONARY}},
    {"update", SpatialMethod::UPDATE, {GDEXTENSION_VARIANT_TYPE_STRING, GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_ARRAY}},
    {"update_rect", SpatialMethod::UPDATE_RECT, {GDEXTENSION_VARIANT_TYPE_STRING, GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_RECT2}},
    {"remove", SpatialMethod::REMOVE, {GDEXTENSION_VARIANT_TYPE_STRING}},
    {"query", SpatialMethod::QUERY, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_ARRAY}},
    {"query_many", SpatialMethod::QUERY_MANY, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_ARRAY}},
    {"query_rect", SpatialMethod::QUERY_RECT, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_RECT2}},
    {"query_rect_ids", SpatialMethod::RECT_IDS, {GDEXTENSION_VARIANT_TYPE_INT, GDEXTENSION_VARIANT_TYPE_RECT2}}
};
template<class ReadArgument>
V spatial_invoke(SpatialMethod method, SpatialInstance& instance, ReadArgument argument) {
    try {
        if (method == SpatialMethod::CLEAR) { instance.floors.clear(); instance.records.clear(); }
        else if (method == SpatialMethod::BUILD_FLOOR) spatial_build_floor(instance, argument(0).number(), D(argument(1)));
        else if (method == SpatialMethod::REMOVE) instance.remove(argument(0).text());
        else if (method == SpatialMethod::UPDATE || method == SpatialMethod::UPDATE_RECT) {
            V identifier = argument(0);
            auto id = identifier.text(); auto floor = argument(1).number();
            auto box = method == SpatialMethod::UPDATE_RECT ? spatial_rect(argument(2)) : spatial_box(argument(2));
            auto entry = instance.records.find(id);
            if (entry == instance.records.end()) {
                entry = instance.records.emplace(id, SpatialInstance::Record{floor, box, identifier}).first;
            } else {
                auto previous = instance.floors.find(entry->second.floor);
                previous->second.remove({entry->second.bounds, &*entry});
                if (previous->first != floor && previous->second.empty()) instance.floors.erase(previous);
                entry->second.floor = floor;
                entry->second.bounds = box;
                entry->second.identifier = identifier;
            }
            try {
                instance.floors[floor].insert({box, &*entry});
            } catch (...) {
                instance.records.erase(entry);
                throw;
            }
        } else {
            A ids;
            std::vector<SpatialBox> rectangles;
            if (method == SpatialMethod::QUERY_MANY) {
                A inputs(argument(1));
                rectangles.reserve(inputs.size());
                for (int64_t i = 0; i < inputs.size(); ++i) {
                    V rectangle = inputs.at(i);
                    if (type(&rectangle.raw) != GDEXTENSION_VARIANT_TYPE_ARRAY)
                        throw std::runtime_error("Spatial rectangle must be an array");
                    auto box = spatial_box(rectangle);
                    if (!std::isfinite(bg::get<bg::max_corner, 0>(box)) || !std::isfinite(bg::get<bg::max_corner, 1>(box)))
                        throw std::runtime_error("Spatial rectangle endpoint must be finite");
                    rectangles.push_back(box);
                }
            }
            auto floor = instance.floors.find(argument(0).number());
            if (floor != instance.floors.end()) {
                if (method != SpatialMethod::QUERY_MANY) {
                    auto box = method == SpatialMethod::QUERY ? spatial_box(argument(1)) : spatial_rect(argument(1));
                    floor->second.query(bgi::intersects(box), boost::make_function_output_iterator([&ids](const auto& hit) {
                        ids.append(hit.second->second.identifier);
                    }));
                } else {
                    std::set<std::string> candidates;
                    auto collect = boost::make_function_output_iterator([&candidates](const auto& hit) {
                        candidates.insert(hit.second->first);
                    });
                    for (const auto& box : rectangles) floor->second.query(bgi::intersects(box), collect);
                    for (const auto& id : candidates) ids.append(instance.records.at(id).identifier);
                }
            }
            if (method == SpatialMethod::RECT_IDS) return ids.value();
            D output;
            auto slot = dict_index(&output.raw, &instance.ids_key.raw);
            destroy(slot); from_type[GDEXTENSION_VARIANT_TYPE_ARRAY](slot, &ids.raw);
            return output.value();
        }
        return D().value();
    } catch (const std::exception& error) { return failure(error.what()); }
}
void spatial_call(void* userdata, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
                  GDExtensionInt count, GDExtensionVariantPtr returned, GDExtensionCallError* error) {
    auto& method = *static_cast<SpatialMethodInfo*>(userdata); error->error = GDEXTENSION_CALL_OK;
    if (count != static_cast<int64_t>(method.arguments.size())) { error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; return; }
    for (int64_t i = 0; i < count; ++i) {
        if (type(args[i]) != method.arguments[i]) { error->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; error->argument = static_cast<int32_t>(i); error->expected = method.arguments[i]; return; }
    }
    V result = spatial_invoke(method.method, *static_cast<SpatialInstance*>(instance), [&](size_t i) { return V(args[i]); });
    destroy(returned); new_copy(returned, &result.raw);
}
void spatial_ptrcall(void* userdata, GDExtensionClassInstancePtr instance, const GDExtensionConstTypePtr* args, GDExtensionTypePtr returned) {
    auto& method = *static_cast<SpatialMethodInfo*>(userdata);
    V result = spatial_invoke(method.method, *static_cast<SpatialInstance*>(instance), [&](size_t i) { return V::typed(method.arguments[i], args[i]); });
    if (method.method == SpatialMethod::RECT_IDS) {
        destroy(returned); new_copy(returned, &result.raw);
        return;
    }
    destruct[GDEXTENSION_VARIANT_TYPE_DICTIONARY](returned); to_type[GDEXTENSION_VARIANT_TYPE_DICTIONARY](returned, &result.raw);
}
GDExtensionObjectPtr spatial_create(void*, GDExtensionBool notify) {
    auto* instance = new SpatialInstance; auto object = construct_object(&ref_class);
    set_instance(object, &spatial_class, instance);
    if (notify) {
        int64_t postinitialize = 0; GDExtensionBool reversed = 0;
        const void* args[] = {&postinitialize, &reversed}; object_ptrcall(notification, object, args, nullptr);
    }
    return object;
}
void spatial_free(void*, GDExtensionClassInstancePtr instance) { delete static_cast<SpatialInstance*>(instance); }
void spatial_register(GDExtensionInterfaceGetProcAddress api) {
    auto get_dtor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(api("variant_get_ptr_destructor"));
    Builtin empty, hint; new_name(&empty, ""); new_string(&hint, ""); new_name(&spatial_class, "PlatformSpatialIndex");
    GDExtensionClassCreationInfo6 info{}; info.is_exposed = 1; info.create_instance_func = spatial_create; info.free_instance_func = spatial_free;
    register_class(library, &spatial_class, &ref_class, &info);
    GDExtensionPropertyInfo output{}; output.type = GDEXTENSION_VARIANT_TYPE_DICTIONARY;
    output.name = &empty; output.class_name = &empty; output.hint_string = &hint; output.usage = 6;
    for (auto& entry : spatial_methods) {
        Builtin name; new_name(&name, entry.name);
        std::vector<GDExtensionPropertyInfo> args(entry.arguments.size(), output);
        std::vector<Builtin> names(entry.arguments.size());
        std::vector<GDExtensionClassMethodArgumentMetadata> metadata(entry.arguments.size(), GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE);
        bool query = entry.method == SpatialMethod::QUERY || entry.method == SpatialMethod::QUERY_MANY || entry.method == SpatialMethod::QUERY_RECT || entry.method == SpatialMethod::RECT_IDS;
        const char* argument_names[] = {query ? "floor_id" : "id", entry.method == SpatialMethod::QUERY_MANY ? "rectangles" : query ? "rectangle" : "floor_id", "rectangle"};
        if (entry.method == SpatialMethod::BUILD_FLOOR) { argument_names[0] = "floor_id"; argument_names[1] = "rectangles"; }
        for (size_t i = 0; i < args.size(); ++i) { new_name(&names[i], argument_names[i]); args[i].name = &names[i]; args[i].type = entry.arguments[i]; }
        GDExtensionClassMethodInfo method{}; method.name = &name; method.method_userdata = &entry;
        method.call_func = spatial_call; method.ptrcall_func = spatial_ptrcall; method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
        GDExtensionPropertyInfo result_info = output;
        if (entry.method == SpatialMethod::RECT_IDS) {
            // An Array on success, the ordinary spatial error Dictionary on failure.
            constexpr uint32_t nil_is_variant = 1u << 17; // Godot PropertyUsageFlags
            result_info.type = GDEXTENSION_VARIANT_TYPE_NIL;
            result_info.usage |= nil_is_variant;
        }
        method.has_return_value = 1; method.return_value_info = &result_info; method.argument_count = static_cast<uint32_t>(args.size());
        method.arguments_info = args.data(); method.arguments_metadata = metadata.data(); register_method(library, &spatial_class, &method);
        for (auto& arg : names) get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&arg);
        get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&name);
    }
    destruct[GDEXTENSION_VARIANT_TYPE_STRING](&hint); get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&empty);
}
