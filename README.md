# SkyrimNet Kinship

Makes parentage permanent and visible to **SkyrimNet**, so a child's dialogue
knows who its parents are and a mother never forgets the child she bore —
however much time has passed. Works with **Fertility Mode Reloaded**,
**Fertility Mode v3**, and **Beeing Female NG**.

Soft dependency on the fertility mod and SkyrimNet. Without a fertility mod the
plugin loads inert and the decorator answers `known:0`; nothing errors and no
prompt breaks.

---

## The bug this fixes

A birth reached SkyrimNet only as a **memory**, and only when the player
happened to be present — e.g. *"Fastred gave birth to her baby at Riverside
Lodge. I witnessed her fear… (Importance 0.5)"*. Memories are a rolling window.
They decay, and the mother then speaks as though it never happened.

Meanwhile the children have **no persona at all**. Of 3,151 cached character
bios on this install, not one mentions the player's children or the player as a
parent. Fertility Mode renames the *reference*, not the ActorBase — Nicollette's
base is still literally `Player's Nord Mage Daughter` — and SkyrimNet keys its
bio cache off the base, so a renamed dynamic reference never gets an authored
persona.

**The permanent layer is the character bio, and nothing wrote to it.** That is
what this mod does: `0340_kinship.prompt` renders from our own store on every
single bio build, so it cannot decay and cannot be forgotten.

---

## How the birth signal is obtained

**Not** via UILib, which the original spec recommended. That route was measured
and rejected — see the header comment in `src/scripts/SNKin_Bridge.psc`:
`_JSW_BB_Utility.GenerateName` only reaches `ShowTextInput` when the MCM
"Desktop Mode" global `UseKeyboardInput == 1`. The **default** path is
`ShowVRNameMenuSimple` (a UIExtensions list), and the duplicate-name fallback is
a UIExtensions list too. A UILib listener hears nothing on a stock config.

Instead, all verified against Fertility Mode Reloaded 1.0.3 sources:

| Signal | Carries | Used for |
|---|---|---|
| `FertilityModeConception` | mother, mother name, **father name**, index | the only moment the father is reliably known |
| `FertilityModeLabor` | mother, index | who delivered, and when |
| `FMR_MotherDeath` | mother, was-pregnant, had-baby | stop watching; records are kept |
| direct reads of `_JSW_BB_Storage` | child list, `BabyAdded`, spawned child refs | pairing a new child record to the mother who delivered |

Storage is reached the same way the shipped SeverActions FM bridge reaches it:
`Game.GetFormFromFile(0x0D62, "Fertility Mode.esm") as _JSW_BB_Storage`, behind
a `Game.GetModByName` guard. That is a **proven** third-party read of FMR state,
which answers the spec's two open questions affirmatively.

### An actual bug in Fertility Mode, worth knowing about

`_JSW_BB_HandlerQuestAliasScript` **clears** `Storage.LastFather[actorIndex]`
at line 1636 and then reads it into `fatherName` at line 1655. Every child born
through the normal automatic path is therefore recorded by FMR with father
`"Unknown"`. The MCM path in `_JSW_BB_ConfigQuestScript` reads it *before*
clearing (line 3111) and is correct.

This mod does not depend on that field. It captures the father at **conception**
and only falls back to FMR's value when it is not `"Unknown"`.

---

## Failing closed

Maternity is recorded only when exactly **one** mother is awaiting a child
record. Zero or two candidates records the father and leaves the mother blank.

That is deliberate and is the single most important behaviour in the mod. A
blank mother is visible, is logged as a warning, and can be fixed with one API
call. A **wrong** mother is permanent, renders in the child's own bio as
established fact, and would never be noticed.

The prompt reflects the same principle: a child whose mother is unknown reads as
*a child who has not been told*, never as a child with no mother.

---

## Life stages (optional, off by default)

Children can age through **newborn → infant → toddler → child → adolescent →
adult** on a configurable game-day clock instead of jumping straight from birth
to grown. Off by default; turning on **Life Stages** in the SkyrimNet dashboard
enables it, and the character bio then renders a child's stage as disposition —
never as an age in years, since Skyrim has one child body for every age.

Two independent add-ons sit on top, both off by default:

- **Size Children To Their Stage** scales the actor so a toddler and an
  adolescent are told apart on sight. It scales the *child* mesh, whose
  proportions are already a child's, so it reads as younger rather than as a
  shrunken adult.
- **Take Fertility Mode's Baby Item** hands the whole childhood to this mod:
  the birth is recorded at labour, the baby item is taken so Fertility Mode
  never matures the child on its own timer, and the child gets a body at
  toddler. **Permanent per birth** — read the setting's description before
  enabling it. Fertility Mode only; Beeing Female runs its own childhood and
  this mod stays out of it.

The F1 panel corrects any child's stage, name, and parents by hand, and can
give a body to a child that Fertility Mode named but never spawned.

**A child who reaches adult grows up** — on their own, with nothing to press.
They get a real adult body of their parents' race, with a young face from that
race's presets, the child's own eyes, hair colour and skin tone, their parents'
build, and a hair style from your hair mods (vanilla only when no hair mod has
one for them). It works with any fertility mod or none: Kinship reads the
child's looks from the face the game draws for them. Fertility Mode children it
grows up are the ones still at home; a child Fertility Mode sent to train, or
gave to a Hearthfire house, stays Fertility Mode's. Once grown, where they live
and whether they follow you are up to you and SeverActions — Kinship no longer
sends them home.

**A grown child remembers their childhood** with SkyrimNet 1.3.1 or newer.
Growing up swaps the child for a new adult actor; Kinship tells SkyrimNet the
two are the same person, so their memories, diary and bio carry over. Children
who grew up before you had 1.3.1 are caught up on your next load.

---

## Adopted children

A child you adopted — through Hearthfire or any adoption overhaul — can be
taken onto the roster and treated like any other: parentage rendered to
SkyrimNet, a life stage that advances, a persona that grows up.

Look at them and open the **F1 panel** → *Take in a child who already exists* →
**Adopt \<name\>**. The panel reads whoever is under your crosshair, so there is
no FormID to find; the FormID box is still there for a child you cannot walk to.

The Kinship hotkey (**Left Shift + 9**) offers the same thing as its last entry,
but note it needs **Fertility Mode** installed — that menu is built on a UI
library this mod borrows from Fertility Mode's own quest. Without it the hotkey
says so and points you at the panel.

They start at **child** and age on from there — there is no birth to count
from, so the clock is planted where the body already is.

Homes work exactly as they do for any other child — the Home column, *Send
home* and *Set home here* are all live. Note that whichever mod adopted them may
also have an opinion: an adoption holds a child in a quest alias, and alias
packages outrank anything applied to the actor, so if an adopted child walks
back somewhere else, that is who moved them.

No fertility mod is required for any of this.

---

## Install

Install the archive from
[Releases](https://github.com/deadohiosky48/SkyrimNet-Kinship/releases) with a
mod manager, then **restart the game fully** — a save reload reuses cached
scripts and will run the old ones.

The archive is complete: the ESP is prebuilt and ESL-flagged, and the SKSE
plugin (`SkyrimNetKinship.dll`) is included. There is no manual build step.

**The SKSE plugin is required from 1.11.0.** It builds a grown child's adult
body, and it keeps a copy of Kinship's records inside each save, so loading an
earlier save brings the records back to where that save was. Saves made before
1.11.0 carry no copy; the first one you make with it does.

### Requirements

| | |
|---|---|
| **SKSE64** | required, along with the included SKSE plugin |
| **PapyrusUtil SE** | required — `StorageUtil`, `JsonUtil` and `MiscUtil` are the entire storage layer |
| **SkyrimNet** | required in practice; this mod exists to feed it. 1.3.1 or newer lets a grown child keep their childhood memories |
| **A fertility mod** | soft — **Fertility Mode Reloaded**, **Fertility Mode v3**, or **Beeing Female NG**. Only *birth capture* needs one. Without any of them the rest still runs: adopted children, records, life stages, homes, the panel and the decorator all work, and no plugin here masters a fertility mod |
| **SKSE Menu Framework** | optional — only for the F1 management panel. Without it the in-game picker still works |

### Building from source

Different path, and the ESP does have to be built by hand: see
[`docs/BUILD_PLUGIN.md`](docs/BUILD_PLUGIN.md) (about ten minutes in the
Creation Kit — one quest, one alias, no masters beyond vanilla) and
[`docs/BUILD_DLL.md`](docs/BUILD_DLL.md) for the panel.

---

## Working on it

`pwsh`, not `powershell`. PowerShell 7 is a
[separate install](https://aka.ms/powershell) from the Windows PowerShell 5.1
that ships with the OS, and the two differ in defaults that have produced real
bugs here — `Set-Content -Encoding UTF8` writes a byte-order mark on 5.1 and
not on 7, which is enough to have a JSON manifest rejected whole. The scripts
are written to work under either and assert the parts that matter, but 7 is
the one they are documented and tested against.

```bash
pwsh -ExecutionPolicy Bypass -File "tools\build.ps1"
```

```bash
pwsh -ExecutionPolicy Bypass -File "tools\check.ps1"
```

```bash
pwsh -ExecutionPolicy Bypass -File "tools\deploy.ps1"
```

`check.ps1` is not optional garnish — every assertion in it corresponds to a
failure mode in this stack that is **silent at runtime**: config keys that
case-fold in the string table and return their default forever, dotted manifest
paths that collapse onto each other, `{{ player_name }}` rendering blank in a
prompt, a missing `render_mode` guard, JSON booleans Papyrus cannot emit
reliably.

Deploy cadence: `.prompt` hot-reloads, YAML needs a UI reload from disk, `.pex`
needs a **full game restart**.

---

## Manual entry for existing children

Children who already existed when this was installed are seeded with the player
as father. Their **mothers are genuinely unrecoverable** — Fertility Mode never
stored the link — so they must be entered by hand.

Use the helper — it handles every trap below for you:

```bash
pwsh -ExecutionPolicy Bypass -File "tools\set-parentage.ps1" -Child Toryy -MotherFormId 0xFE21C812
```

It converts the FormID, posts the call, waits for Papyrus, and prints the
confirmation line from `snkin.log`.

> **Do not paste a `curl` command into PowerShell.** `curl` is an *alias for
> `Invoke-WebRequest`* there, so the bash flags are parsed as PowerShell
> parameters and it dies with
> `Cannot bind parameter 'Headers'`. That is not an error from the mod.

### Why there are two entry points

`SetParentage(String, Actor)` works only when the mother is **currently
loaded**. Measured against the live game — a nearby NPC's FormID echoes back as
an Actor with value `0x000198a2`, while an absent one echoes value `null`, and
SkyrimNet then abandons the dispatch **without entering Papyrus at all**, so not
even an error reaches the log. True with and without the `0x` prefix.

Since every child predating this mod needs its mother entered by hand, and
those mothers are scattered across Skyrim, `SetParentageById(String, Int)`
exists: an Int survives the boundary, and the form lookup happens in Papyrus via
`Game.GetFormEx` (not `GetForm`, which mangles anything above `0x7FFFFFFF` —
that is every ESL reference and every runtime spawn).

The Int must be the **signed** form: `0xFE21C812` → `-31307758`. The helper
script does that conversion.

Also available: `SetFatherName(childName, fatherName)` and `DumpRoster()`.

**Verified working on a live save.** Three calls produced, in `snkin.log`:

```
SetFatherName: Toryy -> father Haruk.
SetFatherName: Nicollette -> father Haruk.
SetFatherName: no child named 'NoSuchChild' on the roster.
```

Two things about this endpoint that will otherwise cost you an afternoon:

> **The response tells you nothing. Read `snkin.log` instead.** `result` comes
> back as `0` for every call — a success, a failure, and a deliberately invalid
> child name are indistinguishable. Papyrus return values are not marshalled at
> all, so a `String`-returning function like `DumpRoster` also reports `0`.
>
> **Dispatch is asynchronous.** The call returns
> `"message": "Function executed successfully"` before Papyrus has run the
> function. Checking the log immediately shows nothing and looks exactly like a
> dead endpoint — it isn't; wait a second or two.
>
> `execute-quest-script-function` also cannot call `Global` functions and does
> not apply Papyrus default parameter values, so the argument count must match
> the signature exactly. These three are instance functions with every
> parameter explicit for that reason.

---

## What it exposes

`get_kinship(actorUUID)` — full record for the current speaker or target.

```json
{"known":1,"role":"child","name":"Toryy","father":"Haruk","mother":"Fastred",
 "motherKnown":1,"gender":"son","race":"Nord","born":201.4}
```

```json
{"known":1,"role":"mother","count":2,"children":[{"name":"Toryy","father":"Haruk",...}]}
```

`kinship_is_child(actorUUID)` and `kinship_is_parent(actorUUID)` return the
strings `"1"` / `"0"` for cheap prompt guards.

**Ints, never JSON booleans.** A hand-written lowercase `true` does not survive
Papyrus compilation — strings intern case-insensitively, so the literal folds to
whatever casing holds the slot and can ship as `True`, which is not valid JSON.
One bad token makes *every* `kin.*` field undefined at once, silently. This is a
deliberate departure from the spec's `{"known":false}`.

**Decorators only resolve for the current speaker or target.** Never call
`get_kinship` inside a `get_nearby_npc_list` loop — it returns null there and
SkyrimNet throws `json.exception.type_error.302`.

That limit also excludes **`transform` render mode**, which is why the
submodule's `render_mode` guard omits it. Measured on the live save, same NPC,
same conversation:

```
KINDEBUG actor=Toryy known=1     role=child mode=full
KINDEBUG actor=Toryy known=UNDEF role=UNDEF mode=transform
```

`UNDEF` rather than `0` is the tell — `0` would mean the decorator ran and said
"nothing recorded", while `UNDEF` means the field was absent entirely and the
decorator never resolved. Rendering there produced nothing anyway; all it added
was a failing lookup on every dialogue transformation, degrading silently to
blank because of the `default()` guards.

---

## The Papyrus contract

Decorators are prompt-side, and **Papyrus cannot call them**. A mod gating a
quest, a spark or a dialogue branch needs an answer before any prompt exists, so
three `StorageUtil` keys are published for that:

| Key | Scope | Meaning |
|---|---|---|
| `SNKin_IsPlayerChild` | per actor | `1` if this actor is one of the player's children |
| `SNKin_ChildrenByPlayer` | per actor | non-hidden children this actor co-parents with the player |
| `SNKin_PlayerChildTotal` | global (`None`) | non-hidden children on the roster |

```papyrus
If StorageUtil.GetIntValue(akActor, "SNKin_IsPlayerChild", 0) == 1
    Return    ; never romance the player's own child
EndIf
```

**No compile-time dependency.** Absent this mod the keys are absent, every read
returns its default, and the guard is inert.

**Ints, never Strings** — StorageUtil Strings do not survive a save reload.

**`SNKin_IsPlayerChild` is published lazily**, and that is a property to design
around rather than a caveat. Most of the player's children never spawn an NPC
at all — 29 of 32 on the development save are children on paper — and Fertility
Mode's reference cache holds only a few of the ones that do: it is
`new Actor[128]` over an archetype space of 220, keyed by appearance rather than
by child. So the flag is stamped when an actor is actually *seen*: when a bio is
rendered, when a reference binds, when a child is added by hand.

Measured on that save, a sweep alone reached 2 of 32. Adding the render path
caught Toryy — summoned, adult, followed the player, and absent from Fertility
Mode's array entirely — who read `SNKin_Bound = 0` and would have passed a guard
keyed on it.

For a romance gate this is sound, because romance implies conversation and
conversation renders a bio. **For anything that can fire before first contact,
it is not** — a child nobody has met yet still reads `0`.

**Everything else here is internal**, `SNKin_Bound` especially. It means *bound
to a spawned reference*, which is not the same question: `BindChildRef` refuses
to bind when two children share one actor, so a real child of the player can
have `SNKin_Bound == 0` forever. A guard reading it would let that child be
romanced. `SNKin_IsPlayerChild` is stamped on the refused path too, and a
migration may clear `SNKin_Bound` wholesale without notice.

### These are ground truth, not knowledge

A count of `2` says nothing about whether anyone has *heard* of either child —
including the mother's own neighbours. Treating these as knowledge produces
NPCs omniscient about the player's paternity.

Who knows what belongs to the mod modelling perception. A consumer wanting
jealousy should let SkyrimNet's own memory carry the revelation — a mother
speaks about her child, someone standing nearby witnesses it — and use these
keys only as the cheap Papyrus pre-filter before spending anything on an LLM
call:

```papyrus
Int total = StorageUtil.GetIntValue(None, "SNKin_PlayerChildTotal", 0)
If total == 0
    Return    ; nothing to be jealous about anywhere in this playthrough
EndIf
Int hers = StorageUtil.GetIntValue(akActor, "SNKin_ChildrenByPlayer", 0)
Bool byAnother = (total - hers) > 0
```

### What they cannot answer

The roster holds **only the player's children**. Whether an NPC has children by
anyone else is Fertility Mode's data, not this mod's — so
`SNKin_ChildrenByPlayer` is named for exactly what it counts, and there is no
general child count on offer.

---

## Storage

| Where | What | Why |
|---|---|---|
| `StorageUtil.json` co-save | Ints, Floats, Forms only | these survive a save reload |
| `StorageUtilData/SNKin_Parentage.json` | every string | StorageUtil **strings do not survive a reload** — this cost the sibling Romantasy mod its entire disposition history before it was found |
| SKSE co-save, record `STOR` | a copy of that file, taken on every save | the file lives outside the save; the copy is written back while a save loads, so an earlier save brings back its own records |
| SKSE co-save, record `GROW` | each grown adult's look | worn again before the adult is drawn |

Children are keyed by their position in **our own roster** — a list we only ever
append to. Not FMR's index, because `PlayerChildRemove` shifts every later entry
down; and not anything derived from the name, for the reason below.

### Why nothing here decomposes a string

Schema 1 built the record key by walking the child's name character by
character — uppercase it, keep only `A-Z0-9`. On the first live save that
produced keys that were lossy and case-scrambled:

| Name | Key it produced |
|---|---|
| `Nicollette` | `colLETTE` |
| `Toryy` | `toYY` |
| `Ragnar` | `aa` |
| `Rognir` | `O` |
| `Inga` | `A` |

The letters **B, G, I, N, P and R** were dropped everywhere, independent of
position. The names themselves round-tripped through the same JsonUtil store
perfectly — `child.a.name` really was `"Inga"` — so the corruption lived
entirely in the per-character rebuild. It is consistent with the
case-insensitive string-table folding this stack is already scarred by, but the
exact mechanism was never pinned down from outside the game.

It did not need to be. Schema 2 removed the character loop and `Upper()`
entirely: keys are integers and names are only ever copied whole. **Do not
reintroduce a character loop without testing its output against a real name in
a live save first.**

The store carries a `schema` value; a mismatch wipes and rebuilds it from FMR
on the next sweep. Everything in it is regenerable except a mother entered by
hand, so the migration is safe as long as it runs before any exist.

---

## Scope

Deliberately **not** part of SkyrimNet-Romantasy Integration: different
dependencies, different audience, and that mod excludes children on purpose.
Kinship exposes a decorator instead, which Romantasy, AgencyEngine or anything
else can consume as a soft dependency without taking on Fertility Mode.

It does **not** enroll children in any romance system, modify Fertility Mode's
scripts, or write to SkyrimNet's SQLite database.

---

## License and permissions

**Source-available, not open source** — see [LICENSE](LICENSE) for the full text.
It covers **this mod's own code**: the `SNKin_*` Papyrus scripts, the
`0340_kinship.prompt` submodule, and the tooling.

**The SKSE plugin is the exception.** `SkyrimNetKinship.dll` and its source under
`SKSE_Source/` are **GPL-3.0-or-later** ([COPYING.txt](COPYING.txt)), because they
are built against CommonLibSSE-NG, which is GPL-licensed. You may copy, modify and
redistribute the plugin under the GPL; the terms below do not apply to it.

Freely permitted, no need to ask: use it, modify your own copy, and publish
patches, add-ons or translations that *require* this mod rather than containing
it. **Interoperating is expressly permitted and encouraged** — read its
StorageUtil keys (`SNKin_IsPlayerChild`, `SNKin_ChildrenByPlayer`,
`SNKin_PlayerChildTotal`), call its decorators, build a mod that depends on it.
None of that needs permission.

Ask first for: redistributing it or a substantial part of it, publishing a
modified version, or including its files in a collection or modpack. Permission
is usually given quickly; the point is to keep one canonical version so users are
not split across divergent copies.

Not permitted: commercial use, or presenting the work as your own. Videos,
streams, guides and reviews are all fine, including monetized ones.

It does **not** cover the dependencies, which are each under their own terms
and are deliberately **not redistributed here**. Four headers are vendored
locally so this code can compile against their types, and all four are
gitignored:

| File | Comes from |
|---|---|
| `SkyrimNetApi.psc` | SkyrimNet |
| `_JSW_BB_Storage.psc` | Fertility Mode Reloaded |
| `UILIB_1.psc` | SkyUILib, shipped with Fertility Mode Reloaded |
| `SKSEMenuFramework.h` | SKSE Menu Framework |

[`docs/BUILD_DLL.md`](docs/BUILD_DLL.md) says where to obtain each. A first
build therefore needs those mods installed — a slightly worse setup experience,
and the correct position on other people's work.
