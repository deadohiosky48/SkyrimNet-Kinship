#include "UiMain.h"

#include "PCH.h"

#include "Kin.h"
#include "PapyrusBridge.h"
#include "Store.h"

#include <filesystem>

namespace Kinship::UiMain {

    namespace {

        // OUR OWN COPY OF THE STORE. Store's shared lists belong to the F1
        // panel, which rereads them on the render thread; this runs on the
        // game thread. Same reason Api.cpp keeps its own.
        struct Cache {
            std::vector<Store::Child> children;
            std::vector<Store::Child> forgotten;
            std::vector<Store::Person> people;
            int schema = 0;
            std::string error;
            bool loaded = false;
            std::string path;
            std::filesystem::file_time_type stamp{};
        };
        Cache g_cache;

        RE::FormID g_target = 0;   // the crosshair actor at open, 0 for nobody

        const Store::Child* ChildAt(int a_index) {
            for (const auto& c : g_cache.children) {
                if (c.index == a_index) {
                    return &c;
                }
            }
            return nullptr;
        }

        std::int32_t IdForName(const std::string& a_name) {
            if (a_name.empty()) {
                return 0;
            }
            for (const auto& p : g_cache.people) {
                if (_stricmp(p.name.c_str(), a_name.c_str()) == 0) {
                    return p.id;
                }
            }
            return 0;
        }

        float Now() {
            auto* cal = RE::Calendar::GetSingleton();
            return cal ? cal->GetCurrentGameTime() : 0.0f;
        }

        nlohmann::json Parent(std::int32_t a_id, const std::string& a_name, int a_kind) {
            // A parent recorded by name only (older records) still preselects
            // the right person in the page's dropdown: resolve it here.
            const auto id = a_id != 0 ? a_id : IdForName(a_name);
            return { { "id", id }, { "name", a_name }, { "kind", a_kind == 2 ? 2 : 1 } };
        }

        // The plugins' own answer for an empty parent slot (1.12.1): Mila
        // Valentia is Carlotta's daughter in Skyrim.esm. Only for a child with
        // a body and only while the slot is empty.
        nlohmann::json GameParent(const Store::Child& a_child, int a_sex) {
            if (!a_child.hasBody || a_child.refId == 0) {
                return nullptr;
            }
            auto* kid = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(a_child.refId));
            auto* parent = Kin::GameParentOf(kid, a_sex);
            if (!parent || parent == RE::PlayerCharacter::GetSingleton()) {
                return nullptr;
            }
            return { { "id", static_cast<std::int32_t>(parent->GetFormID()) }, { "name", parent->GetDisplayFullName() } };
        }

        nlohmann::json ChildJson(const Store::Child& c, float a_now) {
            nlohmann::json candidates = nlohmann::json::array();
            for (std::size_t i = 0; i < c.candidateIds.size(); ++i) {
                candidates.push_back({ { "id", c.candidateIds[i] },
                                       { "name", i < c.candidateNames.size() ? c.candidateNames[i] : std::string{} } });
            }
            nlohmann::json j{
                { "i", c.index },
                { "name", c.name },
                { "gender", c.gender },
                { "mother", Parent(c.motherId, c.motherName, c.motherKind) },
                { "father", Parent(c.fatherId, c.fatherName, c.fatherKind) },
                { "born", c.born },
                { "stage", c.stage },
                { "hasBody", c.hasBody },
                { "departed", c.departed },
                { "owned", c.owned },
                { "needsName", c.needsName },
                { "takenIn", c.TakenInByAll() },
                { "manual", c.manual },
                { "source", c.source },
                { "home", c.home },
                { "refId", c.refId },
                { "candidates", candidates },
                { "needsMother", c.NeedsMother() },
                { "future", a_now > 0.0f && c.born > a_now + 0.01f },
            };
            if (c.motherId == 0 && c.motherName.empty()) {
                j["gameMother"] = GameParent(c, 1);
            }
            if (c.fatherId == 0 && c.fatherName.empty()) {
                j["gameFather"] = GameParent(c, 0);
            }
            return j;
        }

        // What the crosshair actor is to the family, now.
        nlohmann::json TargetJson() {
            if (!g_target) {
                return nullptr;
            }
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(g_target);
            if (!actor || actor == RE::PlayerCharacter::GetSingleton()) {
                return nullptr;
            }
            const auto id = static_cast<std::int32_t>(g_target);
            const std::string name = actor->GetDisplayFullName();
            nlohmann::json t{ { "id", id }, { "name", name }, { "isChild", actor->IsChild() } };
            if (auto* base = actor->GetActorBase()) {
                t["sex"] = base->IsFemale() ? 1 : 0;
            }
            for (const auto& c : g_cache.children) {
                if (c.refId == id) {
                    t["kind"] = "child";
                    t["index"] = c.index;
                    return t;
                }
            }
            for (const auto& c : g_cache.forgotten) {
                if (c.refId == id) {
                    t["kind"] = "forgotten";
                    t["index"] = c.index;
                    return t;
                }
            }
            if (actor->IsChild()) {
                // Taking them in is refused for a name already on the roster:
                // the roster is keyed by name. Say so before the click.
                t["kind"] = "stranger";
                for (const auto& c : g_cache.children) {
                    if (c.name == name) {
                        t["nameTaken"] = c.index;
                    }
                }
                return t;
            }
            t["kind"] = "person";
            nlohmann::json kids = nlohmann::json::array();
            for (const auto& c : g_cache.children) {
                if (c.motherId == id || c.fatherId == id) {
                    kids.push_back(c.index);
                }
            }
            t["children"] = kids;
            return t;
        }

        int Int(const nlohmann::json& a_j, const char* a_key, int a_default = -1) {
            const auto it = a_j.find(a_key);
            return it != a_j.end() && it->is_number_integer() ? it->get<int>() : a_default;
        }

        std::string Str(const nlohmann::json& a_j, const char* a_key) {
            const auto it = a_j.find(a_key);
            return it != a_j.end() && it->is_string() ? it->get<std::string>() : std::string{};
        }

        // The F1 panel's Save, field for field: only what changed is sent, the
        // parents in one dispatch, the stage only on a real change (sending it
        // back restarts the stage clock), and the rename LAST because every
        // other call finds the child by name.
        void Edit(const nlohmann::json& a_r) {
            const auto* c = ChildAt(Int(a_r, "i"));
            if (!c) {
                return;
            }
            const auto curMother = c->motherId != 0 ? c->motherId : IdForName(c->motherName);
            const auto curFather = c->fatherId != 0 ? c->fatherId : IdForName(c->fatherName);
            const auto mother = a_r.contains("motherId") ? Int(a_r, "motherId", 0) : curMother;
            const auto father = a_r.contains("fatherId") ? Int(a_r, "fatherId", 0) : curFather;
            const auto motherKind = Int(a_r, "motherKind", c->motherKind) == 2 ? 2 : 1;
            const auto fatherKind = Int(a_r, "fatherKind", c->fatherKind) == 2 ? 2 : 1;
            const bool motherChanged = mother != c->motherId;
            const bool fatherChanged = father != c->fatherId;
            if (motherChanged || fatherChanged || motherKind != c->motherKind || fatherKind != c->fatherKind) {
                PapyrusBridge::EditParentsAt(c->index, mother, father, motherKind, fatherKind, motherChanged,
                                             fatherChanged);
            }
            const auto stage = Int(a_r, "stage", c->stage);
            if (stage >= 0 && stage <= 5 && stage != c->stage) {
                PapyrusBridge::SetChildStage(c->name, stage);
            }
            const auto name = Str(a_r, "name");
            if (!name.empty() && name != c->name) {
                PapyrusBridge::RenameChild(c->name, name);
            }
        }
    }

    void CaptureTarget() {
        g_target = 0;
        // Picking stops once a menu is up, so what this holds while the window
        // is open is whoever the player was looking at when they opened it.
        if (auto* pick = RE::CrosshairPickData::GetSingleton()) {
            if (auto handle = pick->GetActiveTarget(); handle) {
                if (auto ref = handle.get()) {
                    if (auto* actor = ref->As<RE::Actor>()) {
                        g_target = actor->GetFormID();
                    }
                }
            }
        }
    }

    void ClearTarget() { g_target = 0; }

    bool Refresh(bool a_force) {
        const auto path = Store::Path();
        std::error_code ec;
        const auto stamp = std::filesystem::last_write_time(path, ec);
        if (!a_force && g_cache.loaded && path == g_cache.path && !ec && stamp == g_cache.stamp) {
            return false;
        }
        g_cache.path = path;
        g_cache.stamp = ec ? std::filesystem::file_time_type{} : stamp;
        g_cache.loaded = Store::Parse(path, g_cache.children, g_cache.people, g_cache.schema, g_cache.error,
                                      &g_cache.forgotten);
        return true;
    }

    nlohmann::json Snapshot() {
        const auto now = Now();
        nlohmann::json children = nlohmann::json::array();
        for (const auto& c : g_cache.children) {
            children.push_back(ChildJson(c, now));
        }
        nlohmann::json forgotten = nlohmann::json::array();
        for (const auto& c : g_cache.forgotten) {
            forgotten.push_back({ { "i", c.index }, { "name", c.name }, { "refId", c.refId } });
        }
        nlohmann::json people = nlohmann::json::array();
        for (const auto& p : g_cache.people) {
            people.push_back({ { "id", p.id }, { "name", p.name }, { "sex", p.sex } });
        }
        const auto* plugin = SKSE::PluginDeclaration::GetSingleton();
        return {
            { "type", "snapshot" },
            { "version", plugin ? plugin->GetVersion().string(".") : std::string{} },
            { "loaded", g_cache.loaded },
            { "error", g_cache.loaded ? std::string{} : g_cache.error },
            { "writable", PapyrusBridge::IsAvailable() },
            { "now", now },
            { "children", children },
            { "forgotten", forgotten },
            { "people", people },
            { "target", TargetJson() },
        };
    }

    void Run(const nlohmann::json& a_r) {
        const auto what = Str(a_r, "do");
        const auto* c = ChildAt(Int(a_r, "i"));
        SKSE::log::info("Kinship window: {}{}", what, c ? " for " + c->name : std::string{});

        if (what == "edit") {
            Edit(a_r);
        } else if (what == "resolve" && c) {
            // A shortlisted mother chosen.
            PapyrusBridge::SetParentById(c->name, Int(a_r, "id", 0), 0);
        } else if (what == "summon" && c) {
            PapyrusBridge::SummonChild(c->name);
        } else if (what == "sendHome" && c) {
            PapyrusBridge::SendChildHome(c->name);
        } else if (what == "setHomeHere" && c) {
            PapyrusBridge::SetHomeHere(c->name);
        } else if (what == "giveBody" && c) {
            PapyrusBridge::SpawnChildBody(c->name);
        } else if (what == "forget" && c) {
            PapyrusBridge::ForgetChildAt(c->index);
        } else if (what == "restore") {
            PapyrusBridge::RestoreChildAt(Int(a_r, "i"));
        } else if (what == "adopt") {
            const auto stage = Int(a_r, "stage", -1);
            PapyrusBridge::AdoptChildAs(Int(a_r, "id", 0), stage >= 2 && stage <= 5 ? stage : -1,
                                        Int(a_r, "kind", 2) == 1 ? 1 : 2);
        } else if (what == "add") {
            const auto name = Str(a_r, "name");
            if (!name.empty()) {
                PapyrusBridge::AddChild(name, Int(a_r, "childId", 0), Int(a_r, "motherId", 0),
                                        Int(a_r, "fatherId", 0));
            }
        } else if (what == "sendAllHome") {
            PapyrusBridge::SendAllChildrenHome();
        } else if (what == "forgetFuture") {
            PapyrusBridge::ForgetFutureChildren();
        } else if (what == "repair") {
            PapyrusBridge::RepairRecords();
        } else if (what == "resetAll") {
            PapyrusBridge::ResetAllRecords();
        } else {
            SKSE::log::warn("Kinship window: unknown or incomplete request '{}'", what);
        }
    }
}
