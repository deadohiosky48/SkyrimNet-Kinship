#pragma once

#include <algorithm>
#include <cctype>
#include <charconv>
#include <cstdint>
#include <functional>
#include <map>
#include <nlohmann/json.hpp>
#include <optional>
#include <set>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

// PUTS MOVED FORM IDS RIGHT IN THE STORE (1.13.2).
//
// An id holds its plugin's place in the load order, so adding, removing or
// sorting mods moves it, and the store is a file the game does not correct. The
// script used to do this, and asked only whether ANYTHING was at the old id.
// With enough light plugins something usually is - a mother's old id was a piece
// of armour - so she passed as healthy. And it never looked at the children.
//
// The question here is whether the recorded PERSON is there. When not, they
// are looked for: by the plugin and local id kept with them, by the record
// number the game holds on a child, then by name at the same local id in every
// loaded plugin. Exactly one answer, or the record is left alone.
//
// No game calls: everything about the game comes through World, so it can be
// run outside it (tests/drift_test.cpp).
namespace Kinship::Drift {

    using Id = std::uint32_t;
    using json = nlohmann::json;

    constexpr bool Light(Id a_id) { return a_id >> 24 == 0xFE; }
    constexpr Id   Local(Id a_id) { return Light(a_id) ? a_id & 0xFFF : a_id & 0xFFFFFF; }

    // Skyrim.esm is always first, and a 0xFF id belongs to no plugin.
    constexpr bool CanMove(Id a_id) { return a_id >> 24 != 0 && a_id >> 24 != 0xFF; }

    // The same local id in every loaded plugin.
    inline std::vector<Id> Places(Id a_id, std::uint32_t a_plugins, std::uint32_t a_light) {
        std::vector<Id> out;
        if (!CanMove(a_id)) {
            return out;
        }
        const Id local = Local(a_id);
        for (Id i = 1; i < a_plugins && i < 0xFE; ++i) {
            out.push_back(i << 24 | local);
        }
        for (Id i = 0; local <= 0xFFF && i < a_light && i < 0x1000; ++i) {
            out.push_back(0xFE000000 | i << 12 | local);
        }
        return out;
    }

    inline std::string Lower(std::string a_text) {
        for (auto& c : a_text) {
            c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        }
        return a_text;
    }

    struct World {
        std::uint32_t plugins = 0;
        std::uint32_t light = 0;
        std::function<bool(Id)>                           isActor;
        std::function<bool(Id, const std::string&)>       isNamed;     // an actor, of that name
        std::function<Id(const std::string&, Id)>         fromPlugin;  // 0 when the plugin is not loaded
        std::function<std::string(Id)>                    pluginOf;    // "" when none
        std::map<int, Id>                                 proven;      // child index -> the actor the game says is them
    };

    struct Move {
        std::string what;
        std::string name;
        Id          was = 0;
        Id          now = 0;
    };

    struct Report {
        bool                                changed = false;
        std::vector<Move>                   moves;
        std::set<std::pair<Id, std::string>> lost;  // not found in this load order, left as they are
    };

    class Repairer {
    public:
        Repairer(json& a_root, const World& a_world) : _root(a_root), _w(a_world) {}

        // Children whose recorded reference cannot be confirmed by name. The
        // script looks at the actors in their possible places for the record
        // number Kinship leaves on a child.
        std::vector<std::pair<int, Id>> Unconfirmed() {
            std::vector<std::pair<int, Id>> out;
            for (int i = 0; i < ChildCount(); ++i) {
                const Id ref = Int(Child(i, "refid"));
                if (CanMove(ref) && !_w.isNamed(ref, Str(Child(i, "name")))) {
                    out.emplace_back(i, ref);
                }
            }
            return out;
        }

        Report Run() {
            Children();
            Kids();
            People();
            PersonKeys();
            Lists();
            ByIdAlone();
            return std::move(_out);
        }

    private:
        struct Found {
            Id   id = 0;
            bool sure = false;
        };

        // --- the store: flat lowercase keys in typed buckets ---
        json& Bucket(const char* a_name) {
            auto& b = _root[a_name];
            if (!b.is_object()) {
                b = json::object();
            }
            return b;
        }
        Id Int(const std::string& a_key) {
            const auto& b = Bucket("int");
            const auto  it = b.find(a_key);
            return it != b.end() && it->is_number() ? static_cast<Id>(it->get<std::int64_t>()) : 0;
        }
        std::string Str(const std::string& a_key) {
            const auto& b = Bucket("string");
            const auto  it = b.find(a_key);
            return it != b.end() && it->is_string() ? it->get<std::string>() : std::string();
        }
        void Set(const char* a_bucket, const std::string& a_key, json a_value) {
            auto&      b = Bucket(a_bucket);
            const auto it = b.find(a_key);
            if (it == b.end() || *it != a_value) {
                b[a_key] = std::move(a_value);
                _out.changed = true;
            }
        }
        void Erase(const char* a_bucket, const std::string& a_key) {
            if (Bucket(a_bucket).erase(a_key)) {
                _out.changed = true;
            }
        }
        // Papyrus ints are signed, in values and in keys.
        static std::int32_t Signed(Id a_id) { return static_cast<std::int32_t>(a_id); }
        static std::string  Key(const char* a_kind, Id a_id, const char* a_field) {
            return std::string(a_kind) + "." + std::to_string(Signed(a_id)) + "." + a_field;
        }
        static std::string Child(int a_index, const char* a_field) {
            return "child." + std::to_string(a_index) + "." + a_field;
        }
        // "ref.-123.child" -> the id; nothing for any other shape.
        static std::optional<Id> IdIn(const std::string& a_key, const std::string& a_prefix, const std::string& a_suffix) {
            if (a_key.size() <= a_prefix.size() + a_suffix.size() || a_key.rfind(a_prefix, 0) != 0 ||
                a_key.compare(a_key.size() - a_suffix.size(), a_suffix.size(), a_suffix) != 0) {
                return std::nullopt;
            }
            const char*  from = a_key.data() + a_prefix.size();
            const char*  to = a_key.data() + a_key.size() - a_suffix.size();
            std::int32_t id = 0;
            const auto   res = std::from_chars(from, to, id);
            return res.ec == std::errc() && res.ptr == to ? std::optional<Id>(static_cast<Id>(id)) : std::nullopt;
        }
        int ChildCount() {
            const auto& b = Bucket("stringList");
            const auto  it = b.find("roster");
            return it != b.end() && it->is_array() ? static_cast<int>(it->size()) : 0;
        }

        // --- who an id means ---
        static bool Same(const std::string& a_one, const std::string& a_other) { return Lower(a_one) == Lower(a_other); }

        // The plugin and local id kept for this id. Only when they were kept for
        // this NAME: once ids have moved, two people can have had the same one.
        std::pair<std::string, Id> Source(Id a_id, const std::string& a_name) {
            if (Same(Str(Key("person", a_id, "name")), a_name)) {
                auto plugin = Str(Key("person", a_id, "plugin"));
                if (!plugin.empty()) {
                    return { std::move(plugin), Int(Key("person", a_id, "local")) };
                }
            }
            if (Same(Str(Key("src", a_id, "name")), a_name)) {
                return { Str(Key("src", a_id, "plugin")), Int(Key("src", a_id, "local")) };
            }
            return {};
        }

        Found Find(Id a_id, const std::string& a_name) {
            if (!CanMove(a_id) || a_name.empty()) {
                return { a_id, false };
            }
            const auto cacheKey = std::make_pair(a_id, Lower(a_name));
            if (const auto it = _found.find(cacheKey); it != _found.end()) {
                return it->second;
            }
            const auto found = Search(a_id, a_name);
            if (!found.sure) {
                _out.lost.emplace(a_id, a_name);
            }
            return _found[cacheKey] = found;
        }

        Found Search(Id a_id, const std::string& a_name) {
            const auto [plugin, local] = Source(a_id, a_name);
            if (!plugin.empty() && local) {
                // Believed even under another name: people are renamed.
                const Id at = _w.fromPlugin(plugin, local);
                if (at && _w.isActor(at)) {
                    return { at, true };
                }
            }
            if (_w.isNamed(a_id, a_name)) {
                return { a_id, true };
            }
            Id only = 0;
            for (const Id place : Places(a_id, _w.plugins, _w.light)) {
                if (place != a_id && _w.isNamed(place, a_name)) {
                    if (only) {
                        return { a_id, false };
                    }
                    only = place;
                }
            }
            return only ? Found{ only, true } : Found{ a_id, false };
        }

        void Moved(const std::string& a_what, const std::string& a_name, Id a_was, Id a_now) {
            _out.moves.push_back({ a_what, a_name, a_was, a_now });
            _nowAt[a_was].insert(a_now);
            if (Same(Str(Key("src", a_was, "name")), a_name)) {
                _spent.insert(a_was);
            }
        }

        // Kept while they are known to be there, so next time it is a lookup.
        void KeepSource(Id a_id, const std::string& a_name) { _keep[a_id] = a_name; }

        // --- the records ---
        void Children() {
            const int n = ChildCount();
            _mother.resize(n);
            _father.resize(n);
            std::vector<std::pair<Id, Id>> refs(n);
            std::vector<bool>              sure(n);
            for (int i = 0; i < n; ++i) {
                _mother[i] = Parent(i, "motherid", "mother");
                _father[i] = Parent(i, "fatherid", "father");

                const Id   was = Int(Child(i, "refid"));
                const auto name = Str(Child(i, "name"));
                Id         now = was;
                if (CanMove(was)) {
                    const auto it = _w.proven.find(i);
                    const auto found = it != _w.proven.end() ? Found{ it->second, true } : Find(was, name);
                    now = found.id;
                    sure[i] = found.sure;
                }
                refs[i] = { was, now };
            }

            // ONE ACTOR, ONE CHILD. Anyone sent to an actor another record
            // also ends up at goes back; repeated, since that frees or takes another.
            for (bool again = true; again;) {
                again = false;
                std::map<Id, int> claims;
                for (const auto& [was, now] : refs) {
                    ++claims[now];
                }
                for (int i = 0; i < n; ++i) {
                    if (refs[i].first != refs[i].second && claims[refs[i].second] > 1) {
                        _out.lost.emplace(refs[i].first, Str(Child(i, "name")));
                        refs[i].second = refs[i].first;
                        sure[i] = false;
                        again = true;
                    }
                }
            }

            // Every old key goes before any new one is written: one child's new
            // id can be another's old one.
            for (int i = 0; i < n; ++i) {
                const auto [was, now] = refs[i];
                const auto key = Key("ref", was, "child");
                if (was != now && Bucket("int").contains(key) && Int(key) == static_cast<Id>(i)) {
                    Erase("int", key);
                }
            }
            for (int i = 0; i < n; ++i) {
                const auto [was, now] = refs[i];
                const auto name = Str(Child(i, "name"));
                if (was != now) {
                    Set("int", Child(i, "refid"), Signed(now));
                    Set("int", Key("ref", now, "child"), i);
                    Moved("child", name, was, now);
                }
                if (sure[i]) {
                    KeepSource(now, name);
                }
            }
        }

        std::pair<Id, Id> Parent(int a_index, const char* a_idField, const char* a_nameField) {
            const Id   was = Int(Child(a_index, a_idField));
            const auto name = Str(Child(a_index, a_nameField));
            const auto found = Find(was, name);
            if (found.sure) {
                KeepSource(found.id, name);
            }
            if (found.id != was) {
                Set("int", Child(a_index, a_idField), Signed(found.id));
                Moved(std::string(a_nameField) + " of " + Str(Child(a_index, "name")), name, was, found.id);
            }
            return { was, found.id };
        }

        // parent.<id>.kids: each child follows their own parent, because one old
        // id can have stood for two different people.
        void Kids() {
            std::map<Id, std::vector<int>> was, now;
            for (const auto& [key, list] : Bucket("intList").items()) {
                const auto id = IdIn(key, "parent.", ".kids");
                if (!id || !list.is_array()) {
                    continue;
                }
                auto& kids = was[*id];
                for (const auto& v : list) {
                    if (v.is_number_integer()) {
                        kids.push_back(v.get<int>());
                    }
                }
            }
            const auto add = [&](Id a_id, int a_kid) {
                auto& kids = now[a_id];
                if (std::find(kids.begin(), kids.end(), a_kid) == kids.end()) {
                    kids.push_back(a_kid);
                }
            };
            for (const auto& [id, kids] : was) {
                for (const int kid : kids) {
                    const bool known = kid >= 0 && kid < static_cast<int>(_mother.size());
                    if (known && _mother[kid].first == id) {
                        add(_mother[kid].second, kid);
                    } else if (known && _father[kid].first == id) {
                        add(_father[kid].second, kid);
                    } else {
                        add(Find(id, Str(Key("person", id, "name"))).id, kid);
                    }
                }
            }
            for (int i = 0; i < static_cast<int>(_mother.size()); ++i) {
                if (Int(Child(i, "hidden")) == 1) {
                    continue;  // a forgotten child is in no list
                }
                for (const auto& [from, to] : { _mother[i], _father[i] }) {
                    if (from != to) {
                        add(to, i);
                    }
                }
            }
            for (const auto& [id, kids] : was) {
                if (!kids.empty() && !now.contains(id)) {
                    Erase("intList", Key("parent", id, "kids"));
                }
            }
            for (const auto& [id, kids] : now) {
                const auto it = was.find(id);
                if (it == was.end() || std::set<int>(it->second.begin(), it->second.end()) != std::set<int>(kids.begin(), kids.end())) {
                    Set("intList", Key("parent", id, "kids"), kids);
                }
            }
        }

        // people.ids and person.<id>.*
        void People() {
            auto&      lists = Bucket("intList");
            const auto it = lists.find("people.ids");
            if (it == lists.end() || !it->is_array()) {
                return;
            }
            struct Person {
                Id          was = 0;
                Id          now = 0;
                std::string name;
                json        sex;
                std::string plugin;
                Id          local = 0;
            };
            std::vector<Person> people;
            std::set<Id>        staying;
            for (const auto& v : *it) {
                if (!v.is_number_integer()) {
                    continue;
                }
                Person p;
                p.was = static_cast<Id>(v.get<std::int64_t>());
                p.name = Str(Key("person", p.was, "name"));
                const auto found = Find(p.was, p.name);
                p.now = found.id;
                if (found.sure) {
                    KeepSource(p.now, p.name);
                }
                if (p.now == p.was) {
                    staying.insert(p.was);
                }
                people.push_back(std::move(p));
            }
            // Someone who could not be found still holds the id this one is at
            // now. Their record is all there is of them, so it stays.
            for (bool again = true; again;) {
                again = false;
                for (auto& p : people) {
                    if (p.now != p.was && staying.contains(p.now) && !Same(Str(Key("person", p.now, "name")), p.name) &&
                        !_w.isNamed(p.now, Str(Key("person", p.now, "name")))) {
                        _out.lost.emplace(p.was, p.name);
                        p.now = p.was;
                        staying.insert(p.was);
                        again = true;
                    }
                }
            }
            for (auto& p : people) {
                if (p.now == p.was) {
                    continue;
                }
                const auto key = [&](const char* a_field) { return Key("person", p.was, a_field); };
                const auto sex = Bucket("int").find(key("sex"));
                p.sex = sex != Bucket("int").end() ? *sex : json(-1);
                p.plugin = Str(key("plugin"));
                p.local = Int(key("local"));
            }
            for (const auto& p : people) {
                if (p.now != p.was) {
                    Erase("string", Key("person", p.was, "name"));
                    Erase("string", Key("person", p.was, "plugin"));
                    Erase("int", Key("person", p.was, "sex"));
                    Erase("int", Key("person", p.was, "local"));
                }
            }
            json         ids = json::array();
            std::set<Id> listed;
            for (const auto& p : people) {
                if (p.now != p.was) {
                    if (Str(Key("person", p.now, "name")).empty()) {
                        Set("string", Key("person", p.now, "name"), p.name);
                        Set("int", Key("person", p.now, "sex"), p.sex);
                        if (!p.plugin.empty()) {
                            Set("string", Key("person", p.now, "plugin"), p.plugin);
                            Set("int", Key("person", p.now, "local"), p.local);
                        }
                    }
                    Moved("person", p.name, p.was, p.now);
                }
                if (listed.insert(p.now).second) {
                    ids.push_back(Signed(p.now));
                }
            }
            if (ids.size() != people.size() || ids != *it) {
                Set("intList", "people.ids", std::move(ids));
            }
        }

        // pkey.<name>.<local>[.l], how AppendPerson knows someone it has met.
        void PersonKeys() {
            std::vector<std::pair<std::string, Id>> moved;
            for (const auto& [key, value] : Bucket("int").items()) {
                if (key.rfind("pkey.", 0) != 0 || !value.is_number()) {
                    continue;
                }
                auto name = key.substr(5);
                if (name.ends_with(".l")) {
                    name.resize(name.size() - 2);
                }
                const auto dot = name.rfind('.');
                if (dot == std::string::npos) {
                    continue;
                }
                name.resize(dot);
                const Id was = static_cast<Id>(value.get<std::int64_t>());
                const Id now = Find(was, name).id;
                if (now != was) {
                    moved.emplace_back(key, now);
                }
            }
            for (const auto& [key, now] : moved) {
                Set("int", key, Signed(now));
            }
        }

        // Ids in lists: a tie's possible mothers, and a grown child's earlier bodies.
        void Lists() {
            const auto names = [&](const std::string& a_key) {
                const auto& b = Bucket("stringList");
                const auto  it = b.find(a_key);
                return it != b.end() && it->is_array() ? *it : json::array();
            };
            std::vector<std::pair<std::string, json>> moved;
            for (const auto& [key, list] : Bucket("intList").items()) {
                if (!list.is_array()) {
                    continue;
                }
                const bool tie = key.ends_with(".candidates");
                const bool bodies = key.ends_with(".priorrefs");
                if (!tie && !bodies) {
                    continue;
                }
                const auto  who = tie ? names(key.substr(0, key.size() - 1) + "names") : json::array();
                const auto  child = bodies ? Str(key.substr(0, key.size() - 9) + "name") : std::string();
                json        now = list;
                for (std::size_t i = 0; i < now.size(); ++i) {
                    const auto name = bodies ? child : who.size() == now.size() && who[i].is_string() ? who[i].get<std::string>() : "";
                    if (now[i].is_number_integer()) {
                        now[i] = Signed(Find(static_cast<Id>(now[i].get<std::int64_t>()), name).id);
                    }
                }
                if (now != list) {
                    moved.emplace_back(key, std::move(now));
                }
            }
            for (auto& [key, now] : moved) {
                Set("intList", key, std::move(now));
            }
        }

        // Keys that carry an id and no name follow whoever was there, if that
        // was one person. Then the sources, last, so no lookup above sees
        // a half-moved store.
        void ByIdAlone() {
            for (const auto& [bucket, prefix, suffix] :
                 { std::tuple{ "int", "met.", "" }, std::tuple{ "string", "actor.", ".father" } }) {
                std::map<Id, json> carried;
                for (const auto& [key, value] : Bucket(bucket).items()) {
                    const auto id = IdIn(key, prefix, suffix);
                    const auto it = id ? _nowAt.find(*id) : _nowAt.end();
                    if (it != _nowAt.end() && it->second.size() == 1) {
                        carried[*id] = value;
                    }
                }
                const auto name = [&](Id a_id) { return prefix + std::to_string(Signed(a_id)) + suffix; };
                for (const auto& [id, value] : carried) {
                    Erase(bucket, name(id));
                }
                for (const auto& [id, value] : carried) {
                    const Id to = *_nowAt[id].begin();
                    if (!Bucket(bucket).contains(name(to))) {
                        Set(bucket, name(to), value);
                    }
                }
            }
            for (const Id id : _spent) {
                Erase("string", Key("src", id, "name"));
                Erase("string", Key("src", id, "plugin"));
                Erase("int", Key("src", id, "local"));
            }
            for (const auto& [id, name] : _keep) {
                const auto plugin = CanMove(id) ? _w.pluginOf(id) : std::string();
                if (plugin.empty()) {
                    continue;
                }
                const bool person = Same(Str(Key("person", id, "name")), name);
                const char* kind = person ? "person" : "src";
                if (!Same(Str(Key(kind, id, "plugin")), plugin)) {
                    Set("string", Key(kind, id, "plugin"), plugin);
                }
                Set("int", Key(kind, id, "local"), Signed(Local(id)));
                if (!person && !Same(Str(Key("src", id, "name")), name)) {
                    Set("string", Key("src", id, "name"), name);
                }
            }
        }

        json&                                       _root;
        const World&                                _w;
        Report                                      _out;
        std::map<std::pair<Id, std::string>, Found> _found;
        std::vector<std::pair<Id, Id>>              _mother, _father;  // was, now
        std::map<Id, std::set<Id>>                  _nowAt;
        std::map<Id, std::string>                   _keep;
        std::set<Id>                                _spent;
    };
}
