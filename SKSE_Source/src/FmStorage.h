#pragma once

namespace Kinship::FmStorage {

    // Reads Fertility Mode's storage script by property name, whatever type the
    // installed Fertility Mode declares it as.
    //
    // WHY NOT PAPYRUS. Kinship compiles against Fertility Mode Reloaded's
    // _JSW_BB_Storage. Fertility Mode 3 Fixes and Updates (FM+) ships its own
    // script under the same name with different properties: no CurrentFather,
    // LastFather, CurrentFatherRef or LastFatherRef (it has CurrentFatherForm
    // and LastFatherForm), and BirthBabyRace and PlayerChildRace declared as
    // Form[] where FMR has Armor[] and string[]. A compiled read of a property
    // that is missing, or of another array type, fails at runtime on FM+. These
    // read the live script object instead, so one build serves both.
    void RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);
}
