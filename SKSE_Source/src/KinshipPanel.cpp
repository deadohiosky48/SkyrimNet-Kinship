#include "KinshipPanel.h"

#include "PCH.h"
#include "Family.h"
#include "Kin.h"
#include "PapyrusBridge.h"
#include "Store.h"

#include "../include/SKSEMenuFramework.h"

#include <cstring>
#include <cstdlib>
#include <iterator>
#include <string>
#include <thread>

// ImGui is provided BY SKSEMenuFramework through its own namespace rather than
// linked directly - the framework owns the ImGui context and the render hook.
using namespace ImGuiMCP;
namespace ImGui = ImGuiMCP::ImGui;

namespace Kinship::Panel {

    namespace {
        char g_search[128] = "";
        bool g_onlyUnresolved = false;
        int g_pendingChild = -1;      // roster index awaiting a candidate choice
        float g_refreshAt = 0.0f;     // see NoteWrite

        bool Matches(const Store::Child& aChild) {
            if (g_onlyUnresolved && !aChild.NeedsMother()) {
                return false;
            }
            if (g_search[0] == '\0') {
                return true;
            }
            auto contains = [](const std::string& hay, const char* needle) {
                if (hay.empty()) return false;
                std::string h = hay, n = needle;
                for (auto& ch : h) ch = static_cast<char>(::tolower(ch));
                for (auto& ch : n) ch = static_cast<char>(::tolower(ch));
                return h.find(n) != std::string::npos;
            };
            return contains(aChild.name, g_search) ||
                   contains(aChild.motherName, g_search) ||
                   contains(aChild.fatherName, g_search);
        }

        // Papyrus dispatch is asynchronous, so refreshing the instant a command
        // is sent shows the OLD value and looks like the write failed. This is
        // the same latency that made me wrongly conclude the web API was dead.
        // Schedule a reload shortly after instead.
        void NoteWrite() {
            // GetTime returns double; the explicit cast keeps /W4 quiet.
            g_refreshAt = static_cast<float>(ImGui::GetTime()) + 1.0f;
        }

        // Defined below with the row editor; declared here so the add-child
        // form can reuse exactly the same dropdown rather than a second copy.
        void DrawParentCombo(const char* aLabel, int aWantSex, const char* aCurrentName,
                             std::int32_t& aStaged, char* aHexBuf, std::size_t aHexLen);

        // ---- timeline mismatch --------------------------------------------
        bool g_confirmDelete = false;

        // Children recorded after the current game time, i.e. from a future
        // abandoned by loading an earlier save.
        //
        // WARNS, NEVER ACTS. Loading an old save to check something and going
        // straight back is ordinary play, and silently deleting a family built
        // over days would be unrecoverable. Two clicks, and the second names
        // exactly what is destroyed.
        void DrawTimelineWarning() {
            std::vector<const Store::Child*> future;
            // Game time in DAYS, matching the units Papyrus writes into born.
            auto* cal = RE::Calendar::GetSingleton();
            const float nowish = (cal ? cal->GetCurrentGameTime() : 0.0f) + 0.01f;
            if (!cal) {
                return;   // no clock, no honest comparison
            }
            for (const auto& c : Store::Children()) {
                if (c.born > nowish) {
                    future.push_back(&c);
                }
            }
            if (future.empty()) {
                g_confirmDelete = false;
                return;
            }

            ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1.0f, 0.45f, 0.35f, 1.0f));
            ImGui::Text("%d record(s) are dated AFTER this save point",
                        static_cast<int>(future.size()));
            ImGui::PopStyleColor();
            ImGui::TextWrapped(
                "An earlier save was probably loaded. Nothing has been changed. If you are "
                "going back to a later save, keep them - these are not duplicates, they are "
                "the same children.");

            std::string names;
            for (const auto* c : future) {
                if (!names.empty()) names += ", ";
                names += c->name;
            }
            ImGui::TextWrapped("Affected: %s", names.c_str());

            if (!g_confirmDelete) {
                if (ImGui::SmallButton("Delete these records...")) {
                    g_confirmDelete = true;
                }
            } else {
                ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1.0f, 0.45f, 0.35f, 1.0f));
                ImGui::TextWrapped(
                    "This permanently erases who these children's parents were. "
                    "It cannot be undone from a later save.");
                ImGui::PopStyleColor();
                if (ImGui::SmallButton("Yes, delete permanently")) {
                    PapyrusBridge::ForgetFutureChildren();
                    g_confirmDelete = false;
                    NoteWrite();
                }
                ImGui::SameLine();
                if (ImGui::SmallButton("Cancel")) {
                    g_confirmDelete = false;
                }
            }
            ImGui::Separator();
        }

        // ---- manual add ----------------------------------------------------
        char g_newName[64] = "";
        char g_newChildHex[16] = "";
        std::int32_t g_newMother = 0;
        std::int32_t g_newFather = 0;
        char g_newMotherHex[16] = "";
        char g_newFatherHex[16] = "";

        void DrawAddChild() {
            if (!ImGui::CollapsingHeader("Add a child by hand")) {
                return;
            }
            // The undo for every automatic path - including a deletion the
            // player regrets. Without it "permanently deletes" would have no
            // way back at all.
            ImGui::TextWrapped(
                "For a birth that was never captured, or to restore one you deleted. "
                "The child's FormID is optional: without it the parents still know about "
                "the child, but the child's own dialogue will not until the name is matched "
                "to a spawned actor.");
            // LABELLED IN A COLUMN, because the two parent dropdowns are the
            // same widget as the table's Mother and Father cells - where the
            // COLUMN HEADER names them. Lifted out of the table they carried no
            // label at all: two identical boxes reading "(unknown)", with
            // nothing to say which was which or that they were parents.
            //
            // The label cannot move into DrawParentCombo, which would print
            // "Mother" beside every mother in all forty-eight rows. So the
            // caller labels, and a fixed offset keeps the four controls in one
            // column rather than stepping in and out with the text width.
            const float kFieldX = 74.0f;

            ImGui::TextUnformatted("Name");
            ImGui::SameLine(kFieldX);
            ImGui::SetNextItemWidth(180.0f);
            ImGui::InputTextWithHint("##name", "child's name", g_newName, sizeof(g_newName));
            ImGui::SameLine();
            ImGui::TextUnformatted("FormID");
            ImGui::SameLine();
            ImGui::SetNextItemWidth(90.0f);
            // The hint the box was too narrow to show. It said "child FormID"
            // and rendered as "child For", which is worse than nothing - it
            // read as a truncated label rather than as an optional field.
            ImGui::InputTextWithHint("##kid", "optional", g_newChildHex, sizeof(g_newChildHex),
                                     ImGuiInputTextFlags_CharsHexadecimal);

            ImGui::TextUnformatted("Mother");
            ImGui::SameLine(kFieldX);
            DrawParentCombo("newmother", 1, "", g_newMother, g_newMotherHex, sizeof(g_newMotherHex));
            ImGui::TextUnformatted("Father");
            ImGui::SameLine(kFieldX);
            DrawParentCombo("newfather", 0, "", g_newFather, g_newFatherHex, sizeof(g_newFatherHex));

            const bool ok = g_newName[0] != '\0';
            if (!ok) ImGui::BeginDisabled();
            if (ImGui::Button("Create record")) {
                const char* s = g_newChildHex;
                if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) s += 2;
                const auto kid = *s ? static_cast<std::int32_t>(
                                          static_cast<std::uint32_t>(std::strtoul(s, nullptr, 16)))
                                    : 0;
                PapyrusBridge::AddChild(g_newName, kid, g_newMother, g_newFather);
                g_newName[0] = '\0';
                g_newChildHex[0] = '\0';
                g_newMother = 0;
                g_newFather = 0;
                NoteWrite();
            }
            if (!ok) ImGui::EndDisabled();
            ImGui::Separator();
        }

        // ---- adoption -------------------------------------------------------
        char g_adoptHex[16] = "";
        int g_adoptStage = 0;   // index into kAdoptStages below
        // How the player is this child's parent (1.12.1): 2 took them in, 1
        // by birth. Every child added here used to be described as adopted,
        // including one a female player had borne herself.
        int g_adoptKind = 2;

        // -1 is "decide from the body", which is the first entry and the
        // default. Newborn and infant are deliberately absent: they are the two
        // stages with no actor at all, and this form only ever takes an actor
        // that already exists.
        const char* const kAdoptStageLabels[] = {
            "from their body (recommended)", "toddler", "child", "adolescent", "adult"
        };
        const int kAdoptStageValues[] = { -1, 2, 3, 4, 5 };

        void DrawAdoptChild() {
            if (!ImGui::CollapsingHeader("Add a child who already exists")) {
                return;
            }
            ImGui::TextWrapped(
                "For a child who is already in the world: one you adopted through "
                "Hearthfire or any other mod, or a custom NPC who is your own child. "
                "Kinship starts keeping their record, renders their parentage to "
                "SkyrimNet and ages them through the life stages.");

            ImGui::RadioButton("I took them in", &g_adoptKind, 2);
            ImGui::SameLine();
            ImGui::RadioButton("I'm their birth parent", &g_adoptKind, 1);
            if (ImGui::IsItemHovered()) {
                ImGui::BeginTooltip();
                ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                ImGui::TextUnformatted(
                    "What their bio says about you: that you bore or fathered them, or "
                    "that you took them in. Their other parent starts the same way; "
                    "change either one afterwards with Edit on their row.");
                ImGui::PopTextWrapPos();
                ImGui::EndTooltip();
            }

            // THE STAGE IS CHOSEN FIRST because both buttons below use it, and
            // a control that silently governs the button above it is a control
            // people set after the fact, once.
            ImGui::SetNextItemWidth(230.0f);
            // std::size, not IM_ARRAYSIZE: this build uses SKSEMenuFramework's
            // own ImGui header, which does not define that macro.
            ImGui::Combo("starting stage", &g_adoptStage, kAdoptStageLabels,
                         static_cast<int>(std::size(kAdoptStageLabels)));
            if (ImGui::IsItemHovered()) {
                ImGui::BeginTooltip();
                ImGui::PushTextWrapPos(ImGui::GetFontSize() * 30.0f);
                ImGui::TextUnformatted(
                    "Where their life-stage clock starts. There is no birth to count "
                    "from, so it is planted here and runs on from it - a child becomes "
                    "an adolescent, then an adult, on the same clock as any other.\n\n"
                    "\"From their body\" reads whether the actor is a child or an adult "
                    "and lands on child for the first. It cannot tell a toddler from an "
                    "adolescent, because Skyrim has one child body for every age - "
                    "correct it here or in the Stage column afterwards.");
                ImGui::PopTextWrapPos();
                ImGui::EndTooltip();
            }

            // THE CROSSHAIR, READ FROM HERE RATHER THAN THROUGH PAPYRUS.
            //
            // The hotkey menu offers the same thing and cannot be the only way
            // in, for two reasons. It is built on UILib, which this mod borrows
            // from FERTILITY MODE's own quest - so on precisely the install
            // this release was written for, one with no fertility mod at all,
            // that menu never opens. And a keypress is answered by every quest
            // instance registered for it, which on a live save was seven; this
            // panel has no such race.
            //
            // CrosshairPickData holds the last picked reference and picking
            // stops once a menu is up, so what it holds while this panel is
            // open is whoever the player was looking at when they opened it.
            RE::Actor* aimed = nullptr;
            if (auto* pick = RE::CrosshairPickData::GetSingleton()) {
                if (auto handle = pick->GetActiveTarget(); handle) {
                    if (auto ref = handle.get()) {
                        aimed = ref->As<RE::Actor>();
                    }
                }
            }
            if (aimed && aimed != RE::PlayerCharacter::GetSingleton()) {
                // ASK THE SAME QUESTIONS THE PAPYRUS SIDE WILL, and answer them
                // before the click rather than in a log file afterwards.
                //
                // AdoptChild refuses an actor already bound to a record and a
                // name already on the roster, and it is right to - the roster
                // is keyed by name, and one reference cannot be two children.
                // But a refusal the player only discovers by reading snkin.log
                // is indistinguishable from a button that does not work, which
                // is how the first adoption attempt read.
                //
                // Checked against the STORE, which is the same document Papyrus
                // refuses from. Hidden rows are skipped here exactly as they are
                // there: a tombstoned record is restored, not re-adopted, and
                // the Papyrus side says so with the row number.
                const auto aimedId = static_cast<std::int32_t>(aimed->GetFormID());
                const std::string aimedName = aimed->GetDisplayFullName();
                const Store::Child* already = nullptr;
                const Store::Child* sameName = nullptr;
                for (const auto& c : Store::Children()) {
                    if (c.refId == aimedId) {
                        already = &c;
                    } else if (c.name == aimedName) {
                        sameName = &c;
                    }
                }

                // A FORGOTTEN RECORD STILL OWNS THIS ACTOR. Papyrus refuses to
                // adopt them a second time, rightly - the old record keeps its
                // index - but the panel skips forgotten rows, so the button
                // used to look live and then do nothing. Offer the restore.
                const Store::Child* forgotten = nullptr;
                for (const auto& c : Store::Forgotten()) {
                    if (c.refId == aimedId) {
                        forgotten = &c;
                    }
                }

                const char* why = nullptr;
                if (forgotten) {
                    why = "forgotten earlier";
                } else if (already) {
                    why = "already on the roster as your child";
                } else if (sameName) {
                    why = "a different child on the roster already has this name";
                }

                if (why) ImGui::BeginDisabled();
                const std::string label = std::string("Add ") + aimedName + " as my child";
                if (ImGui::Button(label.c_str())) {
                    PapyrusBridge::AdoptChildAs(aimedId, kAdoptStageValues[g_adoptStage], g_adoptKind);
                    NoteWrite();
                }
                if (why) ImGui::EndDisabled();
                ImGui::SameLine();
                if (forgotten) {
                    if (ImGui::Button("Restore their record")) {
                        PapyrusBridge::RestoreChildAt(forgotten->index);
                        NoteWrite();
                    }
                    ImGui::SameLine();
                    ImGui::TextDisabled("(%s - row %d)", why, forgotten->index);
                } else if (why && already) {
                    ImGui::TextDisabled("(%s - row %d)", why, already->index);
                } else if (why) {
                    ImGui::TextDisabled("(%s - rename one of them first)", why);
                } else {
                    ImGui::TextDisabled("(under your crosshair)");
                }
            } else {
                ImGui::TextDisabled(
                    "Nobody under your crosshair - look at the child before opening this "
                    "panel, or enter their FormID below.");
            }

            // The FormID route stays for a child who is three holds away, and
            // as the answer when the crosshair pick is empty.
            ImGui::SetNextItemWidth(90.0f);
            ImGui::InputTextWithHint("##adoptid", "FormID", g_adoptHex, sizeof(g_adoptHex),
                                     ImGuiInputTextFlags_CharsHexadecimal);
            ImGui::SameLine();
            const bool ok = g_adoptHex[0] != '\0';
            if (!ok) ImGui::BeginDisabled();
            if (ImGui::Button("Record as my child")) {
                const char* s = g_adoptHex;
                if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) s += 2;
                // Through uint32 and back, like every other FormID this panel
                // parses: Papyrus has no unsigned type, so 0xFF... must arrive
                // negative rather than overflowing into nothing.
                const auto id = static_cast<std::int32_t>(
                    static_cast<std::uint32_t>(std::strtoul(s, nullptr, 16)));
                PapyrusBridge::AdoptChildAs(id, kAdoptStageValues[g_adoptStage], g_adoptKind);
                g_adoptHex[0] = '\0';
                NoteWrite();
            }
            if (!ok) ImGui::EndDisabled();
            ImGui::Separator();
        }

        // Two-step guard for Start over. A flag, like the bulk move: it acts
        // on everything rather than on a row.
        bool g_resetConfirm = false;

        void DrawForgotten() {
            const auto& gone = Store::Forgotten();
            if (gone.empty()) {
                return;
            }
            const std::string header = "Forgotten records (" + std::to_string(gone.size()) + ")";
            if (!ImGui::CollapsingHeader(header.c_str())) {
                return;
            }
            ImGui::TextWrapped(
                "Records you forgot. Restoring one brings it back to the family; set its "
                "parents again afterwards, because forgetting took them away.");
            for (const auto& c : gone) {
                ImGui::PushID(c.index);
                if (ImGui::SmallButton("Restore")) {
                    PapyrusBridge::RestoreChildAt(c.index);
                    NoteWrite();
                }
                ImGui::SameLine();
                ImGui::Text("%s  (row %d)", c.name.c_str(), c.index);
                ImGui::PopID();
            }
        }

        // START OVER. For a store that has gone wrong in ways no single row
        // explains - or a player who simply wants Kinship fresh on this save.
        //
        // In the game, not by deleting a file: since 1.11 every save carries
        // its own copy of the store and writes it back on load, so deleting
        // the JSON undoes nothing. Emptying the store here and then saving is
        // the only reset that sticks.
        // THE READ API, ASKED AS INTELENGINE WILL (1.13 dev builds). Logs
        // FamilyOf for whoever was in the crosshair, on this thread and on a
        // worker thread; the two answers must match.
        void DrawApiProbe() {
            if (!ImGui::CollapsingHeader("Read API test (dev build)")) {
                return;
            }
            RE::Actor* aimed = nullptr;
            if (auto* pick = RE::CrosshairPickData::GetSingleton()) {
                if (auto handle = pick->GetActiveTarget(); handle) {
                    if (auto ref = handle.get()) {
                        aimed = ref->As<RE::Actor>();
                    }
                }
            }
            if (!aimed) {
                aimed = RE::PlayerCharacter::GetSingleton();
            }
            ImGui::Text("FamilyOf: %s", aimed ? aimed->GetDisplayFullName() : "nobody");
            if (aimed && ImGui::Button("Log their family")) {
                const auto id = aimed->GetFormID();
                const auto ask = [id]() {
                    const auto need = Family::FamilyOf(id, nullptr, 0);
                    std::string text(need, '\0');
                    Family::FamilyOf(id, text.data(), need);
                    text.resize(need ? need - 1 : 0);
                    return text;
                };
                const auto here = ask();
                SKSE::log::info("FamilyOf {:08X}: {}", id, here);
                std::thread([ask, here, id]() {
                    const auto there = ask();
                    SKSE::log::info("FamilyOf {:08X} from a worker thread: {}", id,
                                    there == here ? "the same answer" : "A DIFFERENT ANSWER: " + there);
                }).detach();
            }
        }

        void DrawReset() {
            if (!ImGui::CollapsingHeader("Start over")) {
                return;
            }
            ImGui::TextWrapped(
                "Erases every Kinship record for this playthrough: children, parents, "
                "stages and homes. Children and adults already in the world stay there, "
                "but Kinship stops treating them as family. Fertility Mode's own records "
                "are not touched, so a child it still holds can be picked up again on "
                "the next check.\n\n"
                "A copy of the records is kept next to them, named .before-reset with the "
                "date. Save your game afterwards so the reset is kept.");
            if (g_resetConfirm) {
                if (ImGui::Button("Really? Erase every record")) {
                    PapyrusBridge::ResetAllRecords();
                    g_resetConfirm = false;
                    NoteWrite();
                }
                ImGui::SameLine();
                if (ImGui::Button("No##reset")) {
                    g_resetConfirm = false;
                }
            } else if (ImGui::Button("Erase all Kinship records")) {
                g_resetConfirm = true;
            }
        }

        void DrawUnresolvedQueue() {
            const auto pending = Store::Unresolved();
            if (pending.empty()) {
                return;
            }

            // Led with, and coloured, because it is the only part of this panel
            // that is a QUESTION the game is waiting on rather than a record to
            // read. Everything else can be browsed at leisure.
            ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1.0f, 0.75f, 0.3f, 1.0f));
            ImGui::Text("%d child%s waiting on a mother", static_cast<int>(pending.size()),
                        pending.size() == 1 ? "" : "ren");
            ImGui::PopStyleColor();
            ImGui::TextWrapped(
                "Two mothers whose babies matured in the same moment cannot be told apart, "
                "so the birth was recorded with a shortlist instead of a guess. Pick who bore each child.");
            ImGui::Separator();

            for (const auto* child : pending) {
                ImGui::PushID(child->index);
                ImGui::Text("%s", child->name.c_str());
                ImGui::SameLine();
                for (std::size_t i = 0; i < child->candidateIds.size(); ++i) {
                    const char* who = i < child->candidateNames.size()
                                          ? child->candidateNames[i].c_str()
                                          : "(unnamed)";
                    ImGui::SameLine();
                    if (ImGui::SmallButton(who)) {
                        PapyrusBridge::SetParentById(child->name, child->candidateIds[i], 0);
                        NoteWrite();
                    }
                }
                ImGui::PopID();
            }
            ImGui::Spacing();
        }

        // EVERY RECORDED DECISION IS EDITABLE, not just unanswered ones.
        //
        // The first version of this panel only offered buttons for children
        // with no mother, and cleared the shortlist the moment one was chosen.
        // A single misclick then put Yrsa on the wrong mother with no way back:
        // the information needed to correct the mistake had been deleted BY the
        // mistake. Assignments are now kept alongside their alternatives, and
        // anything set can be changed or cleared.
        // ---- inline row editing -------------------------------------------
        //
        // STAGED, NOT IMMEDIATE. The first version wrote on every click, so a
        // misclick was already committed before you noticed - which is how Yrsa
        // ended up on the wrong mother. Selecting now only stages a value;
        // nothing reaches the store until Save, and Cancel discards.
        //
        // NOTHING HERE NEEDS THE ACTOR LOADED. Assignment goes through
        // SetParentByIdStatic, which resolves the FormID with Game.GetFormEx -
        // that works for an NPC on the far side of Skyrim, asleep in a cell
        // nobody has visited. The crosshair is for introducing someone the
        // store has never heard of, not for editing.
        int g_editIndex = -1;              // roster index being edited, -1 = none
        std::int32_t g_editMother = 0;
        std::int32_t g_editFather = 0;
        int g_editMotherKind = 1;   // 1 by birth, 2 adoptive
        int g_editFatherKind = 1;
        int g_editStage = -1;
        char g_editName[64] = "";   // the child's name, editable in the row
        // Row index awaiting a second click before a body is spawned. -1 = none.
        int g_spawnConfirm = -1;
        // Two-step guard for Forget, held per row. Separate from the others so
        // an open confirmation on one action cannot be answered by clicking a
        // different one.
        int g_forgetConfirm = -1;
        // Two-step guard for the bulk move. Separate from g_spawnConfirm, which
        // is per-row and holds a child index rather than a flag.
        bool g_sendAllConfirm = false;

        // 0..5, matching SNKin_Bridge.StageName. Kept here rather than derived
        // so the panel cannot drift out of step with the Papyrus names.
        constexpr const char* kStageNames[] = {
            "newborn", "infant", "toddler", "child", "adolescent", "adult"
        };
        const char* StageLabel(int aStage) {
            if (aStage < 0 || aStage > 5) {
                return "-";
            }
            return kStageNames[aStage];
        }
        char g_motherHex[16] = "";
        char g_fatherHex[16] = "";
        char g_personFilter[96] = "";

        const char* NameForId(std::int32_t aId, const char* aFallback) {
            if (aId == 0) return (aFallback && *aFallback) ? aFallback : "(unknown)";
            for (const auto& p : Store::People()) {
                if (p.id == aId) return p.name.c_str();
            }
            // Recorded but not in the roster: show the stored NAME rather than
            // a placeholder, so the combo still reads as the current value.
            return (aFallback && *aFallback) ? aFallback : "(not in roster)";
        }

        std::int32_t IdForName(const std::string& aName) {
            if (aName.empty()) return 0;
            for (const auto& p : Store::People()) {
                if (_stricmp(p.name.c_str(), aName.c_str()) == 0) return p.id;
            }
            return 0;
        }

        // One dropdown, populated ONLY from our own roster. Never from FMR's
        // tracked list, which is pruned within game hours of a birth maturing
        // and took Camilla, Ganna, Danica and Nilsine with it.
        // aWantSex: 1 for a mother, 0 for a father. Entries whose sex is unknown
        // (-1) are ALWAYS offered - an old roster entry we could not resolve
        // should never become unselectable just because we failed to look it up.
        void DrawParentCombo(const char* aLabel, int aWantSex, const char* aCurrentName,
                             std::int32_t& aStaged, char* aHexBuf, std::size_t aHexLen) {
            ImGui::PushID(aLabel);
            ImGui::SetNextItemWidth(150.0f);
            if (ImGui::BeginCombo("##pick", NameForId(aStaged, aCurrentName))) {
                ImGui::SetNextItemWidth(-1.0f);
                ImGui::InputTextWithHint("##f", "filter", g_personFilter, sizeof(g_personFilter));

                if (ImGui::Selectable("(unknown)", aStaged == 0)) {
                    aStaged = 0;
                }
                for (const auto& p : Store::People()) {
                    if (p.sex != -1 && p.sex != aWantSex) {
                        continue;
                    }
                    if (g_personFilter[0] != '\0') {
                        std::string h = p.name, n = g_personFilter;
                        for (auto& ch : h) ch = static_cast<char>(::tolower(ch));
                        for (auto& ch : n) ch = static_cast<char>(::tolower(ch));
                        if (h.find(n) == std::string::npos) continue;
                    }
                    ImGui::PushID(p.id);
                    if (ImGui::Selectable(p.name.c_str(), aStaged == p.id)) {
                        aStaged = p.id;
                    }
                    ImGui::PopID();
                }
                ImGui::EndCombo();
            }

            // Escape hatch for anyone the roster has never seen - type a
            // reference FormID and press Enter. Without it the panel could only
            // offer people it already knows, and a brand new NPC would still
            // force a trip across Skyrim to use the crosshair.
            ImGui::SameLine();
            // 92, not 70: at 70 the hint rendered as "FormIt" - a clipped word
            // reads as a broken label rather than as a prompt, and this box is
            // the one control in the panel nobody would guess the purpose of.
            ImGui::SetNextItemWidth(92.0f);
            if (ImGui::InputTextWithHint("##hex", "FormID", aHexBuf, aHexLen,
                                         ImGuiInputTextFlags_CharsHexadecimal |
                                         ImGuiInputTextFlags_EnterReturnsTrue)) {
                const char* s = aHexBuf;
                if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) s += 2;
                if (*s) {
                    // Parsed unsigned then reinterpreted signed: Papyrus has no
                    // unsigned type, so 0xFE21C812 must travel as -31307758.
                    const auto u = static_cast<std::uint32_t>(std::strtoul(s, nullptr, 16));
                    aStaged = static_cast<std::int32_t>(u);
                }
            }
            ImGui::PopID();
        }

        // By birth or adoptive, under a parent slot being edited (1.12.1).
        void DrawKindCombo(const char* aId, int& aKind) {
            static const char* const kKinds[] = { "by birth", "adoptive" };
            int pick = aKind == 2 ? 1 : 0;
            ImGui::PushID(aId);
            ImGui::SetNextItemWidth(150.0f);
            if (ImGui::Combo("##kind", &pick, kKinds, 2)) {
                aKind = pick == 1 ? 2 : 1;
            }
            if (ImGui::IsItemHovered()) {
                ImGui::BeginTooltip();
                ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                ImGui::TextUnformatted(
                    "Whether this parent bore or fathered the child, or took them in. "
                    "Both bios say it: the child's, and this parent's.");
                ImGui::PopTextWrapPos();
                ImGui::EndTooltip();
            }
            ImGui::PopID();
        }

        // THE GAME'S OWN ANSWER for an empty slot (1.12.1). A child already in
        // the world can have parents in the plugins' relationship records -
        // Mila Valentia is Carlotta's daughter in Skyrim.esm - and a record
        // added before 1.12.1 never asked. Shown only while the slot is empty,
        // and only staged: Save commits it like any other choice.
        void DrawGameParent(const char* aId, const Store::Child& aChild, int aSex,
                            std::int32_t& aStaged, int& aKind) {
            if (aStaged != 0 || !aChild.hasBody) {
                return;
            }
            auto* kid = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(aChild.refId));
            auto* parent = Kin::GameParentOf(kid, aSex);
            if (!parent || parent == RE::PlayerCharacter::GetSingleton()) {
                return;
            }
            ImGui::PushID(aId);
            const std::string label = std::string("Use ") + parent->GetDisplayFullName();
            if (ImGui::SmallButton(label.c_str())) {
                aStaged = static_cast<std::int32_t>(parent->GetFormID());
                aKind = 1;
            }
            if (ImGui::IsItemHovered()) {
                ImGui::SetTooltip("The game's own family records name them as this child's parent.");
            }
            ImGui::PopID();
        }

        // One parent slot: a filterable list of everyone we know, plus Clear.
        //
        // The list is OUR roster, not FMR's. Sourcing it from FMR's tracked
        // actors is what made Camilla, Ganna, Danica and Nilsine unpickable
        // once FMR pruned them - within game hours of their children maturing.
        // Ours only ever grows.

        void BeginEdit(const Store::Child& aChild) {
            g_editIndex = aChild.index;
            g_editMother = aChild.motherId;
            g_editFather = aChild.fatherId;
            g_editMotherKind = aChild.motherKind;
            g_editFatherKind = aChild.fatherKind;

            // PRESELECT THE CURRENT VALUE even when only a NAME was recorded.
            //
            // Older records carry a parent's name with no FormID - every father
            // predating the fatherId fix is "Haruk" with an id of 0 - so the
            // dropdown opened on "(unknown)" for a parent that plainly is known.
            // Resolving the name against the roster makes the combo default to
            // what is actually recorded, and leaves it at 0 only when the parent
            // genuinely is unset.
            if (g_editMother == 0) {
                g_editMother = IdForName(aChild.motherName);
            }
            if (g_editFather == 0) {
                g_editFather = IdForName(aChild.fatherName);
            }
            g_editStage = aChild.stage;
            // Seeded with the current name, so an untouched Save dispatches
            // nothing and the player edits rather than retypes.
            std::strncpy(g_editName, aChild.name.c_str(), sizeof(g_editName) - 1);
            g_editName[sizeof(g_editName) - 1] = '\0';
            g_motherHex[0] = '\0';
            g_fatherHex[0] = '\0';
            g_personFilter[0] = '\0';
        }

        // Commits both slots. Only what actually CHANGED is dispatched, so
        // saving an untouched row is a no-op rather than a pile of redundant
        // writes and log lines.
        void SaveEdit(const Store::Child& aChild) {
            // BOTH SLOTS IN ONE DISPATCH (1.12.1). Moving the player from
            // father to mother needs the father cleared before the mother is
            // set, and as two dispatches the mother went first and was refused.
            const bool motherChanged = g_editMother != aChild.motherId;
            const bool fatherChanged = g_editFather != aChild.fatherId;
            const bool kindsChanged = g_editMotherKind != aChild.motherKind ||
                                      g_editFatherKind != aChild.fatherKind;
            if (motherChanged || fatherChanged || kindsChanged) {
                PapyrusBridge::EditParentsAt(aChild.index, g_editMother, g_editFather,
                                             g_editMotherKind, g_editFatherKind,
                                             motherChanged, fatherChanged);
            }
            // ONLY ON A REAL CHANGE. Sending the current value back would still
            // re-plant the stage and reset the aging stamp, quietly restarting
            // the child's progress through a stage every time anyone opened the
            // row and saved without touching it.
            if (g_editStage != aChild.stage && g_editStage >= 0) {
                PapyrusBridge::SetChildStage(aChild.name, g_editStage);
            }
            // LAST, because every call above addresses the child BY NAME. Rename
            // first and those would be looking for a child that no longer exists
            // under that name, and would silently do nothing.
            if (g_editName[0] != '\0' && aChild.name != g_editName) {
                PapyrusBridge::RenameChild(aChild.name, g_editName);
            }
            g_editIndex = -1;
            NoteWrite();
        }

        void DrawTable() {
            constexpr auto flags = ImGuiTableFlags_Borders | ImGuiTableFlags_RowBg |
                                   ImGuiTableFlags_ScrollY | ImGuiTableFlags_Resizable;
            if (!ImGui::BeginTable("kinship", 8, flags, ImVec2(0.0f, 420.0f))) {
                return;
            }
            // THE ROSTER INDEX, SHOWN. It is the record's real key - Forget
            // acts on it, the log prints it, and two rows can legitimately
            // carry the same name, at which point the number is the only thing
            // that tells them apart. Narrow and fixed so it never competes with
            // the name for width.
            ImGui::TableSetupColumn("#", ImGuiTableColumnFlags_WidthFixed, 34.0f);
            ImGui::TableSetupColumn("Child");
            ImGui::TableSetupColumn("Relation");
            ImGui::TableSetupColumn("Mother");
            ImGui::TableSetupColumn("Father");
            ImGui::TableSetupColumn("Stage");
            ImGui::TableSetupColumn("Home");
            ImGui::TableSetupColumn("Edit");
            ImGui::TableSetupScrollFreeze(0, 1);
            ImGui::TableHeadersRow();

            for (const auto& c : Store::Children()) {
                if (!Matches(c)) {
                    continue;
                }
                const bool editing = (g_editIndex == c.index);
                ImGui::PushID(c.index);
                ImGui::TableNextRow();

                ImGui::TableNextColumn();
                ImGui::TextDisabled("%d", c.index);

                // THE ONE FIELD THAT HAD NO EDITOR until a child arrived that
                // the naming prompt had missed - "(unnamed 11)", with mother,
                // father and stage all correctable and the name not.
                ImGui::TableNextColumn();
                if (editing) {
                    ImGui::SetNextItemWidth(-FLT_MIN);
                    ImGui::InputText("##name", g_editName, sizeof(g_editName));
                } else if (c.needsName) {
                    // A CLAIMED BIRTH WAITING FOR ITS PROMPT, not a failure.
                    //
                    // The naming box does not open during combat, a menu or an
                    // OStim scene, so a record can legitimately sit here with a
                    // placeholder name and only half its fields written. That
                    // state got reported as a bug twice, both times correctly
                    // observed and both times working as designed - because
                    // nothing on screen said it was a queue.
                    ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1.0f, 0.75f, 0.3f, 1.0f));
                    ImGui::TextUnformatted("awaiting name");
                    ImGui::PopStyleColor();
                    if (ImGui::IsItemHovered()) {
                        ImGui::BeginTooltip();
                        ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                        ImGui::Text(
                            "This birth is recorded as %s and is waiting to be named.\n\n"
                            "The prompt opens as soon as you are out of combat, out of "
                            "menus and not in a scene - it will not interrupt any of "
                            "those. Until then the record is still being filled in, so "
                            "the stage and home may be blank.\n\n"
                            "You can also just name them here with Edit.",
                            c.name.c_str());
                        ImGui::PopTextWrapPos();
                        ImGui::EndTooltip();
                    }
                } else {
                    ImGui::Text("%s", c.name.c_str());
                    // WHY THE ROW IS MARKED AT ALL: it is the difference between
                    // a child this mod recorded a birth for and one the player
                    // took in, and nothing else in the row shows it - the
                    // parentage reads the same either way, which is precisely
                    // what the prompt must NOT do.
                    if (c.TakenInByAll()) {
                        ImGui::SameLine();
                        ImGui::TextDisabled("(adopted)");
                        if (ImGui::IsItemHovered()) {
                            ImGui::BeginTooltip();
                            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                            ImGui::TextUnformatted(
                                "Taken in rather than born. Kinship keeps their record, ages "
                                "them through the life stages and sends them home exactly "
                                "like any other child.\n\n"
                                "Their bio says they were taken in rather than borne, so "
                                "nothing claims a birth that did not happen.\n\n"
                                "Whichever mod adopted them may also have an opinion about "
                                "where they live - an adoption holds a child in a quest "
                                "alias, and alias packages outrank ours - so if they walk "
                                "back somewhere else, that is who moved them.");
                            ImGui::PopTextWrapPos();
                            ImGui::EndTooltip();
                        }
                    }
                }
                ImGui::TableNextColumn();
                ImGui::TextUnformatted(c.gender.empty() ? "-" : c.gender.c_str());

                // An unknown parent is rendered as UNKNOWN, never blank. The
                // whole design refuses to guess a parent, so the interface
                // should show that refusal as a fact rather than as an empty
                // cell that reads like a rendering bug.
                ImGui::TableNextColumn();
                if (editing) {
                    DrawParentCombo("mother", 1, c.motherName.c_str(), g_editMother, g_motherHex, sizeof(g_motherHex));
                    DrawKindCombo("motherkind", g_editMotherKind);
                    DrawGameParent("mothergame", c, 1, g_editMother, g_editMotherKind);
                } else if (c.motherName.empty()) {
                    ImGui::TextDisabled("unknown");
                } else {
                    ImGui::Text("%s", c.motherName.c_str());
                    if (c.motherKind == 2) {
                        ImGui::SameLine();
                        ImGui::TextDisabled("(adoptive)");
                    }
                }

                ImGui::TableNextColumn();
                if (editing) {
                    DrawParentCombo("father", 0, c.fatherName.c_str(), g_editFather, g_fatherHex, sizeof(g_fatherHex));
                    DrawKindCombo("fatherkind", g_editFatherKind);
                    DrawGameParent("fathergame", c, 0, g_editFather, g_editFatherKind);
                } else if (c.fatherName.empty()) {
                    ImGui::TextDisabled("unknown");
                } else {
                    ImGui::Text("%s", c.fatherName.c_str());
                    if (c.fatherKind == 2) {
                        ImGui::SameLine();
                        ImGui::TextDisabled("(adoptive)");
                    }
                }

                // LIFE STAGE. The setting text and the runtime warning both
                // tell players to correct a stage here, which was a promise
                // with nothing behind it until now: a backfilled child is a
                // GUESS, because its recorded birth date is when this mod first
                // saw it rather than when it was born.
                ImGui::TableNextColumn();
                if (editing && c.stage >= 0) {
                    ImGui::SetNextItemWidth(-FLT_MIN);
                    if (ImGui::BeginCombo("##stage", StageLabel(g_editStage))) {
                        for (int s = 0; s <= 5; ++s) {
                            if (ImGui::Selectable(kStageNames[s], g_editStage == s)) {
                                g_editStage = s;
                            }
                        }
                        ImGui::EndCombo();
                    }
                } else if (c.stage < 0) {
                    // Not "newborn". Stages are off, or the sweep has not
                    // reached this child - either way we do not know, and
                    // guessing the youngest would be wrong for most of a roster.
                    ImGui::TextDisabled("-");
                } else {
                    ImGui::TextUnformatted(StageLabel(c.stage));
                }

                // WHERE THEY LIVE, AND LOUDLY WHEN THEY DO NOT.
                //
                // A child with no home is the case worth surfacing: "Send home"
                // silently declines for those, and without a column saying so
                // the button simply appears not to work. It happened on the live
                // save - one child whose mother had no home recorded either, and
                // nothing on screen explained why she stayed put.
                //
                // Read-only. The home belongs to SeverActions; this is a view of
                // it, copied into the store by the Papyrus side because the panel
                // cannot reach the co-save.
                ImGui::TableNextColumn();
                if (!c.hasBody) {
                    // No actor means nothing to ask about - not the same as
                    // having no home, and worth distinguishing.
                    ImGui::TextDisabled("-");
                } else if (c.home.empty()) {
                    ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1.0f, 0.65f, 0.35f, 1.0f));
                    ImGui::TextUnformatted("none");
                    ImGui::PopStyleColor();
                    if (ImGui::IsItemHovered()) {
                        ImGui::BeginTooltip();
                        ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                        ImGui::TextUnformatted(
                            "No home is recorded for this child, so \"Send home\" has "
                            "nowhere to send them.\n\n"
                            "They inherit their mother's when she has one. If she has "
                            "none either, give her a home in SeverActions and press "
                            "\"Send home\" again.");
                        ImGui::PopTextWrapPos();
                        ImGui::EndTooltip();
                    }
                } else {
                    ImGui::TextUnformatted(c.home.c_str());
                }

                ImGui::TableNextColumn();
                if (editing) {
                    if (ImGui::SmallButton("Save")) {
                        SaveEdit(c);
                    }
                    ImGui::SameLine();
                    if (ImGui::SmallButton("Cancel")) {
                        g_editIndex = -1;   // discard; nothing was written
                    }
                } else {
                    if (ImGui::SmallButton("Edit")) {
                        BeginEdit(c);
                    }
                    // GIVE A BODY TO A CHILD THAT HAS NONE.
                    //
                    // Fertility Mode names a child and then waits for the player
                    // to send it to training or adopt it. Do neither and it stays
                    // a record forever - adoption is capped at two, and training
                    // is a one-way trip to adulthood. Thirty-six children were in
                    // that state on the save this was written for.
                    //
                    // Newborns and infants are excluded: they have no body in
                    // this model at all, and the Papyrus side refuses them too.
                    // stage < 0 means stages are off, and then there is no age to
                    // object to.
                    // BRING A CHILD THAT HAS A BODY TO THE PLAYER.
                    //
                    // The exact complement of the button below: that one exists
                    // because a child has no actor, this one because it has one
                    // and nobody knows where. A child is placed beside its
                    // mother or wherever the player stood, and then it is simply
                    // gone - not findable in the SkyrimNet UI either, because a
                    // spawned child is registered under Fertility Mode's base
                    // actor name until a character record is authored for it,
                    // and authoring one requires the actor in the crosshair.
                    //
                    // No confirmation step. Moving an existing reference is
                    // reversible by walking away, unlike placing a new NPC.
                    if (c.hasBody) {
                        ImGui::SameLine();
                        // EACH TOOLTIP IMMEDIATELY AFTER ITS OWN BUTTON.
                        //
                        // IsItemHovered reads the LAST SUBMITTED item, so a
                        // tooltip written further down does not belong to the
                        // button it was written for. Adding "Send home" between
                        // Summon and Summon's tooltip silently gave "Send home"
                        // BOTH tooltips and Summon none - the same trap caught
                        // once already on the "Give a body" button, and it is
                        // invisible in the source unless the order is read as
                        // strictly sequential, which is what ImGui is.
                        if (ImGui::SmallButton("Summon")) {
                            PapyrusBridge::SummonChild(c.name);
                            NoteWrite();
                        }
                        if (ImGui::IsItemHovered()) {
                            ImGui::BeginTooltip();
                            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                            ImGui::TextUnformatted(
                                "Bring this child to you. Moves the actor that already "
                                "exists - it never creates a second one, which is what "
                                "the console's PlaceAtMe would do.\n\n"
                                "Use this to get a child in front of you so SkyrimNet's "
                                "bio hotkey can author their character record. Until that "
                                "happens they are registered under Fertility Mode's "
                                "generic child name rather than their own.");
                            ImGui::PopTextWrapPos();
                            ImGui::EndTooltip();
                        }
                        ImGui::SameLine();
                        if (ImGui::SmallButton("Send home")) {
                            PapyrusBridge::SendChildHome(c.name);
                            NoteWrite();
                        }
                        // IMMEDIATELY AFTER ITS OWN BUTTON. IsItemHovered reads
                        // the LAST SUBMITTED item, and this tooltip used to sit
                        // below the Var07 experiment - so it described "Send
                        // home" while hovering over a different button entirely.
                        // Third time this file has made that mistake.
                        if (ImGui::IsItemHovered()) {
                            ImGui::BeginTooltip();
                            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                            ImGui::TextUnformatted(
                                "Move this child to the home they are already recorded "
                                "as living in - inheriting their mother's if they have "
                                "none yet.\n\n"
                                "A child is placed wherever you were standing when it "
                                "got a body, and nothing has ever moved it since. This "
                                "puts it where it belongs without escorting it there.");
                            ImGui::PopTextWrapPos();
                            ImGui::EndTooltip();
                        }
                        // SET HOME HERE.
                        //
                        // Offered on every child with a body, not only the
                        // homeless ones: correcting a home is as ordinary as
                        // setting one, and a player who has walked somewhere to
                        // say "here" should not have to clear the old value
                        // first.
                        //
                        // This is also the ONLY route to a home for a player
                        // without SeverActions, which is where every other home
                        // in this mod comes from.
                        ImGui::SameLine();
                        if (ImGui::SmallButton("Set home here")) {
                            PapyrusBridge::SetHomeHere(c.name);
                            NoteWrite();
                        }
                        if (ImGui::IsItemHovered()) {
                            ImGui::BeginTooltip();
                            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 30.0f);
                            ImGui::TextUnformatted(
                                "Record where you are standing right now as this "
                                "child's home, and send them there.\n\n"
                                "Stand inside the room you want them to live in. "
                                "A home is ultimately a marker, and one can only "
                                "be placed in a cell that is loaded - which is why "
                                "you have to be there, and why SeverActions asks "
                                "the same.\n\n"
                                "A home set this way is kept: the usual sweep stops "
                                "overwriting it from SeverActions, and it works with "
                                "SeverActions not installed at all.");
                            ImGui::PopTextWrapPos();
                            ImGui::EndTooltip();
                        }
                    }
                    if (!c.hasBody && !c.departed && (c.stage < 0 || c.stage >= 2)) {
                        ImGui::SameLine();
                        if (g_spawnConfirm == c.index) {
                            // TWO STEPS, because this puts an NPC into the world
                            // and there is no undo button for that in this panel.
                            if (ImGui::SmallButton("Really?")) {
                                PapyrusBridge::SpawnChildBody(c.name);
                                g_spawnConfirm = -1;
                                NoteWrite();
                            }
                            ImGui::SameLine();
                            if (ImGui::SmallButton("No")) {
                                g_spawnConfirm = -1;
                            }
                        } else {
                            if (ImGui::SmallButton("Give a body")) {
                                g_spawnConfirm = c.index;
                            }
                            // SAY WHY THE BUTTON IS HERE.
                            //
                            // Without this the button reads as a defect - a child
                            // is old enough to walk around and the panel is
                            // offering to fix something, with no indication of
                            // what went wrong or whether anything did. Usually
                            // nothing did: Fertility Mode simply never spawns a
                            // child it has named, and that is the expected state
                            // for most of a roster.
                            //
                            // The two cases need different answers, which is why
                            // Store carries `owned` at all.
                            //
                            // INSIDE this branch, not after the chain. IsItemHovered
                            // reads the LAST SUBMITTED item, so left below the
                            // if/else it would describe the "No" button whenever a
                            // confirmation was open.
                            if (ImGui::IsItemHovered()) {
                                ImGui::BeginTooltip();
                                ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                                if (c.owned) {
                                    ImGui::TextUnformatted(
                                        "This mod is running this childhood and gives this "
                                        "child a body by itself once it reaches toddler. "
                                        "Nothing is wrong; the button is here if you would "
                                        "rather not wait.");
                                } else {
                                    ImGui::TextUnformatted(
                                        "Nothing has gone wrong. Fertility Mode names a child "
                                        "and then waits for you to adopt it or send it to "
                                        "training. Adoption is capped at two and training goes "
                                        "straight to adulthood, so a child you do neither with "
                                        "stays a record with no actor - which is what this one "
                                        "is.\n\n"
                                        "This mod only places a body automatically for births "
                                        "it took over itself, so that switching life stages on "
                                        "does not put a crowd of children into the world at "
                                        "once. For everyone else, this button is the way.");
                                }
                                ImGui::PopTextWrapPos();
                                ImGui::EndTooltip();
                            }
                        }
                    }

                    // FORGET. Tombstones the row: hidden here, unlinked from
                    // both parents, no longer the player's child to anything
                    // that reads the store.
                    //
                    // BY INDEX. Two rows can carry the same name - a save
                    // loaded from before a birth, then the birth again, leaves
                    // one record per timeline - and every by-name lookup
                    // returns the first, so a by-name Forget would hide the
                    // wrong row whenever it mattered most.
                    ImGui::SameLine();
                    if (g_forgetConfirm == c.index) {
                        if (ImGui::SmallButton("Really? Forget")) {
                            PapyrusBridge::ForgetChildAt(c.index);
                            g_forgetConfirm = -1;
                            NoteWrite();
                        }
                        ImGui::SameLine();
                        if (ImGui::SmallButton("No##forget")) {
                            g_forgetConfirm = -1;
                        }
                    } else {
                        if (ImGui::SmallButton("Forget")) {
                            g_forgetConfirm = c.index;
                        }
                        if (ImGui::IsItemHovered()) {
                            ImGui::BeginTooltip();
                            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 28.0f);
                            ImGui::TextUnformatted(
                                "Removes this record from the family: hidden here, dropped "
                                "from both parents' bios, and no longer counted as the "
                                "player's child.\n\n"
                                "For a record that should not be there, such as a birth "
                                "recorded twice after loading an older save. Two records "
                                "can share a name, which is why this acts on the row "
                                "rather than the name.\n\n"
                                "Reversible: forgotten records are listed under "
                                "\"Forgotten records\" below, each with a Restore button.");
                            ImGui::PopTextWrapPos();
                            ImGui::EndTooltip();
                        }
                    }
                }
                ImGui::PopID();
            }
            ImGui::EndTable();
        }
    }

    void __stdcall Render() {
        if (g_refreshAt > 0.0f && ImGui::GetTime() >= g_refreshAt) {
            g_refreshAt = 0.0f;
            Store::Reload();
        } else {
            Store::RefreshIfChanged();
        }

        if (!Store::Loaded()) {
            ImGui::TextWrapped("No kinship store yet: %s", Store::LastError().c_str());
            ImGui::TextWrapped(
                "This is normal before the first birth is recorded. The store is created by the "
                "Papyrus half of the mod, not by this panel.");
            return;
        }

        if (!PapyrusBridge::IsAvailable()) {
            // Read-only rather than offering buttons that queue calls into a VM
            // that will never run them.
            ImGui::TextDisabled("Papyrus bridge unavailable - showing records read-only.");
            ImGui::Separator();
        }

        ImGui::Text("%d children | schema %d", static_cast<int>(Store::Children().size()),
                    Store::SchemaVersion());
        ImGui::Separator();

        DrawTimelineWarning();
        DrawUnresolvedQueue();

        ImGui::SetNextItemWidth(240.0f);
        ImGui::InputTextWithHint("##search", "search name, mother or father", g_search, sizeof(g_search));
        ImGui::SameLine();
        ImGui::Checkbox("only unresolved", &g_onlyUnresolved);
        ImGui::SameLine();
        if (ImGui::Button("Refresh")) {
            Store::Reload();
        }
        // DIAGNOSE IS GONE. It came back in 1.8.2 to answer one question -
        // which AI package is actually running, and how far each child has
        // drifted from its anchor - and that question is answered: the linked
        // reference was not surviving the save, the re-anchor fixes it, and the
        // children sandbox. A button that dumps two log files is not something
        // to leave in front of players once the investigation it served is
        // over. SNKin_Bridge.DumpOverridesStatic stays on the Papyrus side,
        // callable through SkyrimNet's API if it is ever needed again.
        //
        // SEND EVERYONE HOME AT ONCE.
        //
        // Children placed before homes were being assigned are standing
        // wherever the player happened to be at the time - on the save this was
        // written against, a crowd of them in the middle of Whiterun. Doing it
        // one at a time is twenty-five button presses; escorting each as a
        // follower is twenty-five journeys.
        //
        // Confirmed, because it moves every child in the world at once and
        // there is no undo - though each of them can be Summoned straight back.
        ImGui::SameLine();
        if (g_sendAllConfirm) {
            if (ImGui::Button("Really? Move everyone")) {
                PapyrusBridge::SendAllChildrenHome();
                g_sendAllConfirm = false;
                NoteWrite();
            }
            ImGui::SameLine();
            if (ImGui::Button("No")) {
                g_sendAllConfirm = false;
            }
        } else if (ImGui::Button("Send all home")) {
            g_sendAllConfirm = true;
        }
        if (ImGui::IsItemHovered()) {
            ImGui::BeginTooltip();
            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 30.0f);
            ImGui::TextUnformatted(
                "Move every child that has a body to the home they are recorded "
                "as living in, inheriting their mother's where they have none.\n\n"
                "Children with no home on either side are left alone and named "
                "in the log. Where the interior cannot be resolved a child is "
                "left at the front door instead.");
            ImGui::PopTextWrapPos();
            ImGui::EndTooltip();
        }

        DrawAddChild();
        DrawAdoptChild();
        DrawTable();
        DrawForgotten();
        DrawReset();
        DrawApiProbe();

        // A recorded mother shows as a pressed green button among her
        // alternatives; click another to switch, or "clear" to unset. Nothing
        // here is a one-way door.
        //
        // Assigning an ARBITRARY parent still belongs to the Papyrus picker.
        // Choosing an NPC needs either the crosshair or Fertility Mode's
        // tracked list, and both live on the game side; duplicating them here
        // would mean a second implementation to keep honest. Shift+9 remains
        // the way to assign someone new - this panel is for seeing everything
        // at once and settling shortlists.
        ImGui::Separator();
        ImGui::TextDisabled("To assign a parent not listed above, use the in-game menu (Left Shift + 9).");
    }

    void Register() {
        if (!SKSEMenuFramework::IsInstalled()) {
            SKSE::log::warn("SKSE Menu Framework not installed - panel not registered");
            return;
        }
        SKSEMenuFramework::SetSection("SkyrimNet Kinship");
        SKSEMenuFramework::AddSectionItem("Children", Render);
        Store::Reload();
        SKSE::log::info("Kinship panel registered");
    }
}
