#pragma once

namespace RE::BSScript {
    class IVirtualMachine;
}

namespace Kinship::GrowUp {
    // Registers the growing-up natives on SNKin_Native.
    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);
}
