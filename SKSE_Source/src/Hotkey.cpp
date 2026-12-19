#include "Hotkey.h"

#include "PCH.h"

#include "Ui.h"

#include <array>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>
#include <thread>

// MapVirtualKeyW, GetAsyncKeyState and the VK_ constants. After PCH.h on
// purpose: Windows.h macros would rewrite CommonLib's declarations otherwise.
#include <Windows.h>

namespace Kinship::Hotkey {

    namespace {

        // What the input sink checks, as ONE atomic so it never sees a new key
        // with the old modifier: the DirectInput scan code (0, unbound) and the
        // virtual key of the modifier to hold (0, none).
        struct Bound {
            std::uint32_t scan = 0;
            std::uint32_t modifier = 0;
        };
        std::atomic<Bound> g_bound{};

        // One opening per press: two key-down events in one frame (a repeat,
        // a second device) must not queue two.
        std::atomic_bool g_queued{ false };

        // The last request, so the watcher and Papyrus handing over the same
        // settings at startup bind and log once.
        std::mutex g_lock;
        std::optional<std::pair<std::int32_t, std::int32_t>> g_requested;

        struct Modifier {
            std::int32_t vk;
            std::string_view name;
        };
        // kinWindowHotkeyModifier's options (manifest.yaml). One side of the
        // keyboard each: GetAsyncKeyState tells the sides apart.
        constexpr std::array kModifiers{
            Modifier{ 0, "None" },
            Modifier{ VK_LSHIFT, "Left Shift" },
            Modifier{ VK_RSHIFT, "Right Shift" },
            Modifier{ VK_LCONTROL, "Left Ctrl" },
            Modifier{ VK_RCONTROL, "Right Ctrl" },
            Modifier{ VK_LMENU, "Left Alt" },
            Modifier{ VK_RMENU, "Right Alt" },
        };

        bool SameIgnoringCase(std::string_view a, std::string_view b) {
            if (a.size() != b.size()) {
                return false;
            }
            for (std::size_t i = 0; i < a.size(); ++i) {
                if (std::tolower(static_cast<unsigned char>(a[i])) != std::tolower(static_cast<unsigned char>(b[i]))) {
                    return false;
                }
            }
            return true;
        }

        // Windows virtual key -> the DirectInput scan code input events carry.
        // From Relationships' Hotkey.cpp, where each special case was found in
        // play: Pause and Num Lock disagree between the two systems, and the
        // navigation keys lose their E0 prefix on some systems and land on the
        // numpad (Home came back as Numpad 7).
        std::optional<std::uint32_t> ToScanCode(std::uint32_t a_vk) {
            switch (a_vk) {
            case VK_PAUSE: return 0xC5u;
            case VK_NUMLOCK: return 0x45u;
            case VK_HOME: return 0xC7u;
            case VK_END: return 0xCFu;
            case VK_PRIOR: return 0xC9u;
            case VK_NEXT: return 0xD1u;
            case VK_INSERT: return 0xD2u;
            case VK_DELETE: return 0xD3u;
            case VK_UP: return 0xC8u;
            case VK_DOWN: return 0xD0u;
            case VK_LEFT: return 0xCBu;
            case VK_RIGHT: return 0xCDu;
            case VK_DIVIDE: return 0xB5u;
            case VK_RCONTROL: return 0x9Du;
            case VK_RMENU: return 0xB8u;
            case VK_LWIN: return 0xDBu;
            case VK_RWIN: return 0xDCu;
            case VK_APPS: return 0xDDu;
            default: break;
            }
            const auto sc = MapVirtualKeyW(a_vk, MAPVK_VK_TO_VSC_EX);
            const auto prefix = sc & 0xFF00u;
            const auto code = sc & 0xFFu;
            if (sc == 0 || code == 0 || code >= 0x80u) {
                return std::nullopt;
            }
            if (prefix == 0) {
                return code;
            }
            if (prefix == 0xE000u) {
                return code | 0x80u;  // DirectInput's extended keys: Home, E0 47, is 0xC7
            }
            return std::nullopt;
        }

        // Never over another menu, the console, or before a save is loaded.
        bool Blocked() {
            auto* ui = RE::UI::GetSingleton();
            auto* player = RE::PlayerCharacter::GetSingleton();
            return !ui || !player || !player->Is3DLoaded() || ui->GameIsPaused() ||
                   ui->IsMenuOpen(RE::Console::MENU_NAME);
        }

        class Sink : public RE::BSTEventSink<RE::InputEvent*> {
        public:
            static Sink* Get() {
                static Sink sink;
                return &sink;
            }

            RE::BSEventNotifyControl ProcessEvent(RE::InputEvent* const* a_event,
                                                  RE::BSTEventSource<RE::InputEvent*>*) override {
                const auto bound = g_bound.load();
                if (!a_event || bound.scan == 0) {
                    return RE::BSEventNotifyControl::kContinue;
                }
                for (auto* e = *a_event; e; e = e->next) {
                    auto* button = e->AsButtonEvent();
                    if (!button || button->GetDevice() != RE::INPUT_DEVICE::kKeyboard || !button->IsDown() ||
                        button->GetIDCode() != bound.scan) {
                        continue;
                    }
                    if (bound.modifier != 0 && (GetAsyncKeyState(static_cast<int>(bound.modifier)) & 0x8000) == 0) {
                        continue;
                    }
                    if (g_queued.exchange(true)) {
                        continue;
                    }
                    SKSE::GetTaskInterface()->AddTask([]() {
                        g_queued = false;
                        if (Blocked()) {
                            return;
                        }
                        if (!Ui::OpenKinship()) {
                            SKSE::log::warn("Kinship hotkey: the window could not open (see the lines above)");
                        }
                    });
                }
                return RE::BSEventNotifyControl::kContinue;
            }
        };

        // --- the settings watcher ---------------------------------------------

        constexpr auto kSettings = "Data/SKSE/Plugins/SkyrimNet/config/plugins/SkyrimNet Kinship/settings.yaml";

        // settings.yaml is flat `key: value` lines, as SkyrimNet writes them.
        std::optional<std::string> ValueOf(const std::string& a_text, std::string_view a_key) {
            std::istringstream in(a_text);
            std::string line;
            while (std::getline(in, line)) {
                if (line.rfind(a_key, 0) != 0 || line.size() <= a_key.size() || line[a_key.size()] != ':') {
                    continue;
                }
                auto v = line.substr(a_key.size() + 1);
                const auto hash = v.find(" #");
                if (hash != std::string::npos) {
                    v.resize(hash);
                }
                const auto first = v.find_first_not_of(" \t\r");
                const auto last = v.find_last_not_of(" \t\r");
                v = first == std::string::npos ? std::string{} : v.substr(first, last - first + 1);
                if (v.size() >= 2 && (v.front() == '"' || v.front() == '\'') && v.back() == v.front()) {
                    v = v.substr(1, v.size() - 2);
                }
                return v;
            }
            return std::nullopt;
        }

        void Look(std::filesystem::file_time_type& a_seen) {
            std::error_code ec;
            const auto stamp = std::filesystem::last_write_time(kSettings, ec);
            if (ec || stamp == a_seen) {
                return;
            }
            a_seen = stamp;
            std::ifstream in(kSettings, std::ios::binary);
            if (!in) {
                return;
            }
            std::stringstream buffer;
            buffer << in.rdbuf();
            const auto text = buffer.str();
            const auto key = ValueOf(text, "kinWindowHotkey");
            const auto modifier = ValueOf(text, "kinWindowHotkeyModifier");
            if (!key) {
                return;  // not written yet; Papyrus hands the default over at bootstrap
            }
            std::int32_t vk = 0;
            try {
                vk = std::stoi(*key);
            } catch (...) {
                SKSE::log::warn("kinWindowHotkey in settings.yaml is not a number: '{}'", *key);
                return;
            }
            SKSE::GetTaskInterface()->AddTask([vk, mod = modifier.value_or("None")]() { Bind(vk, mod); });
        }
    }

    std::optional<std::int32_t> ModifierFromName(std::string_view a_name) {
        if (a_name.empty()) {
            return 0;
        }
        for (const auto& m : kModifiers) {
            if (SameIgnoringCase(m.name, a_name)) {
                return m.vk;
            }
        }
        return std::nullopt;
    }

    bool Bind(std::int32_t a_virtualKey, std::string_view a_modifier) {
        const auto modifier = ModifierFromName(a_modifier);
        std::scoped_lock guard(g_lock);
        const std::pair request{ a_virtualKey, modifier.value_or(-1) };
        if (g_requested && *g_requested == request) {
            return g_bound.load().scan != 0 || a_virtualKey <= 0;
        }
        g_requested = request;
        if (a_virtualKey <= 0) {
            g_bound = Bound{};
            SKSE::log::info("Kinship window hotkey: none set");
            return true;
        }
        const auto scan = ToScanCode(static_cast<std::uint32_t>(a_virtualKey));
        if (!scan || !modifier) {
            g_bound = Bound{};
            SKSE::log::warn("Kinship window hotkey NOT bound: {}", !scan ? "that key has no keyboard scan code"
                                                                          : "the modifier is not one of the options");
            return false;
        }
        g_bound = Bound{ *scan, static_cast<std::uint32_t>(*modifier) };
        SKSE::log::info("Kinship window hotkey: virtual key {} (scan code {:#04x}){}{}", a_virtualKey, *scan,
                        *modifier ? " with " : "", *modifier ? std::string(a_modifier) : std::string{});
        return true;
    }

    void Attach() {
        if (auto* input = RE::BSInputDeviceManager::GetSingleton()) {
            input->AddEventSink(Sink::Get());
            SKSE::log::info("Kinship window hotkey: listening to the keyboard");
        }
    }

    void StartWatching() {
        std::thread([]() {
            std::filesystem::file_time_type seen{};
            for (;;) {
                Look(seen);
                std::this_thread::sleep_for(std::chrono::seconds(2));
            }
        }).detach();
    }
}
