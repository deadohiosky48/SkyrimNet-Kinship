#pragma once

#include <cstdint>

// SkyrimNet Kinship's read API, for other SKSE plugins.
//
// Ask for it once SKSE has loaded every plugin (kPostLoad or later):
//
//     using Request = const void* (*)(std::uint32_t);
//     auto* dll = GetModuleHandleW(L"SkyrimNetKinship.dll");
//     auto  fn = dll ? reinterpret_cast<Request>(GetProcAddress(dll, "SNKinship_RequestApi")) : nullptr;
//     auto* api = fn ? static_cast<const SNKinship_API_V1*>(fn(1)) : nullptr;
//
// A null result means Kinship is not installed, or is older than this version
// of the interface. Read-only: nothing here changes what Kinship records.
//
// THREADS. Safe from any thread. Kinship keeps its own copy of what it reads,
// apart from its panel's, and rereads it only when the record changes.

struct SNKinship_API_V1 {
    // 1.
    std::uint32_t version;

    // The player's children whose other parent is a_parentFormId (a reference's
    // form id, as Kinship records mothers and fathers), as a JSON array, oldest
    // first:
    //
    //     [{ "name": "Lucia", "child": "daughter", "stage": 3, "adopted": false,
    //        "inWorld": true, "born": 214.5, "refId": 4278190080 }, ...]
    //
    // child: "son", "daughter" or "" when unrecorded. stage: 0 newborn to 5
    // adult; -1 when life stages are off or not yet worked out. inWorld: a
    // body is recorded for them (a child can be a record only). born: game
    // days; 0 when unrecorded. refId (1.10): the child's reference form id,
    // unsigned; 0 while they are a record only. A record removed from the
    // panel (a tombstone) is never listed.
    //
    // Writes at most a_size bytes, a terminating NUL included, into a_out, and
    // returns the size the whole answer needs, its NUL included. Call with a
    // null a_out (or a_size 0) to learn the size first; "[]" when there are
    // none or no record can be read.
    std::uint32_t (*ChildrenWith)(std::uint32_t a_parentFormId, char* a_out, std::uint32_t a_size);
};

// Version 2 (Kinship 1.10): V1, and every child of the player's, as JSON in the
// same shape as ChildrenWith's, plus their parents:
//
//     [{ "record": 3, "name": "Lucia", "child": "daughter", "stage": 3,
//        "adopted": false, "motherKind": "birth", "fatherKind": "adoptive",
//        "inWorld": true, "born": 214.5, "bornKnown": true, "mother": "Ysolde",
//        "father": "Haruk", "refId": 4278190080, "motherId": 20,
//        "fatherId": 4278190081 }, ...]
//
// record (1.13): the child's record id, the same in every read and every
// Kinship event, and kept for life - growing up changes refId, never this.
// Never 0. bornKnown: born is the day they were born. False for a child taken
// into the record by hand or in a sweep, or adopted: born is then the day it
// was recorded. motherKind, fatherKind (1.12.1): how each parent is a parent,
// "birth" or "adoptive". mother, father: as recorded, by name; "" when
// unknown. refId, motherId, fatherId (1.10): reference form ids, unsigned, 0
// when unrecorded; fields are only ever added, so a caller ignores any it does
// not know. Ask for it with SNKinship_RequestApi(2); a Kinship that predates it
// answers null, and the caller can still ask for 1.
//
// FamilyOf (1.13): everyone a_formId (a reference's form id, or a base
// actor's) is related to, from the game's own parent and child records and
// Kinship's records of the player's children together:
//
//     [{ "relation": "grandmother", "how": "Haruk's mother", "name": "Greta",
//        "id": 1234567, "record": 0, "source": "game", "adoptive": false,
//        "child": false, "stage": -1, "dead": false, "home": "" }, ...]
//
// relation: what they are to a_formId, nearest first - mother, father
// (parent), the grandparents and great-grandparents (up to four
// generations), daughter, son (child), co-parent (someone a_formId had a
// child with), the grandchildren, sister, brother (sibling), niece, nephew,
// aunt, uncle, cousin. Sexed where the sex is known. how: the step that makes
// them so, "" for parents, children and siblings. id: their reference form id,
// unsigned, 0 when there is none to name (a record only). record: their
// Kinship record id, 0 for anyone who is not one of the player's children.
// source: "kinship" when any step of the way is Kinship's record, "game"
// when it is the plugins' records alone. adoptive: a parent or child by
// adoption, from Kinship's records (the game's say nothing either way).
// child: a child now - never in danger or in romance. stage: 0 newborn to 5
// adult for the player's children, -1 for anyone else. home: where one of the
// player's children lives, "" when unrecorded. The player's own family is the
// children Kinship records and their other parents: the player has no game
// records. At most 12 per relation and 64 in all. "[]" for nobody.
//
// A KINSHIP 1.10 TO 1.12 ANSWERS 2 WITHOUT FamilyOf: its struct ends after
// AllChildren. Read FamilyOf only from Kinship 1.13 or later (SKSE's
// GetPluginInfo("SkyrimNetKinship")->version, packed as REL::Version(1, 13,
// 0).pack()). Kinship DLLs before 1.13 all report 0.1.0, which is below it.
struct SNKinship_API_V2 {
    // 2.
    std::uint32_t version;
    std::uint32_t (*ChildrenWith)(std::uint32_t a_parentFormId, char* a_out, std::uint32_t a_size);
    std::uint32_t (*AllChildren)(char* a_out, std::uint32_t a_size);
    // 1.13.
    std::uint32_t (*FamilyOf)(std::uint32_t a_formId, char* a_out, std::uint32_t a_size);
};
