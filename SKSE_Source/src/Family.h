#pragma once

#include <cstdint>

// THE FAMILY OF ANYONE (1.13; IntelEngine's second request, scope by the
// author 2026-12-12). For any actor: their parents and theirs, their children
// and grandchildren, brothers and sisters, aunts and uncles, cousins, nieces
// and nephews, and whoever they had children with.
//
// Two sources, joined: the game's own parent and child records (the same
// BGSRelationship test the bios use), and Kinship's records of the player's
// children and their parents. Each relative says which it came through:
// "kinship" when any step of the way is Kinship's record, "game" otherwise.
namespace Kinship::Family {
    // The answer as JSON, size-then-fill (see SNKinship_API.h). Any thread.
    std::uint32_t FamilyOf(std::uint32_t a_formId, char* a_out, std::uint32_t a_size);
}
