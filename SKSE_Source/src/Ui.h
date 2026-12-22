#pragma once

#include <string>
#include <vector>

namespace Kinship::Ui {

    // Kinship's Magelight UI page (Data/Magelight/snkinship/index.html).
    //
    // MAGELIGHT IS ASSUMED. SkyrimNet itself runs on Magelight UI, and Kinship
    // is a SkyrimNet mod. If it is missing or refuses anyway, every entry point
    // answers false and the caller falls back to what it did before.
    //
    // Written from Relationships' MagelightHost.cpp, which drives the same
    // host the same way; the notes on threads there apply here too.

    // Registers with Magelight. kDataLoaded.
    void Init();

    // Opens the naming box for roster index a_index. False when the page can't
    // be shown, and the caller falls back.
    //
    // The answer comes back as SNKin_Bridge.ChildNamedStatic(index, name,
    // outcome): 1 named, 2 the player chose a generated name, 0 the box closed
    // without an answer (asked again later).
    //
    // Offers the names file's names for a_sex (0 male, 1 female) that are not
    // in a_taken, grouped by race, the two parents' race keys first.
    bool AskChildName(std::int32_t a_index, const std::string& a_word, const std::string& a_mother,
                      const std::vector<std::string>& a_taken, const std::string& a_motherRace,
                      const std::string& a_fatherRace, std::int32_t a_sex);

    // Opens the Kinship window, with whoever is under the crosshair. False when
    // it cannot be shown. True and nothing more when it is already open.
    bool OpenKinship();

    void RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm);
}
