# SkyrimNet Kinship

Your children know who their parents are, and their parents never forget them.

Without Kinship, a birth reaches SkyrimNet only as a memory, and only if you
happened to be there. Memories fade, so a mother can end up talking as if her
child never existed, and the children themselves have no personality of their
own. Kinship writes parentage into every character's bio, so it's always there:
a child talks about their mother and father, and a mother talks about her
children, however much time has passed.

Works with **Fertility Mode Reloaded**, **Fertility Mode v3** and **Beeing
Female NG**, and with adopted children whether or not you use a fertility mod.

---

## What it does

- **Records every birth.** The mother, the father, the child's name and when
  they were born. Kinship notes the father at conception, so he's right even
  when Fertility Mode itself writes him down as "Unknown".
- **Never guesses a mother.** If Kinship can't tell for certain who gave birth,
  it leaves the mother blank rather than risk naming the wrong woman. The child
  then speaks as someone who hasn't been told, not as someone with no mother,
  and you can fill her in from the Kinship window.
- **Gives SkyrimNet the family.** A child's bio says who their parents are; a
  parent's bio lists their children.
- **Reaches the wider family.** Your child's other parent comes with their own
  family, and they know it. If you have a daughter with Julienne Lylvieve,
  Julienne's mother Michel knows the girl is her granddaughter, Julienne's
  brother Clinton knows he's her uncle, and your daughter knows all of them.
  Grandparents, great-grandparents, aunts, uncles and cousins, as far as the
  game's own family records go.

---

## The Kinship window

Press **Left Shift + 9** to see your whole family in one place.

- **Children:** everyone on the roster, with a search box, sorted oldest
  or newest first (by when they were added to Kinship) or by name. Change a child's
  name, parents or stage, bring them to you, send them home, set their home
  where you're standing, or give a body to a child Fertility Mode named but
  never spawned.
  With SeverActions, a child it has taken a portrait of is shown with it.
- **Needs attention:** children with more than one possible mother, newborns
  waiting for a name, and records from a later save than the one you loaded.
- **Records:** take in a child, add one by hand, restore a forgotten record,
  send everyone home, repair records after a load order change, or start over.
- **Whoever you're looking at** when you open it appears at the top, ready to be
  made a parent, taken in, or shown.
- **⚙ Settings:** six colour themes and a **Size** slider. The window already
  scales with your screen.

To change the key, open Kinship's settings in SkyrimNet and look under
**Kinship Window**: click the hotkey box, press a key, and pick the key to hold
with it. The new key works a few seconds after you save.

**Naming a newborn:** a box opens when Kinship has a birth to name. Type a name,
pick one from the parents' races, or browse every name by race. This needs
*Take Fertility Mode's Baby Item*, below; without it, Fertility Mode asks. To add
names of your own, edit `Data/SKSE/Plugins/StorageUtilData/SNKin_Names.json`:
lists are named `<race>.male` and `<race>.female`, or plain `male` and `female`
for names of no particular race.

**Updating from 1.12 or earlier?** The window replaces both the F1 panel and the
old hotkey menu. If you had changed the hotkey, it goes back to Left Shift + 9
and you'll need to set it again.

---

## Life stages (optional, off by default)

Children can age through **newborn → infant → toddler → child → adolescent →
adult** on a game-day clock you set, instead of jumping straight from birth to
grown. Turn on **Life Stages** in the SkyrimNet dashboard. A child's bio then
describes them by their stage, never by an age in years, since Skyrim has one
child body for every age.

Two extras sit on top, both off by default:

- **Size Children To Their Stage** makes a toddler visibly smaller than an
  adolescent.
- **Take Fertility Mode's Baby Item** hands the whole childhood to Kinship: the
  baby item is taken so Fertility Mode never grows the child up on its own
  timer, and the child gets a body at toddler. **This is permanent for each
  birth**, so read the setting's description before turning it on. Fertility
  Mode only; Beeing Female runs its own childhood and Kinship stays out of it.

### Growing up

**A child who reaches adult grows up on their own**, with nothing to press.
They get a real adult body of their parents' race with a young face, their own
eyes, hair colour and skin tone, their parents' build, and a hair style from
your hair mods (vanilla only when none of your hair mods has one for them).

- Fertility Mode children grow up while they're still at home. A child
  Fertility Mode sent off to train, or gave to a Hearthfire house, stays
  Fertility Mode's.
- Beeing Female children grow up Beeing Female's way. Adopted children grow up
  too, except the ones Hearthfire adopted (see below).
- Once they're grown, where they live and whether they follow you are up to you
  and SeverActions. Kinship stops sending them home.
- **They remember their childhood** with SkyrimNet 1.3.1 or newer: memories,
  diary and bio carry over to the adult, and the bio is rewritten to say
  they've grown up. Anyone who grew up before you updated SkyrimNet is caught
  up on your next load.

**Want them to stay little?** Set **Children Stop Aging At** to *Child* or
*Adolescent* and they stop there and never grow up. Nobody gets younger: a child
already past the stage you pick stays where they are, and anyone already grown
stays grown. It only stops Kinship's own growing up, so Fertility Mode's
trained adults and Beeing Female's grow-up still happen their way. Set it back
to *Adult* and they carry on from where they stopped.

---

## Adopted children, and children who already exist

A child you adopted, through Hearthfire or any adoption mod, can join the
family like any other: parents in their bio and a life stage that advances. So
can a custom NPC who is your own child by birth.

Look at them, press **Left Shift + 9** and choose **Take them in…**. Say whether
you took them in or are their birth parent, then choose **Take in \<name\>**.
They start at **child** and age from there, and grow up like any other child
when they reach adult.

If the game itself names one of their parents (Mila Valentia is Carlotta's
daughter), Kinship records that parent on the other side from you, as a birth
parent. For a child added before 1.12.1, pick them under **Children** and the
empty parent slot offers **Use \<name\>** when the game knows who it is.

**Birth or adoptive is set for each parent.** A child can be yours by birth and
taken in by your spouse, or the other way round, and each bio says so: the
child's, and each parent's. Change it in the window, beside each parent's name.

Children **Hearthfire** adopted stay children: Hearthfire's family life is
built around them, so Kinship leaves them to it. Their bio still treats them as
grown once they reach adult. The same goes for a child some other quest is
still using; they grow up once that quest lets them go.

*Send home* and *Set home here* work as for any other child. If an adopted
child keeps walking back somewhere else, the mod that adopted them is moving
them.

No fertility mod is needed for any of this.

---

## Fixing a child's parents

Children who already existed when you installed Kinship are recorded with you
as their father, or as their mother if your character is female. Their other
parent can't be recovered, because Fertility Mode never kept that link, so set
them yourself:

- **Look at the parent**, press **Left Shift + 9**, choose **Make them a
  parent…**, then pick the child.
- **Or pick the child** under **Children** and set their mother and father from
  the list, and whether each is a birth or an adoptive parent. Your own character
  can be either: if they aren't in the list, type `14` as the FormID. Then
  **Save changes**.

**Forgot a child by mistake?** Forgotten children are listed under **Records**,
each with a **Restore** button. Restoring brings the child back; set their
parents again afterwards.

**Want to start over?** **Records** → *Start over*
clears every record for that playthrough and keeps a copy beside them. Save
your game afterwards. Deleting Kinship's JSON file by hand does *not* reset
anything: each save carries its own copy of the records and puts it back when
it loads.

---

## Install

Install the archive from
[Releases](https://github.com/deadohiosky48/SkyrimNet-Kinship/releases) with a
mod manager, then **restart the game fully**. Loading a save without restarting
keeps running the old scripts.

Everything is in the archive, including the SKSE plugin, which is **required
from 1.11.0**. Among other things, it keeps a copy of Kinship's records inside
each save, so loading an earlier save brings the family back to how it was at
that point. Saves made before 1.11.0 don't carry a copy; the first save you
make with it does.

### Requirements

| | |
|---|---|
| **SKSE64** | required |
| **PapyrusUtil SE** | required |
| **SkyrimNet** | required in practice; this mod exists to feed it. 1.3.1 or newer lets a grown child keep their childhood memories |
| **Magelight UI** | required for the Kinship window and naming box, 0.30.5 or newer. SkyrimNet uses it too, so you probably have it |
| **A fertility mod** | optional — **Fertility Mode Reloaded**, **Fertility Mode v3** or **Beeing Female NG**, for recording births. Without one, adopted children, life stages, growing up, homes and the Kinship window all still work |

---

## For other mod authors

Kinship can be read without depending on it at compile time.

- **SkyrimNet decorators:** `get_kinship(actorUUID)` returns the speaker's or
  target's family as JSON (`known`, `role`, `name`, `father`, `mother`,
  `children`, …), and on a child `motherKind` and `fatherKind`, each `1` by
  birth or `2` adoptive. Anyone related to the player's children through their other
  parent carries `kin`, a list of `name` and `is` ("granddaughter", "uncle",
  "cousin"), and with nothing else recorded their `role` is `"relative"`.
  `kinship_is_child` and `kinship_is_parent` return `"1"` or
  `"0"`. Like all decorators, they answer for the current speaker or target
  only.
- **StorageUtil keys (Ints):** `SNKin_IsPlayerChild` on an actor is `1` for one
  of the player's children; `SNKin_ChildrenByPlayer` on an actor counts the
  children they have with the player; `SNKin_PlayerChildTotal` on `None` counts
  all of the player's children. These say what's true, not who knows it.

```papyrus
If StorageUtil.GetIntValue(akActor, "SNKin_IsPlayerChild", 0) == 1
    Return    ; never romance the player's own child
EndIf
```

`SNKin_IsPlayerChild` is set once a child has been seen in play, so a child
nobody has met yet still reads `0`.

Kinship doesn't enroll children in any romance system, change Fertility Mode's
scripts, or write to SkyrimNet's database.

---

## License and permissions

**Source-available, not open source** — see [LICENSE](LICENSE) for the full
text. It covers this mod's own scripts, prompt and tooling.

**The SKSE plugin is the exception.** `SkyrimNetKinship.dll` and its source are
**GPL-3.0-or-later** ([COPYING.txt](COPYING.txt)), because they're built on
CommonLibSSE-NG. You may copy, modify and redistribute the plugin under the GPL;
the terms below don't apply to it.

Freely permitted, no need to ask: use it, modify your own copy, and publish
patches, add-ons or translations that *require* this mod rather than containing
it. **Building on it is encouraged** — read its keys, call its decorators, make
a mod that depends on it.

Ask first for: redistributing it or a substantial part of it, publishing a
modified version, or including its files in a collection or modpack. Permission
is usually given quickly; the point is to keep one canonical version.

Not permitted: commercial use, or presenting the work as your own. Videos,
streams, guides and reviews are all fine, including monetized ones.

Building from source is described in [`docs/BUILD_PLUGIN.md`](docs/BUILD_PLUGIN.md)
and [`docs/BUILD_DLL.md`](docs/BUILD_DLL.md).
