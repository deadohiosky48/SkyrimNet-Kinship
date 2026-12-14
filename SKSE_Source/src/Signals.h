#pragma once

namespace RE::BSScript {
    class IVirtualMachine;
}

// KINSHIP'S MOMENTS, told to other mods (1.13; IntelEngine's first request).
//
// Every signal is an SKSE mod event in the standard shape - a name, a string,
// a number and a sender form - so a DLL hears it through SKSE's mod callback
// event source and a script through RegisterForModEvent. The string is a JSON
// object; the number is 0. Names and payloads are in the shared contract's
// docs/EVENTS.md.
//
// A Papyrus ModEvent.Create event is not in that shape and reaches scripts
// only, which is why SNKin_ChildGrewUp is joined by SNKin_GrewUp rather than
// replaced.
namespace Kinship::Signals {
    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);

    // kPostLoadGame and kNewGame: forgets who was seen this session and keeps
    // watching for the children's relatives coming near the player.
    void OnLoad();
}
