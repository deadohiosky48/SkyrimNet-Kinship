#pragma once

namespace RE::BSScript {
    class IVirtualMachine;
}

// Puts form ids a changed load order moved right in the store (Drift.h).
namespace Kinship::StoreRepair {

    // SNKin_Native.ChildPlaces, .RepairIds, .IdsNotFound and .StillThem.
    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);
}
