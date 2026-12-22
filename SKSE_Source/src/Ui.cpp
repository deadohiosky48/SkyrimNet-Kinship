#include "Ui.h"

#include "PCH.h"

#include "PapyrusBridge.h"
#include "Hotkey.h"
#include "Portraits.h"
#include "UiMain.h"

#include "MagelightUI/MagelightUI_API.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <thread>

#include <objbase.h>

// Ported from Relationships' native/src/MagelightHost.cpp. What carries over:
//
//  - Page calls arrive on Magelight's render thread inside the frame, where
//    SKSE's AddTask can hang the game on VR. They are copied and handed to
//    Magelight's PostGameTask, which runs them on the game thread.
//  - Leaving UI mode does not hide a Magelight view, so UIModeExited for ours
//    hides it, and a question still open is answered "not now".
//  - The page path is absolute, from this DLL's own location, inside
//    Data/Magelight/<modId>/ where Magelight pins the mod's file reads.
namespace Kinship::Ui {

    namespace {

        namespace API = MAGELIGHT_API;

        constexpr auto kModId = "snkinship";
        constexpr auto kBridge = "SNKin_Bridge";
        // 0.30.5, packed MAJOR*10000 + MINOR*100 + PATCH. PostGameTask needs 0.30.1.
        constexpr std::uint32_t kMinHost = 3005;

        const API::MagelightApi4* g_api = nullptr;
        API::ModId                g_mod = 0;
        std::atomic<API::ViewId>  g_view{ 0 };
        std::atomic_bool          g_domReady{ false };

        // The naming question on screen: its roster index, or -1. Game thread only.
        std::int32_t g_asking = -1;

        // The colour scheme, lower case; every message carries it. Chosen in
        // the window's own settings and kept by the DLL in kThemeFile, for
        // every save alike - it is a preference, not part of a playthrough.
        // Game thread.
        std::string g_theme = "hearth";
        // The window's Size setting, 0.7 to 1.6, kept beside the theme. The page
        // multiplies it by the screen's height over 1080.
        double g_scale = 1.0;
        // The children list's order: oldest, newest or name. The page checks it.
        std::string g_sort = "oldest";
        constexpr auto kThemeFile = "Data/SKSE/Plugins/StorageUtilData/SNKin_UI.json";

        void LoadTheme() {
            std::ifstream in(kThemeFile, std::ios::binary);
            if (!in) {
                return;
            }
            const auto j = nlohmann::json::parse(in, nullptr, false);
            if (j.is_object() && j.contains("theme") && j["theme"].is_string() && !j["theme"].get<std::string>().empty()) {
                g_theme = j["theme"].get<std::string>();
            }
            if (j.is_object() && j.contains("scale") && j["scale"].is_number()) {
                g_scale = std::clamp(j["scale"].get<double>(), 0.7, 1.6);
            }
            if (j.is_object() && j.contains("sort") && j["sort"].is_string()) {
                g_sort = j["sort"].get<std::string>();
            }
        }

        void SaveTheme() {
            std::error_code ec;
            std::filesystem::create_directories(std::filesystem::path(kThemeFile).parent_path(), ec);
            std::ofstream out(kThemeFile, std::ios::binary | std::ios::trunc);
            if (!out) {
                SKSE::log::warn("Kinship window: could not save the theme to {}", kThemeFile);
                return;
            }
            out << nlohmann::json{ { "theme", g_theme }, { "scale", g_scale }, { "sort", g_sort } }.dump();
        }

        // The Kinship window is open. Game thread.
        bool g_mainOpen = false;

        class NullCallback : public RE::BSScript::IStackCallbackFunctor {
        public:
            void operator()(RE::BSScript::Variable) override {}
            bool CanSave() const override { return false; }
            void SetObject(const RE::BSTSmartPointer<RE::BSScript::Object>&) override {}
        };

        void ChildNamed(std::int32_t a_index, const std::string& a_name, std::int32_t a_outcome) {
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (!vm) {
                return;
            }
            auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
            auto args = RE::MakeFunctionArguments(std::int32_t(a_index), std::string(a_name), std::int32_t(a_outcome));
            vm->DispatchStaticCall(kBridge, "ChildNamedStatic", args, callback);
        }

        std::string PagePath() {
            // <Data>/SKSE/Plugins/SkyrimNetKinship.dll -> <Data>/Magelight/snkinship/index.html
            wchar_t buffer[MAX_PATH]{};
            const HMODULE self = GetModuleHandleW(L"SkyrimNetKinship.dll");
            if (!self || GetModuleFileNameW(self, buffer, MAX_PATH) == 0) {
                return {};
            }
            const auto data = std::filesystem::path(buffer).parent_path().parent_path().parent_path();
            return (data / "Magelight" / kModId / "index.html").string();
        }

        bool HasFocus() { return g_api && g_mod && g_api->GetUIModeOwner() == g_mod; }

        void Hide() {
            if (!g_api || !g_view) {
                return;
            }
            if (HasFocus()) {
                g_api->ReleaseUIMode(g_mod);
            }
            g_api->ShowView(g_view, false);
        }

        bool Send(nlohmann::json a_message) {
            if (!g_api || !g_view) {
                return false;
            }
            a_message["theme"] = g_theme;
            a_message["scale"] = g_scale;
            a_message["sort"] = g_sort;
            // ASCII only, so nothing in a name can end the script early.
            const auto text = a_message.dump(-1, ' ', true);
            g_api->InteropCall(g_view, "snkinReceive", text.c_str());
            return g_api->IsViewValid(g_view);
        }

        // --- page -> game ----------------------------------------------------

        // window.snkinNamed('{"index":3,"name":"Sigrid"}') or '{"index":3,"skip":true}'.
        void OnNamed(const std::string& a_text) {
            const auto msg = nlohmann::json::parse(a_text, nullptr, false);
            if (msg.is_discarded() || !msg.is_object()) {
                SKSE::log::warn("Naming box: unreadable answer from the page");
                return;
            }
            const auto index = msg.value("index", -1);
            if (index < 0 || index != g_asking) {
                return;  // a stale answer, for a question no longer on screen
            }
            g_asking = -1;
            if (!g_mainOpen) {
                Hide();
            }
            if (msg.value("skip", false)) {
                ChildNamed(index, "", 2);
            } else {
                ChildNamed(index, msg.value("name", std::string{}), 1);
            }
        }

        struct Posted {
            void (*fn)(const std::string&);
            std::string text;
        };

        void RunPosted(void* a_user) {
            std::unique_ptr<Posted> posted{ static_cast<Posted*>(a_user) };
            posted->fn(posted->text);
        }

        // --- the Kinship window ------------------------------------------------

        // {"do":"faces","ids":[...]}: the list's faces. The files are found
        // here on the game thread, cut on a thread of their own, and sent back
        // a dozen at a time; src is "" for someone with no portrait.
        void SendFaces(const nlohmann::json& a_msg) {
            constexpr std::uint32_t kPixels = 128;
            constexpr std::size_t   kBatch = 12;
            std::vector<std::pair<std::int32_t, std::vector<std::filesystem::path>>> wanted;
            if (const auto ids = a_msg.find("ids"); ids != a_msg.end() && ids->is_array()) {
                for (const auto& each : *ids) {
                    if (each.is_number_integer() && wanted.size() < 1000) {
                        const auto id = each.get<std::int32_t>();
                        wanted.emplace_back(id, Portraits::Candidates(static_cast<std::uint32_t>(id)));
                    }
                }
            }
            if (wanted.empty()) {
                return;
            }
            std::thread([wanted = std::move(wanted)]() {
                const auto com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
                try {
                    std::size_t found = 0;
                    auto        items = nlohmann::json::array();
                    for (std::size_t k = 0; k < wanted.size(); ++k) {
                        auto src = Portraits::ThumbnailOf(wanted[k].second, kPixels);
                        found += src.empty() ? 0 : 1;
                        items.push_back({ { "id", wanted[k].first }, { "src", std::move(src) } });
                        if (items.size() < kBatch && k + 1 < wanted.size()) {
                            continue;
                        }
                        auto* posted = new Posted{ [](const std::string& a_items) {
                                                      Send({ { "type", "faces" }, { "items", nlohmann::json::parse(a_items) } });
                                                  },
                                                   items.dump() };
                        if (g_api->PostGameTask(RunPosted, posted) != API::Result::Ok) {
                            delete posted;
                        }
                        items = nlohmann::json::array();
                    }
                    SKSE::log::info("Kinship window: {} of {} children have a SeverActions portrait", found, wanted.size());
                } catch (const std::exception& e) {
                    SKSE::log::warn("Kinship window: the portraits could not be read ({})", e.what());
                }
                if (SUCCEEDED(com)) {
                    CoUninitialize();
                }
            }).detach();
        }

        void SendSnapshot() {
            Send(UiMain::Snapshot());
        }

        void CloseMain() {
            g_mainOpen = false;
            UiMain::ClearTarget();
        }

        // window.snkinRefresh('{}') every second or so while the window is
        // open, '{"force":true}' to reread regardless. A snapshot comes back
        // only when the store has changed: Papyrus writes asynchronously, so a
        // button's effect lands a moment after the click.
        void OnRefresh(const std::string& a_text) {
            if (!g_mainOpen) {
                return;
            }
            const auto msg = nlohmann::json::parse(a_text, nullptr, false);
            const bool force = msg.is_object() && msg.value("force", false);
            if (UiMain::Refresh(force) || force) {
                SendSnapshot();
            }
        }

        // window.snkinAction('{"do":"edit","i":3,...}'): one button. See app.js.
        void OnAction(const std::string& a_text) {
            const auto msg = nlohmann::json::parse(a_text, nullptr, false);
            if (msg.is_discarded() || !msg.is_object()) {
                SKSE::log::warn("Kinship window: unreadable request from the page");
                return;
            }
            if (msg.value("do", std::string{}) == "theme") {
                auto theme = msg.value("theme", std::string{});
                std::ranges::transform(theme, theme.begin(),
                                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
                if (theme.empty()) {
                    return;
                }
                g_theme = theme;
                Send({ { "type", "theme" } });
                SaveTheme();
                return;
            }
            if (msg.value("do", std::string{}) == "scale") {
                const auto scale = msg.value("scale", 1.0);
                g_scale = std::clamp(scale, 0.7, 1.6);
                SaveTheme();
                return;
            }
            if (msg.value("do", std::string{}) == "sort") {
                g_sort = msg.value("sort", std::string{ "oldest" });
                SaveTheme();
                return;
            }
            if (msg.value("do", std::string{}) == "faces") {
                SendFaces(msg);
                return;
            }
            if (msg.value("do", std::string{}) == "portrait") {
                const auto id = msg.value("id", 0);
                Send({ { "type", "portrait" }, { "id", id },
                       { "src", Portraits::DataUrlOf(static_cast<std::uint32_t>(id)) } });
                return;
            }
            UiMain::Run(msg);
        }

        // window.snkinClose('{}'): the window's own close button.
        void OnClose(const std::string&) {
            if (!g_mainOpen) {
                return;
            }
            CloseMain();
            if (g_asking < 0) {
                Hide();
            }
        }

        void OnPageCall(API::ViewId, const char* a_argument, void* a_user) {
            // RENDER THREAD, inside the frame. Copy, post, return.
            auto* posted = new Posted{ reinterpret_cast<void (*)(const std::string&)>(a_user),
                                       a_argument ? a_argument : "" };
            if (g_api->PostGameTask(RunPosted, posted) != API::Result::Ok) {
                delete posted;
                SKSE::log::warn("Magelight refused to post a page event to the game thread; it was dropped");
            }
        }

        // --- host events (game thread) ---------------------------------------

        void OnEvent(const API::EventData* a_event, void*) {
            if (!a_event) {
                return;
            }
            switch (a_event->type) {
            case API::Event::UIModeExited:
                if (a_event->view == g_view && g_view) {
                    g_api->ShowView(g_view, false);
                    CloseMain();
                    // Escape, a load or a fault closed it without an answer:
                    // not a decline. The child keeps waiting for a name.
                    if (g_asking >= 0) {
                        const auto index = g_asking;
                        g_asking = -1;
                        ChildNamed(index, "", 0);
                    }
                }
                break;
            case API::Event::ViewLoadFailed:
                SKSE::log::error("Magelight UI could not load Kinship's page: {}", a_event->detail ? a_event->detail : "");
                break;
            case API::Event::RenderDead:
                SKSE::log::error("Magelight UI turned itself off after a render fault: no Kinship page this session");
                break;
            default:
                break;
            }
        }

        void OnDomReady(API::ViewId) {
            // Inside the frame: a flag and a log line, nothing that posts.
            g_domReady = true;
            SKSE::log::info("Kinship page loaded (Magelight/{}/index.html)", kModId);
        }

        void OnLog(int a_level, const char* a_message, void*) {
            const auto* text = a_message ? a_message : "";
            if (a_level >= 2) {
                SKSE::log::error("Magelight: {}", text);
            } else if (a_level == 1) {
                SKSE::log::warn("Magelight: {}", text);
            } else {
                SKSE::log::info("Magelight: {}", text);
            }
        }

        bool Listen(const char* a_name, void (*a_fn)(const std::string&)) {
            const auto r = g_api->RegisterJSListenerEx(g_view, a_name, OnPageCall, reinterpret_cast<void*>(a_fn));
            if (r != API::Result::Ok) {
                SKSE::log::error("Magelight UI refused listener {} (result {})", a_name, static_cast<int>(r));
            }
            return r == API::Result::Ok;
        }

        // Created at kDataLoaded when the renderer is up, else on first use:
        // CreateViewEx answers NotReady before the renderer exists.
        bool EnsureView() {
            if (g_view) {
                return true;
            }
            if (!g_api || !g_mod) {
                return false;
            }
            const auto page = PagePath();
            if (page.empty()) {
                SKSE::log::error("Could not work out where Kinship's page is for Magelight UI");
                return false;
            }
            API::ViewDesc view{};
            view.size = sizeof(view);
            view.name = "kinship";
            view.htmlPath = page.c_str();
            view.anchor = API::Anchor::TopLeft;
            view.fullscreen = true;
            view.clickThrough = false;
            view.startVisible = false;
            view.layer = API::Layer::Panel;
            view.uiScale = 0.0f;
            view.onDomReady = OnDomReady;
            API::ViewId id = 0;
            const auto r = g_api->CreateViewEx(g_mod, &view, &id);
            if (r == API::Result::NotReady) {
                return false;
            }
            if (r != API::Result::Ok || !id) {
                SKSE::log::error("Magelight UI refused Kinship's view (result {}): {}", static_cast<int>(r),
                                 g_api->GetLastErrorMessage(g_mod));
                return false;
            }
            g_view = id;
            Listen("snkinNamed", OnNamed);
            Listen("snkinRefresh", OnRefresh);
            Listen("snkinAction", OnAction);
            Listen("snkinClose", OnClose);
            return true;
        }

        // --- the names file ----------------------------------------------------

        constexpr auto kNamesFile = "Data/SKSE/Plugins/StorageUtilData/SNKin_Names.json";

        std::string Lower(std::string a_text) {
            std::ranges::transform(a_text, a_text.begin(),
                                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            return a_text;
        }

        // The file's race keys, in the order they are browsed.
        constexpr std::pair<std::string_view, std::string_view> kRaces[] = {
            { "nord", "Nord" },         { "imperial", "Imperial" }, { "redguard", "Redguard" },
            { "breton", "Breton" },     { "darkelf", "Dark Elf" },  { "highelf", "High Elf" },
            { "woodelf", "Wood Elf" },  { "orc", "Orc" },           { "argonian", "Argonian" },
            { "khajiit", "Khajiit" },
        };

        std::string RaceLabel(const std::string& a_key) {
            for (const auto& [key, label] : kRaces) {
                if (key == a_key) {
                    return std::string(label);
                }
            }
            auto label = a_key;  // a list the player added
            if (!label.empty()) {
                label[0] = static_cast<char>(std::toupper(static_cast<unsigned char>(label[0])));
            }
            return label;
        }

        // The names on offer, held while the question stands so that each keeps
        // the casing it was checked with.
        std::vector<RE::BSFixedString> g_offered;

        // [{"race":"Nord","parent":true,"names":[...]}, ...]: the parents' races,
        // then the others, then "<race>.<sex>" lists the player added, then the
        // file's "male"/"female" list, which belongs to no race.
        nlohmann::json NameGroups(const std::vector<std::string>& a_taken, const std::string& a_motherRace,
                                  const std::string& a_fatherRace, bool a_female) {
            auto groups = nlohmann::json::array();
            g_offered.clear();
            std::ifstream in(kNamesFile, std::ios::binary);
            const auto file = in ? nlohmann::json::parse(in, nullptr, false) : nlohmann::json{};
            if (!file.is_object() || !file.contains("stringList") || !file["stringList"].is_object()) {
                SKSE::log::warn("Naming box: {} is missing or unreadable, so there are no names to suggest", kNamesFile);
                return groups;
            }
            const std::string sex = a_female ? "female" : "male";
            // JsonUtil's keys are not case sensitive, so neither are these.
            std::map<std::string, const nlohmann::json*> lists;
            for (const auto& [key, value] : file["stringList"].items()) {
                if (value.is_array()) {
                    lists[Lower(key)] = &value;
                }
            }

            const auto mother = Lower(a_motherRace);
            const auto father = Lower(a_fatherRace);
            std::vector<std::string> order{ mother, father };
            for (const auto& race : kRaces) {
                order.emplace_back(race.first);
            }
            for (const auto& list : lists) {
                if (list.first.ends_with("." + sex)) {
                    order.push_back(list.first.substr(0, list.first.size() - sex.size() - 1));
                }
            }

            std::set<std::string> seen;  // names, lower case: taken, or already offered
            for (const auto& name : a_taken) {
                seen.insert(Lower(name));
            }
            const auto add = [&](const std::string& a_key, const std::string& a_label, bool a_parent) {
                const auto it = lists.find(a_key);
                if (it == lists.end()) {
                    return;
                }
                auto names = nlohmann::json::array();
                for (const auto& entry : *it->second) {
                    if (!entry.is_string()) {
                        continue;
                    }
                    const auto name = entry.get<std::string>();
                    if (name.empty() || !seen.insert(Lower(name)).second) {
                        continue;
                    }
                    // THE GAME KEEPS ONE COPY OF A WORD, WHATEVER ITS CASE. When
                    // something loaded "sayID" first, a child named "Sayid" is
                    // "sayID" everywhere the game shows it. Not offered.
                    RE::BSFixedString held(name);
                    if (name != held.c_str()) {
                        SKSE::log::info("Naming box: left out {}, which this game would show as {}", name, held.c_str());
                        continue;
                    }
                    g_offered.push_back(std::move(held));
                    names.push_back(name);
                }
                if (!names.empty()) {
                    groups.push_back({ { "race", a_label }, { "parent", a_parent }, { "names", std::move(names) } });
                }
            };
            std::set<std::string> done;
            for (const auto& race : order) {
                if (!race.empty() && done.insert(race).second) {
                    add(race + "." + sex, RaceLabel(race), race == mother || race == father);
                }
            }
            add(sex, "Other names", false);
            return groups;
        }

        bool AskChildNameNative(RE::StaticFunctionTag*, std::int32_t a_index, RE::BSFixedString a_word,
                                RE::BSFixedString a_mother, std::vector<std::string> a_taken,
                                RE::BSFixedString a_motherRace, RE::BSFixedString a_fatherRace, std::int32_t a_sex) {
            return AskChildName(a_index, a_word.c_str(), a_mother.c_str(), a_taken, a_motherRace.c_str(),
                                a_fatherRace.c_str(), a_sex);
        }

        bool OpenKinshipUINative(RE::StaticFunctionTag*) { return OpenKinship(); }

        // Papyrus at every bootstrap: kinWindowHotkey (a virtual key, from
        // SkyrimNet's hotkey widget) and kinWindowHotkeyModifier (an option's
        // name). The settings watcher in Hotkey.cpp follows later changes.
        bool SetWindowHotkeyNative(RE::StaticFunctionTag*, std::int32_t a_virtualKey, RE::BSFixedString a_modifier) {
            return Hotkey::Bind(a_virtualKey, a_modifier.c_str());
        }
    }

    void Init() {
        LoadTheme();
        g_api = API::RequestApi4();
        if (!g_api) {
            SKSE::log::warn("Magelight UI is not installed: Kinship's naming box falls back to Fertility Mode's");
            return;
        }
        if (g_api->hostVersionNumber < kMinHost) {
            SKSE::log::warn("Magelight UI {} is older than Kinship needs (0.30.5)", g_api->hostVersion);
            g_api = nullptr;
            return;
        }
        API::ModDesc mod{};
        mod.size = sizeof(mod);
        mod.modId = kModId;
        mod.displayName = "SkyrimNet Kinship";
        mod.modVersion = 0;
        mod.minHostVersion = kMinHost;
        mod.callbackThread = API::CallbackThread::GameThread;
        mod.onEvent = OnEvent;
        mod.onLog = OnLog;
        mod.user = nullptr;
        mod.sessionName = nullptr;  // our own storage jar
        if (const auto r = g_api->RegisterMod(&mod, &g_mod); r != API::Result::Ok) {
            SKSE::log::error("Magelight UI refused to register Kinship (result {})", static_cast<int>(r));
            g_api = nullptr;
            g_mod = 0;
            return;
        }
        SKSE::log::info("Magelight UI {}: Kinship registered", g_api->hostVersion);
        EnsureView();
    }

    bool AskChildName(std::int32_t a_index, const std::string& a_word, const std::string& a_mother,
                      const std::vector<std::string>& a_taken, const std::string& a_motherRace,
                      const std::string& a_fatherRace, std::int32_t a_sex) {
        if (!EnsureView() || !g_domReady) {
            return false;
        }
        // NEVER STEAL FOCUS: another mod's page holding UI mode means not now.
        if (g_api->GetUIModeOwner() != 0 && !HasFocus()) {
            return false;
        }
        g_asking = a_index;
        nlohmann::json msg{
            { "type", "name" },
            { "index", a_index },
            { "word", a_word },
            { "mother", a_mother },
            { "groups", NameGroups(a_taken, a_motherRace, a_fatherRace, a_sex == 1) },
        };
        if (!Send(msg)) {
            g_asking = -1;
            return false;
        }
        g_api->ShowView(g_view, true);
        if (const auto r = g_api->RequestUIMode(g_view, API::kUIModeFlagPause); r != API::Result::Ok) {
            SKSE::log::warn("Magelight UI would not give the naming box input (result {}): {}", static_cast<int>(r),
                            g_api->GetLastErrorMessage(g_mod));
            g_api->ShowView(g_view, false);
            g_asking = -1;
            return false;
        }
        SKSE::log::info("Naming box open for {}'s {} (record {})", a_mother, a_word, a_index + 1);
        return true;
    }

    bool OpenKinship() {
        if (g_mainOpen) {
            return true;  // every quest instance answers the key; one window
        }
        if (!EnsureView() || !g_domReady) {
            return false;
        }
        // NEVER STEAL FOCUS: another mod's page holding UI mode means not now.
        if (g_api->GetUIModeOwner() != 0 && !HasFocus()) {
            return false;
        }
        UiMain::CaptureTarget();
        UiMain::Refresh(true);
        auto snapshot = UiMain::Snapshot();
        snapshot["open"] = true;
        if (!Send(snapshot)) {
            UiMain::ClearTarget();
            return false;
        }
        g_mainOpen = true;
        g_api->ShowView(g_view, true);
        if (!HasFocus()) {
            if (const auto r = g_api->RequestUIMode(g_view, API::kUIModeFlagPause); r != API::Result::Ok) {
                SKSE::log::warn("Magelight UI would not give the Kinship window input (result {}): {}",
                                static_cast<int>(r), g_api->GetLastErrorMessage(g_mod));
                g_api->ShowView(g_view, false);
                CloseMain();
                return false;
            }
        }
        SKSE::log::info("Kinship window open");
        return true;
    }

    void RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("AskChildNameUI", "SNKin_Native", AskChildNameNative);
        a_vm->RegisterFunction("SetWindowHotkey", "SNKin_Native", SetWindowHotkeyNative);
        a_vm->RegisterFunction("OpenKinshipUI", "SNKin_Native", OpenKinshipUINative);
        SKSE::log::info("Registered SNKin_Native.AskChildNameUI, SetWindowHotkey, OpenKinshipUI");
    }
}
