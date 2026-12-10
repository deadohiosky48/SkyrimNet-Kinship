#pragma once

#include <cstdint>
#include <string>
#include <vector>

// READ-ONLY view of SNKin_Parentage.json.
//
// Deliberately never writes. See PapyrusBridge for why: JsonUtil holds the
// document in memory and flushes on Save(), so a second writer loses.
//
// The schema is written by SNKin_Bridge and is flat by design - roster indices
// are the record keys, because deriving them from names corrupted every key on
// a live save (Nicollette became "colLETTE"). Do not reintroduce name-derived
// keys here either.
namespace Kinship::Store {

    struct Child {
        int index = -1;              // roster position; the record key
        std::string name;
        std::string gender;          // "son" / "daughter" / ""
        std::string motherName;      // "" when unknown
        std::string fatherName;
        std::int32_t motherId = 0;   // 0 when unrecorded
        std::int32_t fatherId = 0;
        float born = 0.0f;           // game days
        bool hidden = false;          // tombstoned: kept for index stability, not shown
        int stage = -1;              // 0 newborn .. 5 adult; -1 = stages off or not yet computed
        bool hasBody = false;        // a live actor reference is recorded for this child
        bool departed = false;       // grew up, died, and the body was removed (1.12.2)
        // The actual reference. Papyrus has no unsigned type, so a 0xFF dynamic
        // form id arrives here negative - mask to 32 bits before looking it up.
        std::int32_t refId = 0;
        // This mod is responsible for giving this child a body and will do it
        // on its own at toddler. False means Fertility Mode named the child and
        // then left it as a record - the panel is the only way it ever exists.
        // The distinction is the whole content of the "Give a body" tooltip.
        bool owned = false;
        // The naming prompt has not been answered yet, so `name` is a
        // placeholder like "(unnamed 13)" and the record is still being filled
        // in. Shown in the panel, because a half-built record is otherwise
        // indistinguishable from a broken one - which it was mistaken for
        // twice before this field existed.
        bool needsName = false;
        // Taken in rather than born: a child that already existed in the world
        // when the player claimed them. The panel hides the home controls for
        // these - their adoption quest holds them in an alias, which outranks
        // any package this mod could apply - and marks the row, because "this
        // one is not ours to move" is otherwise invisible.
        bool adopted = false;
        // HOW EACH PARENT IS A PARENT (1.12.1): 1 by birth, 2 adoptive. Never
        // 0 here - a record from before 1.12.1 has no kind written, and reads
        // as adoptive on both sides when `adopted` is set, by birth otherwise,
        // which is what its bio always said. `adopted` keeps its mechanical
        // meaning (the record is for a person who already existed); what the
        // family is told comes from these.
        int motherKind = 1;
        int fatherKind = 1;
        bool TakenInByAll() const {
            const bool hasMother = motherId != 0 || !motherName.empty();
            const bool hasFather = fatherId != 0 || !fatherName.empty();
            if (!hasMother && !hasFather) {
                return adopted;
            }
            return (!hasMother || motherKind == 2) && (!hasFather || fatherKind == 2);
        }
        // Taken into the record by hand or in a sweep (AddChildStatic,
        // AdoptChild): `born` is then the day it was recorded, not the day
        // the child was born. Births claimed at labour carry a source instead.
        bool manual = false;
        // Where the birth came from (SNKin_Bridge.SRC_*): 1 Fertility Mode,
        // 2 Being Female, 3 adopted; 0 when the record predates the field.
        int source = 0;
        // Where this child lives, copied out of SeverActions' co-save by the
        // Papyrus side - the panel cannot read that itself. Empty means no home
        // is recorded, which is the case worth showing rather than hiding.
        std::string home;

        // Populated only when a birth could not be attributed. Both vectors are
        // index-aligned and may contain duplicate names - see the Papyrus side,
        // which stores them with duplicates ALLOWED so the alignment holds even
        // if two candidates share a display name.
        std::vector<std::int32_t> candidateIds;
        std::vector<std::string> candidateNames;

        bool NeedsMother() const { return motherId == 0 && !candidateIds.empty(); }
        bool HasMother() const { return motherId != 0 || !motherName.empty(); }
    };

    // Absolute path to the store, derived from the Skyrim install rather than
    // assumed: Data/SKSE/Plugins/StorageUtilData/SNKin_Parentage.json
    std::string Path();

    // Reloads only when the file's write time has moved. The panel redraws every
    // frame and reparsing a document on each one would be absurd, but polling a
    // timestamp is free.
    bool RefreshIfChanged();

    // Reads a store into the given lists, sharing nothing with the panel's
    // copy: the read API (Api.cpp) keeps its own, because the panel rereads
    // its lists on the render thread while the API is asked on the game's.
    // False, with a_error set, when the file is missing or unreadable.
    struct Person;
    // Forgotten (tombstoned) records are left out of a_children; pass a_hidden
    // to collect them instead, for the panel's Restore list.
    bool Parse(const std::string& a_path, std::vector<Child>& a_children, std::vector<Person>& a_people, int& a_schema,
               std::string& a_error, std::vector<Child>* a_hidden = nullptr);

    // Forces a reparse. Call after a write has been dispatched to Papyrus -
    // though note dispatch is ASYNCHRONOUS, so an immediate refresh will often
    // still show the old value. The panel handles that by refreshing on a short
    // timer after any command rather than expecting instant truth.
    void Reload();

    // Everyone who could be picked as a parent: a permanent roster accumulated
    // by the Papyrus half from FMR's tracked actors plus anyone ever assigned
    // by hand.
    //
    // OURS, NOT FMR'S, and that is the entire point. FMR prunes a mother from
    // its tracking within game hours of her child maturing, which is what made
    // Camilla, Ganna, Danica and Nilsine unselectable. Names and FormIDs cost
    // nothing to keep, so this list only ever grows.
    struct Person {
        std::int32_t id = 0;
        std::string name;
        int sex = -1;   // 0 male, 1 female, -1 unknown (offered for either parent)
    };

    const std::vector<Child>& Children();

    // Records the player forgot. Kept apart from Children() so nothing that
    // lists the family can show one by mistake - only the Restore list and the
    // adoption check read this.
    const std::vector<Child>& Forgotten();
    const std::vector<Person>& People();

    // Children recorded with an unresolved shortlist - the queue the panel
    // leads with, because it is the only part that is a question waiting on an
    // answer rather than a record to browse.
    std::vector<const Child*> Unresolved();

    int SchemaVersion();
    bool Loaded();
    const std::string& LastError();
}
