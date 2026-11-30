#pragma once

namespace RE::BSScript {
    class IVirtualMachine;
}

namespace Kinship::GrowUp {
    // Registers the growing-up natives on SNKin_Native.
    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);

    // Keeps each slot's look in the co-save and wears it while a save loads.
    void RegisterSerialization();

    // Redraws grown adults already on screen once a save has finished loading.
    void RedrawAfterLoad();
}
