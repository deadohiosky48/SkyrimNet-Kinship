#include "Decorators.h"

#include "PCH.h"

#include "Kin.h"
#include "Store.h"

#include <algorithm>
#include <filesystem>
#include <format>
#include <fstream>
#include <functional>
#include <map>
#include <mutex>
#include <set>
#include <nlohmann/json.hpp>

#include <REX/W32/KERNEL32.h>

// Mirrors SNKin_Decorators.psc field for field. A prompt reads the same JSON
// whichever side answered, so a change to one is a change to both.
namespace Kinship::Decorators {

    namespace {

        constexpr auto kScript = "SNKin_Native";
        constexpr auto kBridge = "SNKin_Bridge";
        constexpr auto kPlugin = "SkyrimNet Kinship";   // config namespace, without "Plugin_"
        constexpr std::size_t kMaxKids = 8;

        // SkyrimNet's exports, resolved by name. The signatures are the public
        // API's (CppAPI/PublicAPI.h, v5+ for decorators, v3+ for config).
        using GetVersionFn = int (*)();
        using RegisterDecoratorFn = bool (*)(const char*, const char*, std::function<std::string(RE::Actor*)>);
        using GetConfigValueFn = std::string (*)(const char*, const char*, const char*);

        GetConfigValueFn g_getConfig = nullptr;
        bool             g_active = false;

        // ITS OWN COPY of the store, reread when the file's write time moves,
        // like the read API's: asked from SkyrimNet's threads, never the game's.
        std::mutex                      g_lock;
        std::string                     g_path;
        std::filesystem::file_time_type g_stamp{};
        nlohmann::json                  g_root;
        std::vector<std::string>        g_roster;

        // What the log last showed for each actor, so it records a change
        // rather than every render.
        std::mutex                         g_logLock;
        std::map<RE::FormID, std::size_t>  g_lastLogged;

        // References already handed to MarkChildActor this session.
        std::mutex                                 g_markLock;
        std::set<std::pair<std::int32_t, int>>     g_marked;

        std::string Lower(std::string a_text) {
            for (auto& ch : a_text) {
                ch = static_cast<char>(::tolower(static_cast<unsigned char>(ch)));
            }
            return a_text;
        }

        // JsonUtil's typed buckets, keys lowercased - see Store.cpp.
        const nlohmann::json* Find(const char* a_bucket, const std::string& a_key) {
            const auto bucket = g_root.find(a_bucket);
            if (bucket == g_root.end() || !bucket->is_object()) {
                return nullptr;
            }
            const auto it = bucket->find(Lower(a_key));
            return it == bucket->end() ? nullptr : &*it;
        }

        int Int(const std::string& a_key, int a_fallback) {
            const auto* v = Find("int", a_key);
            if (!v) {
                return a_fallback;
            }
            try {
                return v->get<int>();
            } catch (...) {
                return a_fallback;
            }
        }

        float Float(const std::string& a_key, float a_fallback) {
            const auto* v = Find("float", a_key);
            if (!v) {
                return a_fallback;
            }
            try {
                return v->get<float>();
            } catch (...) {
                return a_fallback;
            }
        }

        std::string Str(const std::string& a_key) {
            const auto* v = Find("string", a_key);
            return v && v->is_string() ? v->get<std::string>() : std::string();
        }

        std::size_t ListCount(const std::string& a_key) {
            const auto* v = Find("intList", a_key);
            return v && v->is_array() ? v->size() : 0;
        }

        int ListGet(const std::string& a_key, std::size_t a_at) {
            const auto* v = Find("intList", a_key);
            if (!v || !v->is_array() || a_at >= v->size() || !(*v)[a_at].is_number_integer()) {
                return -1;
            }
            return (*v)[a_at].get<int>();
        }

        // Under g_lock.
        void Refresh() {
            const auto      path = Store::Path();
            std::error_code ec;
            const auto      stamp = std::filesystem::last_write_time(path, ec);
            if (ec) {
                g_root = nlohmann::json::object();
                g_roster.clear();
                g_path.clear();
                return;
            }
            if (path == g_path && stamp == g_stamp) {
                return;
            }
            nlohmann::json root = nlohmann::json::object();
            try {
                std::ifstream in(path);
                in >> root;
            } catch (const std::exception& e) {
                SKSE::log::warn("Decorators: could not read the store: {}", e.what());
                root = nlohmann::json::object();
            }
            g_root = std::move(root);
            g_roster.clear();
            if (const auto* v = Find("stringList", "roster"); v && v->is_array()) {
                for (const auto& n : *v) {
                    g_roster.push_back(n.is_string() ? n.get<std::string>() : std::string());
                }
            }
            g_path = path;
            g_stamp = stamp;
        }

        std::string Child(int a_idx, const char* a_field) {
            return "child." + std::to_string(a_idx) + "." + a_field;
        }

        // SNKin_Bridge.IsDynamicRef: a runtime spawn, 0xFF000000 and up.
        bool IsDynamic(RE::FormID a_id) {
            return (a_id >> 24) == 0xFF;
        }

        // SNKin_Bridge.ChildIndex: StringListFind over the roster, which like
        // every Papyrus string comparison ignores case.
        int ChildIndex(const std::string& a_name) {
            if (a_name.empty()) {
                return -1;
            }
            const auto want = Lower(a_name);
            for (std::size_t i = 0; i < g_roster.size(); ++i) {
                if (Lower(g_roster[i]) == want) {
                    return static_cast<int>(i);
                }
            }
            return -1;
        }

        std::string ParentPath(std::int32_t a_id) {
            return "parent." + std::to_string(a_id) + ".kids";
        }

        bool IsAdopted(int a_idx) {
            return a_idx >= 0 && Int(Child(a_idx, "adopted"), 0) == 1;
        }

        // SNKin_Bridge.ParentKind: 1 by birth, 2 adoptive.
        int ParentKind(int a_idx, bool a_father) {
            if (a_idx < 0) {
                return 1;
            }
            const int k = Int(Child(a_idx, a_father ? "fatherKind" : "motherKind"), 0);
            if (k == 1 || k == 2) {
                return k;
            }
            return IsAdopted(a_idx) ? 2 : 1;
        }

        // SNKin_Bridge.TakenInByAll.
        bool TakenInByAll(int a_idx) {
            const bool hasMother = Int(Child(a_idx, "motherId"), 0) != 0 || !Str(Child(a_idx, "mother")).empty();
            const bool hasFather = Int(Child(a_idx, "fatherId"), 0) != 0 || !Str(Child(a_idx, "father")).empty();
            if (!hasMother && !hasFather) {
                return IsAdopted(a_idx);
            }
            return (!hasMother || ParentKind(a_idx, false) == 2) && (!hasFather || ParentKind(a_idx, true) == 2);
        }

        bool StagesEnabled() {
            if (!g_getConfig) {
                return false;
            }
            const auto v = Lower(g_getConfig(kPlugin, "kinStagesEnabled", "false"));
            return v == "true" || v == "1";
        }

        const char* StageName(int a_stage) {
            switch (a_stage) {
            case 1: return "infant";
            case 2: return "toddler";
            case 3: return "child";
            case 4: return "adolescent";
            default: return a_stage <= 0 ? "newborn" : "adult";
            }
        }

        // SNKin_Decorators.JsonEscape: removes rather than escapes.
        std::string Esc(std::string a_text) {
            std::string out;
            out.reserve(a_text.size());
            for (const char ch : a_text) {
                switch (ch) {
                case '\\': break;
                case '"': out += '\''; break;
                case '\t':
                case '\n':
                case '\r': out += ' '; break;
                default: out += ch;
                }
            }
            return out;
        }

        // Papyrus prints a Float with six decimals.
        std::string Num(float a_value) {
            return std::format("{:.6f}", a_value);
        }

        constexpr auto kUnknown = "{\"known\":0}";

        // Under g_lock.
        std::string ChildPayload(int a_idx) {
            const auto nm = Str(Child(a_idx, "name"));
            if (nm.empty() || Int(Child(a_idx, "hidden"), 0) == 1) {
                return kUnknown;
            }
            const auto mother = Str(Child(a_idx, "mother"));

            std::string sibs;
            int         sibN = 0;
            if (const int grp = Int(Child(a_idx, "birthGroup"), 0); grp != 0) {
                for (int s = 0; s < static_cast<int>(g_roster.size()); ++s) {
                    if (s == a_idx || Int(Child(s, "birthGroup"), 0) != grp || Int(Child(s, "hidden"), 0) == 1) {
                        continue;
                    }
                    const auto sn = Str(Child(s, "name"));
                    if (sn.empty()) {
                        continue;
                    }
                    if (sibN > 0) {
                        sibs += ",";
                    }
                    sibs += "{\"name\":\"" + Esc(sn) + "\",\"gender\":\"" + Esc(Str(Child(s, "gender"))) + "\"}";
                    ++sibN;
                }
            }

            std::string stagePart;
            if (StagesEnabled()) {
                if (const int st = Int(Child(a_idx, "stage"), -1); st >= 0) {
                    stagePart = std::string(",\"stage\":\"") + StageName(st) + "\",\"stageNum\":" + std::to_string(st);
                }
            }
            if (Int(Child(a_idx, "grownUp"), 0) == 1) {
                stagePart += ",\"grownUp\":1";
            }

            return std::string("{\"known\":1,\"role\":\"child\"") +
                   ",\"adopted\":" + (TakenInByAll(a_idx) ? "1" : "0") +
                   ",\"motherKind\":" + std::to_string(ParentKind(a_idx, false)) +
                   ",\"fatherKind\":" + std::to_string(ParentKind(a_idx, true)) +
                   stagePart +
                   ",\"twinCount\":" + std::to_string(sibN) +
                   ",\"twins\":[" + sibs + "]" +
                   ",\"name\":\"" + Esc(nm) + "\"" +
                   ",\"father\":\"" + Esc(Str(Child(a_idx, "father"))) + "\"" +
                   ",\"mother\":\"" + Esc(mother) + "\"" +
                   ",\"motherKnown\":" + (mother.empty() ? "0" : "1") +
                   ",\"gender\":\"" + Esc(Str(Child(a_idx, "gender"))) + "\"" +
                   ",\"race\":\"" + Esc(Str(Child(a_idx, "race"))) + "\"" +
                   ",\"born\":" + Num(Float(Child(a_idx, "born"), 0.0f)) +
                   Kin::ChildFragment(a_idx) + "}";
        }

        // Under g_lock.
        std::string ParentPayload(RE::Actor* a_actor) {
            const auto me = static_cast<std::int32_t>(a_actor->GetFormID());
            const auto path = ParentPath(me);
            const auto n = ListCount(path);
            if (n == 0) {
                return kUnknown;
            }
            const bool  stages = StagesEnabled();
            std::string kids;
            for (std::size_t i = 0; i < std::min(n, kMaxKids); ++i) {
                const int idx = ListGet(path, i);
                if (i > 0) {
                    kids += ",";
                }
                std::string relation = "parent";
                std::string otherName;
                if (Int(Child(idx, "motherId"), 0) == me) {
                    relation = "mother";
                    otherName = Str(Child(idx, "father"));
                } else if (Int(Child(idx, "fatherId"), 0) == me) {
                    relation = "father";
                    otherName = Str(Child(idx, "mother"));
                }
                std::string kidStage;
                if (stages) {
                    if (const int st = Int(Child(idx, "stage"), -1); st >= 0) {
                        kidStage = std::string(",\"stage\":\"") + StageName(st) + "\",\"stageNum\":" + std::to_string(st);
                    }
                }
                int kidAdopted = 0;
                int otherKind = 1;
                if (relation == "mother") {
                    kidAdopted = ParentKind(idx, false) == 2 ? 1 : 0;
                    otherKind = ParentKind(idx, true);
                } else if (relation == "father") {
                    kidAdopted = ParentKind(idx, true) == 2 ? 1 : 0;
                    otherKind = ParentKind(idx, false);
                } else if (IsAdopted(idx)) {
                    kidAdopted = 1;
                }
                kids += "{\"name\":\"" + Esc(Str(Child(idx, "name"))) + "\"" +
                        kidStage +
                        ",\"adopted\":" + std::to_string(kidAdopted) +
                        ",\"otherKind\":" + std::to_string(otherKind) +
                        ",\"relation\":\"" + relation + "\"" +
                        ",\"otherParent\":\"" + Esc(otherName) + "\"" +
                        ",\"gender\":\"" + Esc(Str(Child(idx, "gender"))) + "\"" +
                        ",\"born\":" + Num(Float(Child(idx, "born"), 0.0f)) + "}";
            }
            return "{\"known\":1,\"role\":\"parent\",\"count\":" + std::to_string(n) + ",\"children\":[" + kids + "]" +
                   Kin::ActorFragment(a_actor) + "}";
        }

        // Under g_lock. The child's roster index, by the same three routes
        // GetKinship takes, or -1. SNKin_Bound is not read: it lives in the
        // co-save, out of this side's reach, and the name route finds every
        // reference it would.
        int ChildOf(RE::Actor* a_actor) {
            const auto id = a_actor->GetFormID();
            if (IsDynamic(id)) {
                const char* name = a_actor->GetDisplayFullName();
                return ChildIndex(name ? name : "");
            }
            return Int("ref." + std::to_string(static_cast<std::int32_t>(id)) + ".child", -1);
        }

        class NullCallback : public RE::BSScript::IStackCallbackFunctor {
        public:
            void operator()(RE::BSScript::Variable) override {}
            bool CanSave() const override { return false; }
            void SetObject(const RE::BSTSmartPointer<RE::BSScript::Object>&) override {}
        };

        // SNKin_Bridge.MarkChildActor publishes SNKin_IsPlayerChild and records
        // the reference: writes, so never from a render. Queued to the game
        // thread, once per reference and record a session.
        void QueueMark(RE::Actor* a_actor, int a_idx) {
            const auto ref = static_cast<std::int32_t>(a_actor->GetFormID());
            {
                const std::scoped_lock lock{ g_markLock };
                if (!g_marked.emplace(ref, a_idx).second) {
                    return;
                }
            }
            if (auto* tasks = SKSE::GetTaskInterface()) {
                tasks->AddTask([ref, a_idx]() {
                    auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
                    if (!vm) {
                        return;
                    }
                    auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
                    auto args = RE::MakeFunctionArguments(std::int32_t(ref), std::int32_t(a_idx));
                    vm->DispatchStaticCall(kBridge, "MarkChildActorById", args, callback);
                });
            }
        }

        void Note(RE::Actor* a_actor, const char* a_which, const std::string& a_out) {
            const auto h = std::hash<std::string>{}(a_out);
            {
                const std::scoped_lock lock{ g_logLock };
                auto& last = g_lastLogged[a_actor->GetFormID()];
                if (last == h) {
                    return;
                }
                last = h;
            }
            const char* name = a_actor->GetDisplayFullName();
            SKSE::log::info("{} for {} ({:08X}): {}", a_which, name ? name : "?", a_actor->GetFormID(),
                            a_out.size() > 160 ? a_out.substr(0, 160) + "..." : a_out);
        }

        std::string GetKinship(RE::Actor* a_actor) {
            if (!a_actor || a_actor->IsPlayerRef()) {
                return kUnknown;
            }
            std::string out;
            int         child = -1;
            {
                const std::scoped_lock lock{ g_lock };
                Refresh();
                child = ChildOf(a_actor);
                if (child >= 0) {
                    out = ChildPayload(child);
                } else if (ListCount(ParentPath(static_cast<std::int32_t>(a_actor->GetFormID()))) > 0) {
                    out = ParentPayload(a_actor);
                }
            }
            if (child >= 0 && out != kUnknown) {
                QueueMark(a_actor, child);
            }
            if (out.empty()) {
                const auto wider = Kin::ActorFragment(a_actor);
                out = wider.empty() ? std::string(kUnknown) : "{\"known\":1,\"role\":\"relative\"" + wider + "}";
            }
            Note(a_actor, "get_kinship", out);
            return out;
        }

        std::string IsChild(RE::Actor* a_actor) {
            if (!a_actor) {
                return "0";
            }
            int idx = -1;
            {
                const std::scoped_lock lock{ g_lock };
                Refresh();
                const auto id = static_cast<std::int32_t>(a_actor->GetFormID());
                idx = Int("ref." + std::to_string(id) + ".child", -1);
                if (idx < 0 && IsDynamic(a_actor->GetFormID())) {
                    const char* name = a_actor->GetDisplayFullName();
                    idx = ChildIndex(name ? name : "");
                }
                if (idx < 0 || Int(Child(idx, "hidden"), 0) == 1) {
                    return "0";
                }
            }
            QueueMark(a_actor, idx);
            return "1";
        }

        std::string IsParent(RE::Actor* a_actor) {
            if (!a_actor) {
                return "0";
            }
            const std::scoped_lock lock{ g_lock };
            Refresh();
            return ListCount(ParentPath(static_cast<std::int32_t>(a_actor->GetFormID()))) > 0 ? "1" : "0";
        }

        bool NativeDecoratorsActive(RE::StaticFunctionTag*) {
            return g_active;
        }
    }

    void Register() {
        auto dll = REX::W32::GetModuleHandleA("SkyrimNet");
        if (!dll) {
            dll = REX::W32::LoadLibraryA("SkyrimNet");
        }
        if (!dll) {
            SKSE::log::info("Decorators: SkyrimNet is not loaded; Papyrus registers them.");
            return;
        }
        const auto version = reinterpret_cast<GetVersionFn>(REX::W32::GetProcAddress(dll, "PublicGetVersion"));
        const int  v = version ? version() : 0;
        if (v < 5) {
            SKSE::log::info("Decorators: SkyrimNet API v{} has no decorator registration; Papyrus registers them.", v);
            return;
        }
        const auto reg = reinterpret_cast<RegisterDecoratorFn>(REX::W32::GetProcAddress(dll, "PublicRegisterDecorator"));
        g_getConfig = reinterpret_cast<GetConfigValueFn>(REX::W32::GetProcAddress(dll, "PublicGetPluginConfigValue"));
        if (!reg) {
            SKSE::log::warn("Decorators: PublicRegisterDecorator is missing; Papyrus registers them.");
            return;
        }
        const bool a = reg("get_kinship", "SkyrimNet Kinship: the actor's family with the player's children, as JSON",
                           GetKinship);
        const bool b = reg("kinship_is_child", "SkyrimNet Kinship: \"1\" for one of the player's children", IsChild);
        const bool c = reg("kinship_is_parent", "SkyrimNet Kinship: \"1\" for a parent of one of the player's children",
                           IsParent);
        g_active = a && b && c;
        SKSE::log::info("Decorators: native registration on SkyrimNet API v{}: get_kinship={} kinship_is_child={} "
                        "kinship_is_parent={}",
                        v, a, b, c);
        if (!g_active && (a || b || c)) {
            SKSE::log::warn("Decorators: only some took; Papyrus will try the rest.");
        }
    }

    void OnLoad() {
        {
            const std::scoped_lock lock{ g_markLock };
            g_marked.clear();
        }
        const std::scoped_lock lock{ g_logLock };
        g_lastLogged.clear();
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("NativeDecoratorsActive", kScript, NativeDecoratorsActive, true);
        return true;
    }
}
