// Drift.h outside the game. No build target: compile it by hand with the
// nlohmann headers on the include path, e.g.
//   cl /std:c++latest /EHsc /utf-8 /I<vcpkg include> /Isrc tests/drift_test.cpp
#include "../src/Drift.h"

#include <cstdio>

using namespace Kinship::Drift;

static int g_bad = 0;
#define CHECK(x) ((x) ? void() : (void)(++g_bad, std::printf("FAIL line %d: %s\n", __LINE__, #x)))

static std::string S(Id a_id) { return std::to_string(static_cast<std::int32_t>(a_id)); }
static std::int32_t I(Id a_id) { return static_cast<std::int32_t>(a_id); }

struct Fake {
    std::map<Id, std::string>          actors;
    std::map<Id, std::string>          plugins;  // id >> 12 for light, id >> 24 for full
    World Make() const {
        World w;
        w.plugins = 0x40;
        w.light = 0x40;
        w.isActor = [this](Id i) { return actors.contains(i); };
        w.isNamed = [this](Id i, const std::string& n) { return actors.contains(i) && Lower(actors.at(i)) == Lower(n); };
        w.pluginOf = [this](Id i) { const auto it = plugins.find(Light(i) ? i >> 12 : i >> 24); return it == plugins.end() ? std::string() : it->second; };
        w.fromPlugin = [this](const std::string& p, Id local) -> Id {
            for (const auto& [slot, name] : plugins) {
                if (Lower(name) == Lower(p)) return slot > 0xFF ? slot << 12 | local : slot << 24 | local;
            }
            return 0;
        };
        return w;
    }
};

static json Store(int a_children) {
    json r{ { "int", json::object() }, { "string", json::object() }, { "intList", json::object() }, { "stringList", json::object() }, { "float", { { "seedat", 163.1332244873047 } } } };
    r["stringList"]["roster"] = json::array();
    for (int i = 0; i < a_children; ++i) r["stringList"]["roster"].push_back("x");
    return r;
}
static void Mother(json& r, int i, Id id, const char* name) {
    const auto c = "child." + std::to_string(i) + ".";
    r["int"][c + "motherid"] = I(id);
    r["string"][c + "mother"] = name;
    r["string"][c + "name"] = "Kid" + std::to_string(i);
    r["intList"]["parent." + S(id) + ".kids"].push_back(i);
}
static void Person(json& r, Id id, const char* name, const char* plugin = nullptr) {
    r["intList"]["people.ids"].push_back(I(id));
    r["string"]["person." + S(id) + ".name"] = name;
    r["int"]["person." + S(id) + ".sex"] = 1;
    if (plugin) {
        r["string"]["person." + S(id) + ".plugin"] = plugin;
        r["int"]["person." + S(id) + ".local"] = Local(id);
    }
}
static Report Run(json& r, const World& w) { return Repairer(r, w).Run(); }

int main() {
    {  // By plugin, by name, and merged with a list under the right id. Second run: nothing.
        Fake f{ { { 0xFE014007, "Astra" }, { 0xFE009814, "Bryn" }, { 0x1232484A, "Cora" } }, { { 0xFE014, "astra.esp" }, { 0xFE009, "bryn.esp" }, { 0x12, "cora.esp" } } };
        auto r = Store(5);
        Mother(r, 0, 0xFE016007, "Astra");
        Mother(r, 1, 0xFE004814, "Bryn");
        Mother(r, 2, 0xFE001814, "Bryn");
        Mother(r, 3, 0x1332484A, "Cora");
        Mother(r, 4, 0xFE014007, "Astra");
        Person(r, 0xFE016007, "Astra", "astra.esp");
        Person(r, 0x1332484A, "Cora");
        r["int"]["pkey.cora.3295306"] = I(0x1532484A);
        r["string"]["actor." + S(0x1332484A) + ".father"] = "P";
        r["int"]["met." + S(0xFE016007)] = 1;
        const auto w = f.Make();
        const auto rep = Run(r, w);
        CHECK(rep.changed && rep.lost.empty());
        CHECK(r["int"]["child.0.motherid"] == I(0xFE014007));
        CHECK(r["int"]["child.1.motherid"] == I(0xFE009814));
        CHECK(r["int"]["child.2.motherid"] == I(0xFE009814));
        CHECK(r["int"]["child.3.motherid"] == I(0x1232484A));
        CHECK(r["intList"]["parent." + S(0xFE014007) + ".kids"].size() == 2);
        CHECK(r["intList"]["parent." + S(0xFE009814) + ".kids"] == json({ 2, 1 }) || r["intList"]["parent." + S(0xFE009814) + ".kids"] == json({ 1, 2 }));
        CHECK(!r["intList"].contains("parent." + S(0xFE016007) + ".kids"));
        CHECK(r["intList"]["people.ids"] == json({ I(0xFE014007), I(0x1232484A) }));
        CHECK(r["string"]["person." + S(0x1232484A) + ".name"] == "Cora");
        CHECK(r["string"]["person." + S(0x1232484A) + ".plugin"] == "cora.esp");
        CHECK(!r["string"].contains("person." + S(0x1332484A) + ".name"));
        CHECK(r["int"]["pkey.cora.3295306"] == I(0x1232484A));
        CHECK(r["string"]["actor." + S(0x1232484A) + ".father"] == "P");
        CHECK(r["int"]["met." + S(0xFE014007)] == 1);
        CHECK(r["string"]["src." + S(0xFE009814) + ".plugin"] == "bryn.esp");
        CHECK(r["float"]["seedat"] == 163.1332244873047);
        const auto before = r;
        const auto again = Run(r, w);
        CHECK(!again.changed && again.moves.empty());
        for (const auto* b : { "int", "string", "intList", "stringList" }) CHECK(r[b] == before[b]);
    }
    {  // Two people swap ids: each keeps their own children and record.
        Fake f{ { { 0x11000800, "Astra" }, { 0x12000800, "Bryn" } }, { { 0x11, "a.esp" }, { 0x12, "b.esp" } } };
        auto r = Store(2);
        Mother(r, 0, 0x12000800, "Astra");
        Mother(r, 1, 0x11000800, "Bryn");
        Person(r, 0x12000800, "Astra");
        Person(r, 0x11000800, "Bryn");
        Run(r, f.Make());
        CHECK(r["int"]["child.0.motherid"] == I(0x11000800) && r["int"]["child.1.motherid"] == I(0x12000800));
        CHECK(r["intList"]["parent." + S(0x11000800) + ".kids"] == json::array({ 0 }));
        CHECK(r["intList"]["parent." + S(0x12000800) + ".kids"] == json::array({ 1 }));
        CHECK(r["string"]["person." + S(0x11000800) + ".name"] == "Astra" && r["string"]["person." + S(0x12000800) + ".name"] == "Bryn");
    }
    {  // Namesakes: another local id is another person. Two matches, or none: left alone.
        Fake f{ { { 0x0F285C20, "Bryn" }, { 0xFE009814, "Bryn" }, { 0x11000801, "Dota" }, { 0x12000801, "Dota" }, { 0x10000900, "Someone" } }, {} };
        auto r = Store(4);
        Mother(r, 0, 0xFE004814, "Bryn");
        Mother(r, 1, 0x0E285C20, "Bryn");
        Mother(r, 2, 0x13000801, "Dota");
        Mother(r, 3, 0x10000900, "Gone");
        const auto rep = Run(r, f.Make());
        CHECK(r["int"]["child.0.motherid"] == I(0xFE009814) && r["int"]["child.1.motherid"] == I(0x0F285C20));
        CHECK(r["int"]["child.2.motherid"] == I(0x13000801) && r["int"]["child.3.motherid"] == I(0x10000900));
        CHECK(rep.lost.size() == 2);
    }
    {  // A mod taken out and put back.
        Fake f{ { { 0x11000800, "Astra" } }, { { 0x11, "a.esp" } } };
        auto r = Store(1);
        Mother(r, 0, 0x11000800, "Astra");
        Run(r, f.Make());
        const auto kept = r;
        Fake none{ {}, { { 0x11, "other.esp" } } };
        const auto rep = Run(r, none.Make());
        CHECK(!rep.changed && r == kept && rep.lost.size() == 1);
        Fake back{ { { 0x14000800, "Astra Renamed" } }, { { 0x14, "a.esp" } } };
        Run(r, back.Make());
        CHECK(r["int"]["child.0.motherid"] == I(0x14000800));
    }
    {  // Children: by name, by record number, and never two on one actor. Spawned and Skyrim ids stay.
        Fake f{ { { 0xFE00AAE2, "Kid0" }, { 0xFE00A9B4, "Other Name" }, { 0xFE00A111, "Kid2" } }, { { 0xFE00A, "kids.esp" } } };
        auto r = Store(6);
        const Id refs[] = { 0xFE00BAE2, 0xFE00C9B4, 0xFE00B111, 0xFE00C111, 0xFF001234, 0xFFFFFFFF };
        for (int i = 0; i < 6; ++i) {
            r["string"]["child." + std::to_string(i) + ".name"] = i == 3 ? "Kid2" : "Kid" + std::to_string(i);
            r["int"]["child." + std::to_string(i) + ".refid"] = I(refs[i]);
            r["int"]["ref." + S(refs[i]) + ".child"] = i;
        }
        auto w = f.Make();
        CHECK(Repairer(r, w).Unconfirmed().size() == 4);
        w.proven[1] = 0xFE00A9B4;
        Run(r, w);
        CHECK(r["int"]["child.0.refid"] == I(0xFE00AAE2) && r["int"]["ref." + S(0xFE00AAE2) + ".child"] == 0);
        CHECK(!r["int"].contains("ref." + S(0xFE00BAE2) + ".child"));
        CHECK(r["int"]["child.1.refid"] == I(0xFE00A9B4));
        CHECK(r["int"]["child.2.refid"] == I(0xFE00B111) && r["int"]["child.3.refid"] == I(0xFE00C111));
        CHECK(r["int"]["child.4.refid"] == I(0xFF001234) && r["int"]["child.5.refid"] == -1);
    }
    {  // A tie's shortlist, by the names beside it; a hidden child joins no list.
        Fake f{ { { 0x11000800, "Astra" } }, { { 0x11, "a.esp" } } };
        auto r = Store(1);
        r["string"]["child.0.mother"] = "Astra";
        r["int"]["child.0.motherid"] = I(0x12000800);
        r["int"]["child.0.hidden"] = 1;
        r["intList"]["child.0.candidates"] = { I(0x12000800), 0x1B136 };
        r["stringList"]["child.0.candidatenames"] = { "Astra", "Vanilla" };
        Run(r, f.Make());
        CHECK(r["intList"]["child.0.candidates"] == json({ 0x11000800, 0x1B136 }));
        CHECK(!r["intList"].contains("parent." + S(0x11000800) + ".kids"));
    }
    std::printf(g_bad ? "%d failed\n" : "all passed\n", g_bad);
    return g_bad != 0;
}
