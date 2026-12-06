#pragma once

namespace RE::BSScript {
    class IVirtualMachine;
}

// THE DECORATORS, NATIVE (1.12.1). get_kinship, kinship_is_child and
// kinship_is_parent, registered through SkyrimNet's C++ API instead of as
// Papyrus functions.
//
// WHY: SkyrimNet 1.3.1 answers a Papyrus decorator from a cache, and refuses
// to run Papyrus while the game is paused. Typed dialogue always pauses the
// game, so a speaker whose answer was not already cached rendered with no
// family at all - the cache miss queued a call that could not run until the
// prompt was gone. A native decorator is called directly, paused or not.
//
// PROMPT CACHING IS UNAFFECTED: the answer is built from the store and changes
// only when a record does, so a prompt's text is byte-for-byte the same from
// one turn to the next until there is something new to say.
//
// Papyrus registration stays as the fallback, for a SkyrimNet too old to
// offer the API: SNKin_Bridge asks NativeDecoratorsActive() and stands down
// when this side took the names.
namespace Kinship::Decorators {

    // kDataLoaded. Resolves the API and registers all three, or none.
    void Register();

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);

    // A load can bring back a reference the session already marked under a
    // different record; forget what was marked so each is marked again.
    void OnLoad();
}
