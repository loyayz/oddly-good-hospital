// Wall/door topology is independent of bodies and furniture. Boost owns the
// complete connected-component traversal; this adapter preserves start order
// and publishes one label plane instead of materializing open floor regions.
namespace room_component_backend {
constexpr int SIDE = 96, CELLS = SIDE * SIDE;
using Point = public_region_backend::Point;
Point point(const V& value) {
    if (type(&value.raw) == GDEXTENSION_VARIANT_TYPE_VECTOR2I) {
        int32_t xy[2]{};
        to_type[GDEXTENSION_VARIANT_TYPE_VECTOR2I](xy, const_cast<Raw*>(&value.raw));
        return {xy[0], xy[1]};
    }
    return public_region_backend::point(value);
}
bool inside(Point p) { return p.x >= 0 && p.x < SIDE && p.y >= 0 && p.y < SIDE; }
struct Region { int count = 0, low_x = SIDE, low_y = SIDE, high_x = -1, high_y = -1; bool closed = false; };
}

V solve_room_components(const V& raw) {
    using namespace room_component_backend;
    D input(raw);
    A plots(input.get("plots")), walls(input.get("wall_edges")), doors(input.get("doors")), starts(input.get("starts"));
    std::array<bool, 9> land{};
    for (int64_t i = 0; i < plots.size(); ++i) {
        Point p = point(plots.at(i));
        if (p.x < 0 || p.x > 2 || p.y < 0 || p.y > 2) throw std::runtime_error("房间地块超出真实院区");
        land[p.y * 3 + p.x] = true;
    }
    std::array<bool, CELLS> owned{}, leaks{};
    std::array<bool, (SIDE + 1) * SIDE> horizontal{}, vertical{};
    auto mark = [&](const std::string& axis, int line, int low, int high) {
        if ((axis != "x" && axis != "y") || line < 0 || line > SIDE || low < 0 || high > SIDE || low > high)
            throw std::runtime_error("房间墙边超出真实院区");
        for (int along = low; along < high; ++along) (axis == "x" ? horizontal : vertical)[line * SIDE + along] = true;
    };
    for (int64_t i = 0; i < walls.size(); ++i) {
        D edge(walls.at(i));
        mark(edge.get("axis").text(), public_region_backend::integer(edge.get("line")),
            public_region_backend::integer(edge.get("low")), public_region_backend::integer(edge.get("high")));
    }
    for (int64_t i = 0; i < doors.size(); ++i) {
        D door(doors.at(i)); Point p = point(door.get("cell")); std::string axis = door.get("axis").text();
        int low = axis == "x" ? p.x : p.y;
        mark(axis, axis == "x" ? p.y : p.x, low, low + public_region_backend::integer(door.get("span")));
    }
    for (int y = 0; y < SIDE; ++y) for (int x = 0; x < SIDE; ++x) owned[y * SIDE + x] = land[(y / 32) * 3 + x / 32];
    auto is_owned = [&](Point p) { return room_component_backend::inside(p) && owned[p.y * SIDE + p.x]; };
    using Graph = boost::adjacency_list<boost::vecS, boost::vecS, boost::undirectedS>;
    Graph graph(CELLS);
    for (int y = 0; y < SIDE; ++y) for (int x = 0; x < SIDE; ++x) {
        int id = y * SIDE + x;
        if (!owned[id]) continue;
        if (!horizontal[y * SIDE + x] && !is_owned({x, y - 1})) leaks[id] = true;
        if (!vertical[x * SIDE + y] && !is_owned({x - 1, y})) leaks[id] = true;
        if (!horizontal[(y + 1) * SIDE + x]) {
            if (is_owned({x, y + 1})) boost::add_edge(id, id + SIDE, graph); else leaks[id] = true;
        }
        if (!vertical[(x + 1) * SIDE + y]) {
            if (is_owned({x + 1, y})) boost::add_edge(id, id + 1, graph); else leaks[id] = true;
        }
    }
    std::vector<int> labels(CELLS);
    int count = boost::connected_components(graph, labels.data());
    std::vector<bool> closed(count, true);
    for (int id = 0; id < CELLS; ++id) if (owned[id] && leaks[id]) closed[labels[id]] = false;
    std::vector<int> selected(count, -1);
    std::vector<Region> regions;
    for (int64_t i = 0; i < starts.size(); ++i) {
        Point p = point(starts.at(i));
        if (!is_owned(p)) continue;
        int label = labels[p.y * SIDE + p.x];
        if (selected[label] < 0) {
            selected[label] = static_cast<int>(regions.size()); Region region; region.closed = closed[label]; regions.push_back(region);
        }
    }
    EntryInt64s output(CELLS); int64_t* cells = output.mutable_data();
    for (int id = 0; id < CELLS; ++id) {
        int region = owned[id] ? selected[labels[id]] : -1;
        cells[id] = region;
        if (region < 0) continue;
        Region& record = regions[region]; int x = id % SIDE, y = id / SIDE;
        ++record.count; record.low_x = std::min(record.low_x, x); record.high_x = std::max(record.high_x, x);
        record.low_y = std::min(record.low_y, y); record.high_y = std::max(record.high_y, y);
    }
    A records;
    for (size_t i = 0; i < regions.size(); ++i) {
        const Region& region = regions[i]; D record; A origin, size;
        origin.append(V::number(region.low_x)); origin.append(V::number(region.low_y));
        size.append(V::number(region.high_x - region.low_x + 1)); size.append(V::number(region.high_y - region.low_y + 1));
        GDExtensionBool is_closed = region.closed;
        record.set("id", V::number(static_cast<int64_t>(i))); record.set("count", V::number(region.count));
        record.set("origin", origin.value()); record.set("size", size.value()); record.set("closed", V::typed(GDEXTENSION_VARIANT_TYPE_BOOL, &is_closed));
        record.set("doors", A().value()); records.append(record.value());
    }
    D result; result.set("labels", output.value()); result.set("components", records.value()); return result.value();
}
