#pragma once

#include <map>
#include <string>
#include <vector>

namespace RE::BSScript {
    class IVirtualMachine;
}

// THE WIDER FAMILY (1.12; the author, 2026-12-02). How anyone is related to
// one of the player's children through the child's OTHER parent: that
// parent's parents and theirs (grandparents and great-grandparents), their
// brothers and sisters (aunts and uncles), and their brothers' and sisters'
// children (cousins). Michel Lylvieve is Julienne's mother, and Julienne bore
// the player's Adryna, so Michel is Adryna's grandmother and each bio says so.
//
// Two sources only: the children and their other parent from our own store,
// and who is whose parent from the game's relationship records (BGSRelationship
// with a family association whose parent and child titles differ, the same
// test SkyrimNet Relationships' family tree uses). The player's own side is not
// here: the player has no records.
namespace Kinship::Kin {

    // kDataLoaded: the game's parent and child records, indexed.
    void Index();

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);

    // The game's own record of an NPC's parent of one sex (1 female, 0 male),
    // as that parent's unique actor. Null when the plugins name none of that
    // sex, or more than one. a_child is a reference.
    RE::Actor* GameParentOf(RE::Actor* a_child, int a_sex);

    // get_kinship's `,"kinCount":N,"kin":[...]` fragment, or "" for nobody:
    // for a child by roster index, and for anyone else by actor. Thread-safe;
    // the native decorators ask from SkyrimNet's own threads.
    std::string ChildFragment(int a_index);
    std::string ActorFragment(RE::Actor* a_actor);

    // A relative of one of the player's children through their other parent,
    // as the child would name them ("grandmother", "uncle", "cousin").
    struct Relative {
        int         childIndex = -1;  // roster index
        std::string is;
    };

    // Everyone in the wider family, by base record, each with the nearest
    // child they are kin to. A copy; thread-safe. For SNKin_RelativeMet.
    std::map<RE::FormID, Relative> Relatives();

    // The game's parent and child records (base ids), read once at
    // kDataLoaded and never changed after, so safe from any thread.
    const std::vector<RE::FormID>& GameParents(RE::FormID a_npc);
    const std::vector<RE::FormID>& GameChildren(RE::FormID a_npc);
}
