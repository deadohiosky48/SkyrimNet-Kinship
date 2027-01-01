Scriptname SNKin_Native Hidden
{Natives provided by SkyrimNetKinship.dll.

 THE DLL IS OPTIONAL AND THIS FILE DOES NOT CHANGE THAT. Every caller must
 verify the effect rather than assume the call landed - SetLinkedRef is checked
 with vanilla GetLinkedRef immediately afterwards - so a missing or failed
 plugin degrades the feature instead of breaking the mod.}

Function SetLinkedRef(ObjectReference akRef, ObjectReference akTarget, Keyword akKeyword) Global Native
{Links akRef to akTarget under akKeyword, the setter Papyrus never shipped.

 Pass None as akTarget to remove the link. Reading it back is GetLinkedRef,
 which is vanilla, so a link written here is indistinguishable from one placed
 in the Creation Kit.}

Race Function GetParentRace(Race akRace) Global Native
{The race a vampire race is built on, via the RACE record's armor parent
 (RNAM), or None when there is no such relationship.

 That field exists so a vampire can wear the armour of the race they were
 turned from, which means essentially every vampire race - vanilla or modded -
 points at its base. Far more reliable than matching "Vampire" in a name.}

Race Function GrownRaceFor(Race akChildRace, Actor akMother, Actor akFather, Int aiSex) Global Native
{The adult race a child grows into: the parent whose race the child's race is
 named after, else the first parent (then the player) with a usable adult race,
 else the race named like the child's without "Child". None without the DLL.}

String Function PlanGrownLook(Actor akChild, Race akRace, Int aiSex, Int aiSeed) Global Native
{Reads the child's eyes, hair colour and skin tone from the face the engine
 draws for them - their FaceGen file, else their record - and returns the adult
 they become: one of akRace's own character-creation presets (picked by aiSeed)
 with the child's colouring. Changes nothing. "" on failure, reason in the SKSE
 log.}

String Function SavedStoreName() Global Native
{The store file (JsonUtil name, no extension) the DLL put back from this save's
 co-save while it loaded; "" when the save carried no copy. Without the DLL, "".}

; FORM IDS A CHANGED LOAD ORDER MOVED (1.13.2). See SNKin_Bridge.RepairStoreIds.
; ChildPlaces: for the children in this store whose reference cannot be confirmed
; by name, every actor it could be now. RepairIds puts right every id in the store
; FILE, given the record number found on each of those actors; 0 when the file is
; unchanged, else one more than the number of ids moved, and JsonUtil has to read
; the file again. IdsNotFound: how many it could not find. StillThem: whether
; aiId is an actor of that name, asked without calling anything on them.
Form[] Function ChildPlaces(String asStore) Global Native
Int Function RepairIds(String asStore, Form[] akActors, Int[] aiRecords) Global Native
Int Function IdsNotFound() Global Native
Bool Function StillThem(Int aiId, String asName) Global Native

String Function QuestsHolding(ObjectReference akRef) Global Native
{Every running quest that has akRef in one of its aliases, as
 "Plugin.esp|EditorID" joined by commas; "" for none, or without the DLL.}

Function SetLiveStore(String asName) Global Native
{Tells the DLL which store file (JsonUtil name, no extension) belongs to the game
 that is loaded, so each save keeps a copy of that one and no other. Until this
 or a loaded copy says, saves keep none.}

String Function WithHairStyle(ActorBase akSlot, String asPlan) Global Native
{The plan with a hair style from the player's hair mods in it, picked once for
 this slot and face; vanilla hair only when no installed mod has a style for
 the race and sex. A plan whose style is still installed comes back unchanged.}

Bool Function ApplyGrownLook(ActorBase akSlot, String asPlan) Global Native
{Writes a plan from PlanGrownLook onto an adult slot record. Skyrim does not
 save this, so it is re-applied on every load.}

String Function KinOfChild(Int aiIdx) Global Native
{The player's child at roster index aiIdx: their family through their other
 parent, from the game's relationship records - grandparents and
 great-grandparents, aunts and uncles, cousins - as a fragment to put inside
 get_kinship's object: kinCount, then kin, a list of name, is and how. "" for
 none, and without the DLL.}

String Function KinOfActor(Actor akActor) Global Native
{Which of the player's children akActor is family to through the child's other
 parent (a grandmother, an uncle, a cousin), as the same fragment. "" for none.}

; The game's own record of this NPC's parent of one sex (1 female, 0 male):
; the parent's unique actor, or None when the plugins name none, or more than
; one, of that sex (1.12.1).
Actor Function GameParentOf(Actor akChild, Int aiSex) Global Native

; True when the DLL registered get_kinship, kinship_is_child and
; kinship_is_parent with SkyrimNet itself (1.12.1), so Papyrus must not.
Bool Function NativeDecoratorsActive() Global Native

Bool Function RefreshGrownBody(Actor akAdult) Global Native
{Brings a placed adult in line with its record: its race, and a fresh head if
 it is drawn already.}

Bool Function ForgetGrownLook(ActorBase akSlot) Global Native
{Drops a freed adult slot's look from the co-save, so it is not worn again on
 load. The next child given the slot writes their own.}

Function Signal(String asName, String asJson, Form akSender) Global Native
{Sends an SKSE mod event in the standard shape (1.13): asName, asJson as the
 string, 0 as the number, akSender as the sender. Heard by scripts through
 RegisterForModEvent and by other DLLs. Logged in SkyrimNetKinship.log.}

String Function UnsignedId(Int aiId) Global Native
{A form id as the contract writes it, unsigned: a 0xFF reference is negative
 in Papyrus.}

; FERTILITY MODE'S STORAGE, READ BY PROPERTY NAME (1.13). Fertility Mode 3
; Fixes and Updates ships its own _JSW_BB_Storage with properties missing or
; typed differently from Fertility Mode Reloaded's, which is the one Kinship
; compiles against. These read whichever is installed. Empty when the property
; is missing; FmStrings gives a form array's names.
Bool Function FmHas(String asProperty) Global Native
Form[] Function FmForms(String asProperty) Global Native
String[] Function FmStrings(String asProperty) Global Native

; THE NAMING BOX ON KINSHIP'S MAGELIGHT PAGE (1.13). False when the page
; cannot be shown (no Magelight, another mod's page has input, the page has not
; loaded) and the caller asks Fertility Mode's UILib instead. The answer comes
; back as SNKin_Bridge.ChildNamedStatic. The DLL reads the names file and
; offers every name of aiSex (0 male, 1 female) that is not in asTaken, grouped
; by race; the two race keys (SNKin_Bridge.RaceKey, "" when unknown) come first.
Bool Function AskChildNameUI(Int aiIndex, String asWord, String asMother, String[] asTaken, String asMotherRace, String asFatherRace, Int aiSex) Global Native

; The key that opens the Kinship window: a Windows virtual-key code (0 or less,
; none) and the name of a key to hold with it ("None", "Left Shift", ...). False
; when the key has no keyboard scan code or the modifier is not an option.
Bool Function SetWindowHotkey(Int aiVirtualKey, String asModifier) Global Native

; THE KINSHIP WINDOW (1.13): opens it on Kinship's Magelight page, with whoever
; is under the crosshair. False when it cannot be shown. Pressed while it is open, it does nothing.
Bool Function OpenKinshipUI() Global Native
