#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

// SEVERACTIONS' PORTRAITS, in the Kinship window (1.13). Ported from
// Relationships' native/src/Portraits. SeverActions 4.5+ keeps a cutout of each
// person it has photographed in SKSE/SeverActions/Portraits; 4.8.0 says which
// file is whose (SAAPI_GetPortraitPath), and before that the file is found the
// way SeverActions names it. Only ever read: never written, moved or deleted.
// Without SeverActions, or before it has photographed someone, there is no
// portrait and the page shows their initial.
namespace Kinship::Portraits {

    // The files this actor's portrait could be, most likely first. Game
    // thread: it resolves the actor's plugin files.
    std::vector<std::filesystem::path> Candidates(std::uint32_t a_formId);

    // The whole portrait as a data: URL, or "" when there is none. Game thread.
    std::string DataUrlOf(std::uint32_t a_formId);

    // The head, a square of a_px by a_px, as a PNG data: URL; "" when none.
    // Kept for the session by file, size and last write, so a new photograph
    // is cut again. Any thread with COM initialised but the game's: decoding
    // takes a few milliseconds.
    std::string ThumbnailOf(const std::vector<std::filesystem::path>& a_candidates, std::uint32_t a_px);
}
