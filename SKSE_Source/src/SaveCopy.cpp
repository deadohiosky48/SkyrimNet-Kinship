#include "SaveCopy.h"

#include "PCH.h"

#include <cctype>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>

// WHY THE STORE IS COPIED INTO THE SAVE.
//
// Kinship keeps its records in a JsonUtil file, one per playthrough, which
// lives outside the save. Loading an earlier save - after a crash, or to check
// something - brought back the world as it was, while the file stayed where it
// had got to: children recorded as grown up whose adults this save never
// placed, births this save never saw. Relationships never had the problem,
// because its state lives in the co-save.
//
// The file stays the working copy, so the script's every read and write and
// the panel's reader are untouched. The save holds the copy that counts: it is
// taken on every save and written back while that save loads, before any
// script runs. The script then drops JsonUtil's cached copy of the file from
// the last session (SNKin_Bridge.TakeSavedStore).
namespace Kinship::SaveCopy {

    namespace {
        constexpr auto kScript = "SNKin_Native";
        constexpr auto kDir = "Data/SKSE/Plugins/StorageUtilData/";
        constexpr std::uint32_t kMaxBytes = 32u * 1024 * 1024;

        std::mutex  g_lock;
        std::string g_restored;  // JsonUtil name put back by the last load, "" if none

        // WHICH STORE BELONGS TO THE GAME THAT IS LOADED, "" until something
        // says. Not the pointer file the panel follows: the script rewrites
        // that a moment after a load, so a save made in that moment, after
        // switching characters, would have carried the other character's
        // records. This is set only by this game's own load (the record it
        // carried) or its own bootstrap (SetLiveStore), and cleared on every
        // revert, so a save made before either keeps no copy at all.
        std::string g_live;

        // Only a store's own name is ever written back: nothing in a save can
        // point this at another file.
        bool IsStoreName(const std::string& a_name) {
            if (a_name.rfind("SNKin_Parentage", 0) != 0 || a_name.size() > 64) {
                return false;
            }
            for (char c : a_name) {
                if (!(std::isalnum(static_cast<unsigned char>(c)) || c == '_' || c == '-')) {
                    return false;
                }
            }
            return true;
        }

        bool ReadFile(const std::filesystem::path& a_path, std::string& a_out) {
            std::ifstream in(a_path, std::ios::binary);
            if (!in) {
                return false;
            }
            std::ostringstream buf;
            buf << in.rdbuf();
            a_out = buf.str();
            return true;
        }

        RE::BSFixedString SavedStoreName(RE::StaticFunctionTag*) {
            std::scoped_lock lock(g_lock);
            return g_restored;
        }

        void SetLiveStore(RE::StaticFunctionTag*, RE::BSFixedString a_name) {
            const std::string name = a_name.c_str() ? a_name.c_str() : "";
            if (!IsStoreName(name)) {
                SKSE::log::warn("SaveCopy: '{}' is not a store name; nothing will be kept with the save.", name);
                return;
            }
            std::scoped_lock lock(g_lock);
            g_live = name;
        }
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        std::string name;
        {
            std::scoped_lock lock(g_lock);
            name = g_live;
        }
        if (name.empty()) {
            SKSE::log::warn("SaveCopy: this game has not said which store is its own yet; nothing kept with this save.");
            return;
        }
        const std::filesystem::path path = std::string(kDir) + name + ".json";
        std::string text;
        if (!ReadFile(path, text) || text.empty() || text.size() > kMaxBytes) {
            SKSE::log::warn("SaveCopy: no store to keep with this save ({}).", path.string());
            return;
        }
        const auto nameLen = static_cast<std::uint32_t>(name.size());
        const auto textLen = static_cast<std::uint32_t>(text.size());
        if (!a_intfc->OpenRecord(kRecord, kVersion) || !a_intfc->WriteRecordData(nameLen) ||
            !a_intfc->WriteRecordData(name.data(), nameLen) || !a_intfc->WriteRecordData(textLen) ||
            !a_intfc->WriteRecordData(text.data(), textLen)) {
            SKSE::log::warn("SaveCopy: could not write the store into the co-save.");
            return;
        }
        // TEST LOGGING
        SKSE::log::info("SaveCopy: kept {} ({} bytes) with the save.", name, textLen);
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version, std::uint32_t) {
        if (a_version != kVersion) {
            SKSE::log::warn("SaveCopy: store copy version {} is not one this build reads.", a_version);
            return;
        }
        std::uint32_t nameLen = 0, textLen = 0;
        std::string   name, text;
        if (!a_intfc->ReadRecordData(nameLen) || nameLen == 0 || nameLen > 64) {
            SKSE::log::warn("SaveCopy: the store copy in this save is damaged.");
            return;
        }
        name.resize(nameLen);
        if (a_intfc->ReadRecordData(name.data(), nameLen) != nameLen || !IsStoreName(name) ||
            !a_intfc->ReadRecordData(textLen) || textLen == 0 || textLen > kMaxBytes) {
            SKSE::log::warn("SaveCopy: the store copy in this save is damaged.");
            return;
        }
        text.resize(textLen);
        if (a_intfc->ReadRecordData(text.data(), textLen) != textLen) {
            SKSE::log::warn("SaveCopy: the store copy in this save is cut short.");
            return;
        }

        const std::filesystem::path file = std::string(kDir) + name + ".json";
        std::string onDisk;
        const bool had = ReadFile(file, onDisk);
        if (had && onDisk == text) {
            SKSE::log::info("SaveCopy: {} already matches this save.", name);
        } else {
            std::error_code ec;
            // What was on disk is kept once, in case a restore ever needs undoing.
            if (had) {
                const std::filesystem::path backup = "Data/SKSE/Plugins/SkyrimNet Kinship/logs/store-before-load.json";
                std::filesystem::create_directories(backup.parent_path(), ec);
                std::filesystem::copy_file(file, backup, std::filesystem::copy_options::overwrite_existing, ec);
            }
            // Written beside it and renamed over it, so a crash mid-write
            // never leaves half a store.
            auto temp = file;
            temp += ".tmp";
            {
                std::ofstream out(temp, std::ios::binary | std::ios::trunc);
                out.write(text.data(), static_cast<std::streamsize>(text.size()));
                if (!out) {
                    SKSE::log::warn("SaveCopy: could not write {}.", temp.string());
                    return;
                }
            }
            std::filesystem::rename(temp, file, ec);
            if (ec) {
                SKSE::log::warn("SaveCopy: could not put {} back: {}", name, ec.message());
                return;
            }
            SKSE::log::info("SaveCopy: put {} back from this save ({} bytes; the file was {}).", name, textLen,
                            had ? std::to_string(onDisk.size()) + " bytes and differed" : std::string("missing"));
        }
        std::scoped_lock lock(g_lock);
        g_restored = name;
        g_live = name;
    }

    void Revert() {
        std::scoped_lock lock(g_lock);
        g_restored.clear();
        g_live.clear();
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("SavedStoreName", kScript, SavedStoreName);
        a_vm->RegisterFunction("SetLiveStore", kScript, SetLiveStore);
        SKSE::log::info("Registered {}.SavedStoreName and .SetLiveStore", kScript);
        return true;
    }
}
