#include "Signals.h"

#include "PCH.h"

#include "Kin.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <mutex>
#include <set>
#include <thread>

namespace Kinship::Signals {

    namespace {

        constexpr auto kScript = "SNKin_Native";
        constexpr auto kBridge = "SNKin_Bridge";

        // "LOADED NEARBY" (the author, 2026-12-14): a relative counts as met
        // the first time they are in the player's high process and this close.
        // About two rooms, or across a market square.
        constexpr float kMetDistance = 2048.0f;
        constexpr auto  kScanEvery = std::chrono::seconds(5);

        std::mutex              g_seenLock;
        std::set<RE::FormID>    g_seen;  // reported this session; the store keeps it for good
        std::atomic<bool>       g_watching{ false };

        void Send(const std::string& a_name, const std::string& a_json, RE::TESForm* a_sender) {
            SKSE::log::info("Signal {} from {:08X}: {}", a_name, a_sender ? a_sender->GetFormID() : 0u, a_json);
            SKSE::ModCallbackEvent event{ a_name.c_str(), a_json.c_str(), 0.0f, a_sender };
            SKSE::GetModCallbackEventSource()->SendEvent(&event);
        }

        std::string Lower(std::string a_text) {
            std::ranges::transform(a_text, a_text.begin(),
                                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            return a_text;
        }

        // PAPYRUS SHARES STRINGS WITHOUT REGARD TO CASE, so a script's "true"
        // arrives in whatever casing the game first saw: in play a payload read
        // "adopted":False,"bornKnown":TRUE,"motherKind":"Birth", which no JSON
        // parser takes and no listener's comparison matches. Every word in a
        // payload is lower case by contract (EVENTS.md) and none carries a
        // name, so all of it but the keys is folded back here.
        std::string Repaired(const std::string& a_json) {
            std::string text = a_json;
            bool        quoted = false;
            for (std::size_t i = 0; i < text.size(); ++i) {
                if (text[i] == '"' && (i == 0 || text[i - 1] != '\\')) {
                    quoted = !quoted;
                } else if (!quoted) {
                    text[i] = static_cast<char>(std::tolower(static_cast<unsigned char>(text[i])));
                }
            }
            auto json = nlohmann::ordered_json::parse(text, nullptr, false);
            if (!json.is_object()) {
                SKSE::log::error("Signal: the payload is not a JSON object: {}", a_json);
                return a_json;
            }
            for (auto& [key, value] : json.items()) {
                if (value.is_string()) {
                    value = Lower(value.get<std::string>());
                }
            }
            return json.dump();
        }

        // On the game thread: listeners are told in the order things happened,
        // and none of them is run inside a Papyrus call.
        void Signal(RE::StaticFunctionTag*, RE::BSFixedString a_name, RE::BSFixedString a_json, RE::TESForm* a_sender) {
            if (a_name.empty()) {
                return;
            }
            std::string name(a_name.c_str());
            std::string json = Repaired(a_json.empty() ? "{}" : a_json.c_str());
            const auto  sender = a_sender ? a_sender->GetFormID() : 0;
            SKSE::GetTaskInterface()->AddTask([name, json, sender]() {
                Send(name, json, sender ? RE::TESForm::LookupByID(sender) : nullptr);
            });
        }

        // Papyrus has no unsigned type: a 0xFF reference id is negative there,
        // and the contract writes form ids unsigned.
        RE::BSFixedString UnsignedId(RE::StaticFunctionTag*, std::int32_t a_id) {
            return std::to_string(static_cast<std::uint32_t>(a_id));
        }

        class NullCallback : public RE::BSScript::IStackCallbackFunctor {
        public:
            void operator()(RE::BSScript::Variable) override {}
            bool CanSave() const override { return false; }
            void SetObject(const RE::BSTSmartPointer<RE::BSScript::Object>&) override {}
        };

        // On the game thread. The store says whether they were ever met, so
        // the script decides; this only says who is near.
        void Scan() {
            auto* player = RE::PlayerCharacter::GetSingleton();
            auto* lists = RE::ProcessLists::GetSingleton();
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (!player || !lists || !vm || !player->Is3DLoaded()) {
                return;
            }
            std::map<RE::FormID, Kin::Relative> relatives;
            const auto                          here = player->GetPosition();
            for (auto& handle : lists->highActorHandles) {
                auto  ptr = handle.get();
                auto* actor = ptr.get();
                if (!actor || actor == player || actor->IsDead() || !actor->Is3DLoaded() ||
                    actor->GetPosition().GetDistance(here) > kMetDistance) {
                    continue;
                }
                auto* base = actor->GetActorBase();
                if (!base) {
                    continue;
                }
                {
                    const std::scoped_lock lock{ g_seenLock };
                    if (g_seen.contains(actor->GetFormID())) {
                        continue;
                    }
                }
                if (relatives.empty()) {
                    relatives = Kin::Relatives();
                    if (relatives.empty()) {
                        return;
                    }
                }
                const auto it = relatives.find(base->GetFormID());
                if (it == relatives.end()) {
                    continue;
                }
                {
                    const std::scoped_lock lock{ g_seenLock };
                    g_seen.insert(actor->GetFormID());
                }
                auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
                auto args = RE::MakeFunctionArguments(static_cast<std::int32_t>(actor->GetFormID()),
                                                      static_cast<std::int32_t>(it->second.childIndex),
                                                      RE::BSFixedString(it->second.is));
                vm->DispatchStaticCall(kBridge, "RelativeSeen", args, callback);
            }
        }
    }

    void OnLoad() {
        {
            const std::scoped_lock lock{ g_seenLock };
            g_seen.clear();
        }
        if (g_watching.exchange(true)) {
            return;
        }
        std::thread([]() {
            for (;;) {
                std::this_thread::sleep_for(kScanEvery);
                if (auto* tasks = SKSE::GetTaskInterface()) {
                    tasks->AddTask([]() { Scan(); });
                }
            }
        }).detach();
        SKSE::log::info("Signals: watching for the children's relatives within {} units.", kMetDistance);
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("Signal", kScript, Signal);
        a_vm->RegisterFunction("UnsignedId", kScript, UnsignedId, true);
        SKSE::log::info("Registered {}.Signal and .UnsignedId", kScript);
        return true;
    }
}
