#pragma once

#include <cstdint>
#include <string>

namespace RE::BSScript {
    class IVirtualMachine;
}

namespace SKSE {
    class SerializationInterface;
}

// THE STORE TRAVELS WITH THE SAVE. A copy of the store file is written into the
// co-save on every save and put back on disk while that save loads, so the
// records always match the world that was loaded.
namespace Kinship::SaveCopy {
    constexpr std::uint32_t kRecord = 'STOR';
    constexpr std::uint32_t kVersion = 1;

    // Called from the plugin's one set of co-save callbacks.
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version, std::uint32_t a_length);
    void Revert();

    // Whether this names one of Kinship's store files, without the extension.
    bool IsStoreName(const std::string& a_name);

    // SNKin_Native.SavedStoreName and .SetLiveStore.
    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);
}
