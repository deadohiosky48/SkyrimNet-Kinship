#include "StoreRepair.h"

#include "PCH.h"

#include "Drift.h"
#include "SaveCopy.h"

#include <atomic>
#include <filesystem>
#include <fstream>
#include <mutex>

// THE ONE OTHER WRITER of the store besides JsonUtil (SaveCopy writes it while a
// save loads). Every id has to change at once, or one person's new id is taken
// for another's old one, and that is hundreds of keys. So the script saves the
// file, calls this, and has JsonUtil read it again (SNKin_Bridge.RepairStoreIds).
namespace Kinship::StoreRepair {

    namespace {
        constexpr auto kScript = "SNKin_Native";

        std::mutex       g_lock;
        std::atomic<int> g_notFound = 0;

        bool Named(Drift::Id a_id, const std::string& a_name) {
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(a_id);
            if (!actor || a_name.empty()) {
                return false;
            }
            const char* name = actor->GetName();
            const char* shown = actor->GetDisplayFullName();
            return (name && _stricmp(name, a_name.c_str()) == 0) || (shown && _stricmp(shown, a_name.c_str()) == 0);
        }

        Drift::World Game() {
            Drift::World w;
            auto*        data = RE::TESDataHandler::GetSingleton();
            if (!data) {
                return w;
            }
            w.plugins = data->GetLoadedModCount();
            w.light = data->GetLoadedLightModCount();
            w.isActor = [](Drift::Id a_id) { return RE::TESForm::LookupByID<RE::Actor>(a_id) != nullptr; };
            w.isNamed = Named;
            w.fromPlugin = [data](const std::string& a_plugin, Drift::Id a_local) {
                return static_cast<Drift::Id>(data->LookupFormID(a_local, a_plugin));
            };
            w.pluginOf = [data](Drift::Id a_id) {
                const auto* file = Drift::Light(a_id) ?
                                       data->LookupLoadedLightModByIndex(static_cast<std::uint16_t>(a_id >> 12 & 0xFFF)) :
                                       data->LookupLoadedModByIndex(static_cast<std::uint8_t>(a_id >> 24));
                return file ? std::string(file->fileName) : std::string();
            };
            return w;
        }

        std::filesystem::path FileOf(const std::string& a_store) {
            return "Data/SKSE/Plugins/StorageUtilData/" + a_store + ".json";
        }

        bool Read(const std::string& a_store, nlohmann::json& a_root) {
            if (!SaveCopy::IsStoreName(a_store)) {
                SKSE::log::warn("Repair: '{}' is not a store name.", a_store);
                return false;
            }
            std::ifstream in(FileOf(a_store), std::ios::binary);
            if (!in) {
                return false;
            }
            a_root = nlohmann::json::parse(in);
            return a_root.is_object();
        }

        // For every child whose reference is not confirmed by name, the actors
        // it could be now. The script reads the record number off each.
        std::vector<RE::TESForm*> ChildPlaces(RE::StaticFunctionTag*, RE::BSFixedString a_store) {
            std::vector<RE::TESForm*> out;
            try {
                nlohmann::json   root;
                std::scoped_lock lock(g_lock);
                if (!Read(a_store.c_str(), root)) {
                    return out;
                }
                const auto world = Game();
                if (!world.isActor) {
                    return out;
                }
                std::set<Drift::Id> seen;
                for (const auto& [index, ref] : Drift::Repairer(root, world).Unconfirmed()) {
                    for (const auto place : Drift::Places(ref, world.plugins, world.light)) {
                        auto* actor = RE::TESForm::LookupByID<RE::Actor>(place);
                        if (actor && seen.insert(place).second) {
                            out.push_back(actor);
                        }
                    }
                }
            } catch (const std::exception& e) {
                SKSE::log::warn("Repair: could not read {}: {}", a_store.c_str(), e.what());
            }
            return out;
        }

        // 0: the file is as it was. Otherwise it was written, and this is one
        // more than the number of ids moved.
        std::int32_t RepairIds(RE::StaticFunctionTag*, RE::BSFixedString a_store, std::vector<RE::TESForm*> a_actors,
                               std::vector<std::int32_t> a_records) {
            try {
                nlohmann::json   root;
                std::scoped_lock lock(g_lock);
                if (!Read(a_store.c_str(), root)) {
                    return 0;
                }
                auto world = Game();
                if (!world.isActor) {
                    return 0;
                }
                // Two actors with one record number prove nothing.
                std::set<int> twice;
                for (std::size_t i = 0; i < a_actors.size() && i < a_records.size(); ++i) {
                    if (a_actors[i] && a_records[i] > 0 &&
                        !world.proven.emplace(a_records[i] - 1, a_actors[i]->GetFormID()).second) {
                        twice.insert(a_records[i] - 1);
                    }
                }
                for (const int index : twice) {
                    world.proven.erase(index);
                }

                const auto report = Drift::Repairer(root, world).Run();
                // People, not ids: one can be recorded under several.
                std::set<std::string> missing;
                for (const auto& [id, name] : report.lost) {
                    missing.insert(Drift::Lower(name));
                }
                g_notFound = static_cast<int>(missing.size());
                for (const auto& [id, name] : report.lost) {
                    SKSE::log::info("Repair: {} ({:08X}) is not in this load order; left as recorded.", name, id);
                }
                if (!report.changed) {
                    return 0;
                }

                // Written beside it and renamed over it, as SaveCopy does.
                const auto file = FileOf(a_store.c_str());
                auto       temp = file;
                temp += ".tmp";
                {
                    std::ofstream out(temp, std::ios::binary | std::ios::trunc);
                    out << root.dump(1, '\t');
                    out.close();
                    if (!out) {
                        SKSE::log::warn("Repair: could not write {}.", temp.string());
                        return 0;
                    }
                }
                std::error_code ec;
                std::filesystem::rename(temp, file, ec);
                if (ec) {
                    SKSE::log::warn("Repair: could not replace {}: {}", file.string(), ec.message());
                    return 0;
                }
                for (const auto& m : report.moves) {
                    SKSE::log::info("Repair: {} ({}) was {:08X}, now {:08X}.", m.name, m.what, m.was, m.now);
                }
                SKSE::log::info("Repair: {} id(s) moved in {}; {} people not found.", report.moves.size(), a_store.c_str(),
                                missing.size());
                return static_cast<std::int32_t>(report.moves.size()) + 1;
            } catch (const std::exception& e) {
                SKSE::log::warn("Repair: {} left as it was: {}", a_store.c_str(), e.what());
            }
            return 0;
        }

        std::int32_t IdsNotFound(RE::StaticFunctionTag*) { return g_notFound; }

        bool StillThem(RE::StaticFunctionTag*, std::int32_t a_id, RE::BSFixedString a_name) {
            return Named(static_cast<Drift::Id>(a_id), a_name.c_str() ? a_name.c_str() : "");
        }
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("ChildPlaces", kScript, ChildPlaces);
        a_vm->RegisterFunction("RepairIds", kScript, RepairIds);
        a_vm->RegisterFunction("IdsNotFound", kScript, IdsNotFound);
        a_vm->RegisterFunction("StillThem", kScript, StillThem);
        SKSE::log::info("Registered {}.ChildPlaces, .RepairIds, .IdsNotFound and .StillThem", kScript);
        return true;
    }
}
