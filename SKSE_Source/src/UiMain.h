#pragma once

#include <nlohmann/json.hpp>

// THE KINSHIP WINDOW'S DATA AND ACTIONS (1.13).
//
// Ui.cpp owns the Magelight view and its threads; this file only knows what
// the page is shown and what each of its buttons does. Game thread only.
//
// The page is shown one snapshot of the store at a time and asks for a fresh
// one while it is open. Every write goes to Papyrus through PapyrusBridge,
// exactly as the F1 panel's did, and arrives in the next snapshot once
// Papyrus has saved the store.
namespace Kinship::UiMain {

    // Who the player was looking at when the window opened, kept while it is
    // open so every snapshot can say what they are now (after an adoption,
    // the stranger child is a child of the family).
    void CaptureTarget();
    void ClearTarget();

    // Rereads the store when its file has changed, or when forced. True when
    // anything new was read.
    bool Refresh(bool a_force);

    // {"type":"snapshot", ...}: see ui/kinship/app.js for the shape.
    nlohmann::json Snapshot();

    // One button from the page: {"do":"edit", ...}. Unknown or malformed
    // requests are logged and dropped.
    void Run(const nlohmann::json& a_request);
}
