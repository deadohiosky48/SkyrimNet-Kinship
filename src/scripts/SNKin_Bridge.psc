Scriptname SNKin_Bridge extends Quest
{ Fertility Mode Reloaded <-> SkyrimNet parentage bridge.

  THE BUG THIS EXISTS TO FIX: a birth reaches SkyrimNet only as a decaying
  MEMORY, and only when the player was present. Memories are a rolling window,
  so mothers forget children they bore and children never learn who their
  parents are. The permanent layer is the character bio, and until this mod
  nothing wrote parentage to it.

  WHY NOT THE UILib ROUTE. The spec recommended listening for
  UILIB_1_textInputClose to catch the child-naming prompt. That was measured
  and REJECTED: _JSW_BB_Utility.GenerateName only reaches ShowTextInput when
  the MCM "Desktop Mode" global UseKeyboardInput == 1. The DEFAULT path is
  ShowVRNameMenuSimple (a UIExtensions UIListMenu), and the duplicate-name
  fallback is a UIExtensions list too. A UILib listener would therefore hear
  nothing at all on a stock configuration, and would silently work for exactly
  one of three naming paths. It is not used here and should not be added.

  WHAT IS USED INSTEAD, all verified against FMR 1.0.3 sources:
    - FertilityModeConception  (String, Form, String, String, Int)
    - FertilityModeLabor       (String, Form, Int)
    - direct reads of _JSW_BB_Storage, obtained the same way the shipped
      SeverActions FM bridge does it - see ResolveStorage().

  A NOTE ON FMR's OWN FATHER RECORD, because it looks usable and is not.
  _JSW_BB_HandlerQuestAliasScript CLEARS Storage.LastFather[actorIndex] (:1636)
  BEFORE reading it into fatherName (:1655), so every child born through the
  normal automatic path is recorded by FMR with father "Unknown". The MCM path
  in _JSW_BB_ConfigQuestScript reads it first (:3111) and is correct. We
  therefore capture the father AT CONCEPTION and never trust
  PlayerChildFatherName except as a fallback. }

; ---------------------------------------------------------------------------
; State. No properties: nothing here is set in the Creation Kit, and a script
; with no property list is the least for CK to chew on. Same reasoning as
; SNRom_Bridge.
; ---------------------------------------------------------------------------
_JSW_BB_Storage _store
Bool            _ready
Float           _lastBootstrap
Float           _sweepingSince   ; real-time stamp, 0.0 = idle. See Sweep.

Int Function LOG_ERROR() Global
    Return 1
EndFunction
Int Function LOG_WARN() Global
    Return 2
EndFunction
Int Function LOG_INFO() Global
    Return 3
EndFunction
Int Function LOG_DEBUG() Global
    Return 4
EndFunction

String Function CFG() Global
    { SkyrimNet namespaces plugin manifests as "Plugin_<plugin name>". Reading
      from "game" silently returns the caller's default for every key. }
    Return "Plugin_SkyrimNet Kinship"
EndFunction

String Function DiagPath() Global
    Return "Data/SKSE/Plugins/SkyrimNet Kinship/logs/snkin.log"
EndFunction

String Function NL() Global
    { Papyrus string literals support no escape sequences except \" and \\. }
    Return StringUtil.AsChar(10)
EndFunction

; EVERY config path below starts with "kin", and no function in this mod starts
; with "kin". That is not a style choice - Papyrus interns strings
; CASE-INSENSITIVELY, so a function named PollHours and the literal
; "pollHours" would collide in the string table, the identifier would win, and
; the config lookup would silently return its default forever. The prefix makes
; the collision structurally impossible rather than something to remember.
Float Function PollHours() Global
    Return SkyrimNetApi.GetConfigFloat(CFG(), "kinPollHours", 1.0)
EndFunction

Bool Function IsEnabled() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinEnabled", True)
EndFunction

Bool Function SeedExisting() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinSeedExisting", True)
EndFunction

Int Function LogLevel() Global
    Return SkyrimNetApi.GetConfigInt(CFG(), "kinLogLevel", 3)
EndFunction

Bool Function Notify() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinNotify", False)
EndFunction

Int Function HotkeyCode() Global
    { DirectX scan code for the parent-assignment menu. Default 10, which is
      the '9' key - the digit row is offset by one in DirectX scan codes.
      Deliberately NOT 70 (Scroll Lock): NPC Renamer claims it, and many
      keyboards do not have the key at all.

      READ FROM SKYRIMNET'S OWN CONFIG, NOT MCM HELPER - which means this mod
      takes no UI dependency at all.

      MCM Helper was the obvious home for a keybind and was rejected after
      reading NPC Renamer, which hit the wall on this exact load order: SkyUI's
      mod registry is a Papyrus array capped at 128 entries, and past that a
      menu registers but can never render - so MCM Helper's keybind can never
      be bound, because binding happens ON the page that will not open. NPC
      Renamer had to add a direct RegisterForKey anyway.

      Given the key has to be registered directly regardless, putting the
      setting in the SkyrimNet dashboard - which this mod already depends on
      and which the player already has open - removes a dependency instead of
      adding one. 0 disables the hotkey. }
    Return SkyrimNetApi.GetConfigInt(CFG(), "kinHotkey", 10)
EndFunction

String Function UiTheme() Global
    { Colour scheme for Kinship's Magelight page (1.13): Hearth, Ember, Dusk,
      Frost, Grove or Vellum. Colours only; fonts and layout never change. }
    String chosen = StorageUtil.GetStringValue(None, "SNKin_Theme", "")
    If chosen != ""
        Return chosen
    EndIf
    Return SkyrimNetApi.GetConfigString(CFG(), "kinTheme", "Hearth")
EndFunction

Function ThemeChosenStatic(String asTheme) Global
    { The theme picked in the Kinship window's settings, saved to kinTheme.

      PatchConfig is how SkyrimNet lets a script change a setting. Its list of
      sections names SkyrimNet's own, not plugin configs, so whether a
      plugin's key takes the patch is not documented. When it refuses, the
      choice is kept in the co-save instead and wins over kinTheme until the
      patch works; when it takes, that copy is cleared so the dashboard stays
      the one place the setting lives. }
    If asTheme == ""
        Return
    EndIf
    If SkyrimNetApi.PatchConfig(CFG(), "{\"kinTheme\":\"" + asTheme + "\"}")
        StorageUtil.UnsetStringValue(None, "SNKin_Theme")
        Diag(LOG_INFO(), "Theme set to " + asTheme + " (kinTheme).")
    Else
        StorageUtil.SetStringValue(None, "SNKin_Theme", asTheme)
        Diag(LOG_WARN(), "SkyrimNet would not save kinTheme; the theme " + asTheme + \
            " is kept in this save instead.")
    EndIf
EndFunction

Function RepairRecordsStatic() Global
    { The Kinship window's "Repair records": folds roster entries a load order
      change split into duplicates. The hotkey menu's RepairRecords without
      its confirmation, which the window asks for itself. }
    Int broken = CountBrokenRecords()
    If broken == 0
        SNKin_Picker.Say("Nothing to repair - every recorded person still resolves.")
        Return
    EndIf
    Int fixedCount = RepairFormDrift()
    If fixedCount > 0
        SNKin_Picker.Say(fixedCount + " record(s) repaired.")
    Else
        SNKin_Picker.Say("No repairs possible - those people are not in this load order.")
    EndIf
EndFunction

Int Function HotkeyModifier() Global
    { Optional held modifier, Dynamic-Activation-Key style. Default 42, giving
      Left Shift + 9. 0 = none.
      42 Left Shift, 29 Left Ctrl, 56 Left Alt. }
    Return SkyrimNetApi.GetConfigInt(CFG(), "kinHotkeyModifier", 42)
EndFunction

; ===========================================================================
; Lifecycle
; ===========================================================================

Event OnInit()
    Bootstrap(True)
EndEvent

Function Bootstrap(Bool abForce = False)
    { Called from OnInit and from the player alias on every game load.

      MUST be idempotent: decorator registrations and ModEvent registrations do
      NOT survive a save/load, so this is the only thing keeping the mod alive
      after the first reload.

      The debounce compares real time - which counts from GAME LAUNCH and
      resets every restart - against a value that PERSISTS in the save. Load a
      save faster than last session and the delta goes negative, which is why
      the `now >= _lastBootstrap` term is load-bearing rather than defensive
      noise. A negative delta means "new session", which is exactly when this
      must run. OnPlayerLoadGame passes abForce anyway. }
    Float now = Utility.GetCurrentRealTime()
    If abForce
        _lastBootstrap = 0.0
    EndIf
    If _lastBootstrap > 0.0 && now >= _lastBootstrap && (now - _lastBootstrap) < 5.0
        Return
    EndIf
    _lastBootstrap = now

    ; BEFORE ANYTHING TOUCHES THE STORE. StoreFile() reads the save id, so a
    ; sweep that ran first would read and write the previous owner's file.
    EnsureSaveId()
    WriteStorePointer()

    ; Register FIRST and unconditionally. If FMR is missing the decorator must
    ; still exist, or every prompt referencing it errors instead of rendering
    ; "not known". Degrade quietly, never disappear.
    RegisterDecorators()
    RegisterEvents()
    RegisterHotkey()

    _store = ResolveStorage()
    ; NO FERTILITY MOD IS A SUPPORTED CONFIGURATION, and it stopped being one
    ; the day this returned early.
    ;
    ; Everything past this point - the poll, the re-anchor, the stage clock, the
    ; exports - was gated on Fertility Mode's storage resolving. So a player who
    ; only wanted their ADOPTED children in SkyrimNet got a decorator answering
    ; out of a store that nothing ever updated: no stage ever advanced, no
    ; export was ever republished, and the re-anchor never ran. A Beeing
    ; Female-only install was in exactly the same position, which is worse,
    ; because this mod claims to support it.
    ;
    ; Ingestion is the only FMR-specific part, and those passes now decline
    ; individually. Nothing else in the sweep touches that storage at all.
    _ready = True

    ; Arm the watch loop. A single-update registration replaces any prior one
    ; rather than stacking, so this is safe on every bootstrap.
    ; One-time migration: see RetryFailedSpawnsOnce.
    RetryFailedSpawnsOnce()
    ; EVERY LOAD, because a linked reference does not survive one - but NOT
    ; DURING THE LOAD ITSELF.
    ;
    ; ReanchorAll walks the whole roster with two native calls each, and
    ; Bootstrap runs while the game is still deserialising script state. A
    ; crash log taken on this save shows the Papyrus VM carrying 5,257 running
    ; stacks at that moment, frozen, with OBody's OnActorGenerated queued
    ; thousands deep. Our pass did not cause that crash - it is byte-identical
    ; to two that predate this function - but adding work to a VM in that state
    ; is indefensible when nothing needs the answer yet.
    ;
    ; FIVE SECONDS OF REAL TIME. Nothing reads a linked reference until the
    ; actor's package is next evaluated, so the delay costs nothing and the
    ; load path gets its budget back.
    ;
    ; RegisterForSingleUpdate -> OnUpdate. NOT OnUpdateGameTime, which is the
    ; other timer on this script and a different event entirely; registering
    ; one and implementing the other is a silent no-op this mod has already
    ; shipped once. tools/check.ps1 asserts the pairing in both directions.
    RegisterForSingleUpdate(5.0)
    RegisterForSingleUpdateGameTime(PollHours())
    String source = "no fertility mod"
    If _store != None
        source = "FMR storage resolved"
    ElseIf HasBfng()
        source = "Beeing Female only"
    EndIf
    Diag(LOG_INFO(), "Bridge ready (" + source + "). Watch armed (" + PollHours() + "h).")

    ; EVERY LOAD, not just the first run. This was inside the one-shot seed
    ; pass and that was wrong: a mother already carrying the player's baby when
    ; the session starts is not a first-install condition, it is the ordinary
    ; state of any save with a pregnancy in progress. With it gated behind
    ; `seeded` a baby in flight was adopted only if you happened to install the
    ; mod that week, and otherwise delivered into a child record with no mother
    ; for no discoverable reason. It is a bounded scan over FMR's tracking
    ; array, once per game load.
    AdoptBabiesInFlight()

    ; Catch up immediately rather than waiting out a poll. On a first run this
    ; is what seeds children who already exist.
    ; Probe first: a grow-up Sweep finds asks SuccessionApi() at once.
    ProbeSuccessionApi()
    ; A growing up this save never saw is undone first, so the child grows up
    ; again rather than keeping a slot and a reference that are not theirs.
    RepairRewoundGrowUps()
    ; Before the sweep, so a grown child is never seen with their record's
    ; default face: Skyrim does not save the look written onto a slot.
    ReapplyGrownLooks()
    Sweep()

    ; Grown children SkyrimNet has not yet been told are the same person -
    ; every one from before 1.3.1 included.
    DeclareSuccessions()

    ; DETECT a rewind, never act on it. Loading an older save to check something
    ; and going back is ordinary play, so the records stay untouched until the
    ; player says otherwise in the panel or the hotkey menu.
    Int future = CountFutureChildren()
    If future > 0
        Diag(LOG_WARN(), future + " child record(s) are dated AFTER this save point - " + \
            "an earlier save was probably loaded. Nothing has been changed. Review them " + \
            "in the Kinship panel or with the assign-parent hotkey.")
        If Notify()
            Debug.Notification("[Kinship] " + future + " children recorded after this save point")
        EndIf
    EndIf
EndFunction

_JSW_BB_Storage Function ResolveStorage() Global
    { 0x0D62 is _JSW_BB_HandlerQuest, which carries BOTH the Storage and the
      Utility scripts. Taken from the shipped SeverActions FM bridge, where
      this exact call is known to work.

      GetModByName is checked first so that a missing FMR is a quiet no rather
      than a failed cast logged every load. This is what keeps FMR a SOFT
      dependency: no master, no ESM in our plugin, nothing to strip. }
    If Game.GetModByName("Fertility Mode.esm") == 255
        Return None
    EndIf
    Quest handler = Game.GetFormFromFile(0x0D62, "Fertility Mode.esm") as Quest
    If handler == None
        Return None
    EndIf
    Return handler as _JSW_BB_Storage
EndFunction

Bool Function FmPlus() Global
    { True on Fertility Mode 3 Fixes and Updates (FM+), whose storage script
      shares a name with Fertility Mode Reloaded's but not its properties.

      FM+ has no CurrentFather, LastFather, CurrentFatherRef, LastFatherRef,
      PlayerChildFatherName or SpawnedChildActorRefs, and declares
      BirthBabyRace and PlayerChildRace as Form[]. A compiled read of any of
      those fails on FM+, so on FM+ they go through SNKin_Native's
      by-name readers instead. Read from the disassembled FM+ 2.61 scripts.

      FMR keeps its compiled reads, so a missing DLL changes nothing there. }
    If SKSE.GetPluginVersion("SkyrimNetKinship") < 0
        Return False
    EndIf
    If Game.GetModByName("Fertility Mode.esm") == 255
        Return False
    EndIf
    Return !SNKin_Native.FmHas("CurrentFather") && SNKin_Native.FmHas("CurrentFatherForm")
EndFunction

String Function FmPlusFatherName(Int aiIndex) Global
    { FatherNameAt for FM+: its father arrays hold the actor, not a name. }
    Actor father = FmPlusFather(aiIndex)
    If father == None
        Return ""
    EndIf
    Return father.GetDisplayName()
EndFunction

Actor Function FmPlusFather(Int aiIndex) Global
    { The father FM+ holds for a tracked mother, current first then last - the
      same race FatherNameAt describes. }
    If aiIndex < 0
        Return None
    EndIf
    Form[] refs = SNKin_Native.FmForms("CurrentFatherForm")
    Actor father = None
    If aiIndex < refs.Length
        father = refs[aiIndex] as Actor
    EndIf
    If father == None
        refs = SNKin_Native.FmForms("LastFatherForm")
        If aiIndex < refs.Length
            father = refs[aiIndex] as Actor
        EndIf
    EndIf
    Return father
EndFunction

Function RegisterHotkey()
    { Registers the parent-assignment key directly, every load.

      Key registrations do NOT survive a save/load, which is why this sits in
      Bootstrap alongside the decorator and ModEvent registrations rather than
      in OnInit. }
    Int code = HotkeyCode()
    UnregisterForAllKeys()
    If code > 0
        RegisterForKey(code)
        Diag(LOG_INFO(), "Parent-assignment hotkey armed on scan code " + code + ".")
    Else
        Diag(LOG_INFO(), "Parent-assignment hotkey disabled (kinHotkey = 0).")
    EndIf
EndFunction

Event OnKeyDown(Int aiKeyCode)
    If aiKeyCode != HotkeyCode()
        Return
    EndIf
    ; Never while a menu is open - the picker opens its own, and firing from
    ; inside one stacks menus.
    If Utility.IsInMenuMode()
        Return
    EndIf
    Int mod = HotkeyModifier()
    If mod != 0 && !Input.IsKeyPressed(mod)
        Return
    EndIf
    ; THE KINSHIP WINDOW (1.13), on Kinship's Magelight page. The UILib menu
    ; below is only the fallback for a DLL or Magelight that is missing.
    If SKSE.GetPluginVersion("SkyrimNetKinship") >= 0
        SNKin_Native.SetUiTheme(UiTheme())
        If SNKin_Native.OpenKinshipUI()
            Return
        EndIf
    EndIf
    SNKin_Picker.OpenMenu()
EndEvent

Function RegisterEvents()
    { FMR fires these through _JSW_BB_Utility.SendDetailedTrackingEvent and
      SendTrackingEvent. The argument lists below are transcribed from those
      two functions and MUST match exactly - a mismatched handler signature
      means the event is delivered to nothing, silently.

        SendDetailedTrackingEvent pushes String, Form, String, String, Int
        SendTrackingEvent         pushes String, Form, Int }
    RegisterForModEvent("FertilityModeConception", "OnConception")
    RegisterForModEvent("FertilityModeLabor", "OnLabor")
    ; Mother died. Her children keep their record - a dead parent is still a
    ; parent, and a child asking after her is the whole point - but she stops
    ; being a delivery candidate.
    RegisterForModEvent("FMR_MotherDeath", "OnMotherDeath")
    ; Beeing Female NG. Registered unconditionally - an event nobody sends
    ; costs nothing, and gating on HasBfng here would miss a mid-playthrough
    ; install, since registrations are rebuilt on every load anyway.
    RegisterForModEvent("BeeingFemaleLabor", "OnBfLabor")
    ; Our own: a grown child's bio rewrite, on a stack of its own.
    RegisterForModEvent("SNKin_RefreshBio", "OnRefreshBio")
    ; SeverActions announces a recruit, follow or wait so that mods holding
    ; the actor can let go first. Pushes String, String, Float, Form.
    RegisterForModEvent("SeverActions_FollowerCalledByPlayer", "OnFollowerCalled")
EndFunction

Event OnFollowerCalled(String asEventName, String asVerb, Float afArg, Form akWho)
    { Lets go of one of ours the moment SeverActions calls them. Our home
      package runs at priority 100 and outranks its follow package, so a grown
      daughter made a companion stood in her mother's house. A dismissal is
      left to SeverActions, which sends a homed follower home itself. }
    Actor who = akWho as Actor
    If who == None || asVerb == "dismiss" || RosterIndexOf(who) < 0
        Return
    EndIf
    ReleaseForFollowing(who, "called by SeverActions (" + asVerb + ")")
EndEvent

Int Function RosterIndexOf(Actor akWho) Global
    { The roster index of this actor, or -1 when they are not one of ours. }
    If akWho == None
        Return -1
    EndIf
    String f = StoreFile()
    Int id = akWho.GetFormID()
    Int idx = JsonUtil.GetIntValue(f, "ref." + id + ".child", -1)
    If idx >= 0 && JsonUtil.GetIntValue(f, "child." + idx + ".refId", 0) == id
        Return idx
    EndIf
    Int n = JsonUtil.StringListCount(f, "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(f, "child." + i + ".refId", 0) == id && \
                JsonUtil.GetIntValue(f, "child." + i + ".hidden", 0) != 1
            Return i
        EndIf
        i += 1
    EndWhile
    Return -1
EndFunction

Function ReleaseForFollowing(Actor akWho, String asWhy) Global
    { Takes our home package off someone who is going with the player. The
      anchor marker stays, so "Send home" still knows the way back. }
    UnpinFromHome(akWho)
EndFunction

Event OnRefreshBio(Form akWho)
    { Asks SkyrimNet to rewrite a grown child's own bio. UpdateActorDynamicBio
      is a blocking LLM call, so it runs here, on the mod event's own stack,
      never inside a sweep. The short wait lets the succession and the
      "has grown up" event land first, so the rewrite sees both. }
    Actor who = akWho as Actor
    If who == None
        Return
    EndIf
    Utility.Wait(10.0)
    String changed = SkyrimNetApi.UpdateActorDynamicBio(who)
    If changed == ""
        Diag(LOG_WARN(), who.GetDisplayName() + "'s bio was not rewritten (SkyrimNet returned nothing).")
    EndIf
EndEvent

Function RegisterDecorators()
    { RegisterDecorator returns a status int. Log it: ignoring the return is
      how silent registration failures go unnoticed for weeks.

      rc=0 IS SUCCESS. Verified against the Romantasy mod, whose four
      decorators demonstrably resolve in live prompts and which logs
      rc=0 for every one of them on every load. A non-zero value here is the
      thing to worry about, not a zero.

      NATIVE FIRST (1.12.1). SkyrimNet 1.3.1 answers Papyrus decorators from
      a cache and will not run Papyrus while the game is paused, which typed
      dialogue always is: a speaker missing from that cache spoke with no
      family at all. The DLL registers the same three names through
      SkyrimNet's C++ API, which is called directly, and these registrations
      are then only the fallback for a SkyrimNet without that API. }
    If SNKin_Native.NativeDecoratorsActive()
        Diag(LOG_INFO(), "Decorators are registered natively by the DLL; Papyrus registration skipped.")
        Return
    EndIf
    Int a = SkyrimNetApi.RegisterDecorator("get_kinship", "SNKin_Decorators", "GetKinship")
    Int b = SkyrimNetApi.RegisterDecorator("kinship_is_child", "SNKin_Decorators", "IsChildOfPlayer")
    Int c = SkyrimNetApi.RegisterDecorator("kinship_is_parent", "SNKin_Decorators", "IsParentOfPlayersChild")
    Diag(LOG_INFO(), "RegisterDecorator rc (0 = ok): get_kinship=" + a + \
        " is_child=" + b + " is_parent=" + c)
EndFunction

Bool Function IsDynamicRef(Int aiFormID) Global
    { True for a reference created at runtime by PlaceActorAtMe - FormID
      0xFF000000-0xFFFFFFFF, which as a signed Papyrus Int is -16777216..-1.

      Deliberately a range comparison rather than bit shifting: Papyrus does
      not document whether Math.RightShift on a negative Int is arithmetic or
      logical, and the range test needs no such assumption.

      ESL references live at 0xFE......, which is -33554432..-16777217 and so
      falls BELOW this range rather than inside it. Checking `< 0` alone would
      wrongly match every ESL-plugin NPC in the load order. }
    Return aiFormID >= -16777216 && aiFormID < 0
EndFunction

; ===========================================================================
; FMR events - the mother side, captured exactly and at the right moment
; ===========================================================================

Event OnConception(String asEventName, Form akSender, String asMotherName, String asFatherName, Int aiIndex)
    { The ONLY moment the father is reliably known. FMR clears LastFather
      before recording it on the automatic birth path, so if we do not take it
      here we cannot recover it later. }
    If !IsEnabled()
        Return
    EndIf
    Actor mother = akSender as Actor
    If mother == None
        Return
    EndIf
    ; Father is compared by DISPLAY NAME because that is all FMR carries in
    ; this event. A player who renames himself mid-playthrough breaks the
    ; comparison for pregnancies conceived under the old name; there is no
    ; better key available and the failure is a missed link, not a wrong one.
    Bool byPlayer = (asFatherName == Game.GetPlayer().GetDisplayName())
    StorageUtil.SetStringValue(mother, "SNKin_LiveFather", asFatherName)
    StoreSetText(mother, "father", asFatherName)
    If byPlayer
        StorageUtil.SetIntValue(mother, "SNKin_ByPlayer", 1)
        CaptureFatherRef(mother, aiIndex, True)
        WatchAdd(mother)
        Diag(LOG_INFO(), "Conception: " + asMotherName + " by " + asFatherName + " (player) - watching.")
    Else
        StorageUtil.SetIntValue(mother, "SNKin_ByPlayer", 0)
        Diag(LOG_DEBUG(), "Conception: " + asMotherName + " by " + asFatherName + " - not the player, ignored.")
    EndIf
EndEvent

Event OnLabor(String asEventName, Form akSender, Int aiIndex)
    { Birth itself. The child does not exist yet - FMR gives the mother a baby
      item and only creates the child record BabyDuration days later - so this
      records WHO delivered and WHEN, and Sweep() pairs it up afterwards. }
    If !IsEnabled()
        Return
    EndIf
    Actor mother = akSender as Actor
    If mother == None
        Return
    EndIf
    ; TWO ways to qualify, and the second one is not redundant.
    ;
    ; The flag alone would drop every pregnancy that was already underway when
    ; this mod was installed - no conception event ever fired for those, so the
    ; flag was never set, and the birth would be silently ignored. That is the
    ; normal case for anyone adding this mid-playthrough.
    ;
    ; Storage.LastFather[index] is the authority at THIS moment specifically:
    ; _JSW_BB_BirthEffect copies CurrentFather into it as labor begins (:25),
    ; and CheckBabyGrowth does not clear it until the child record is created
    ; days later. So it is valid here and unusable afterwards - which is the
    ; whole reason this is read now rather than at RecordChild time.
    Bool byPlayer = (StorageUtil.GetIntValue(mother, "SNKin_ByPlayer", 0) == 1)
    String fatherNow = FatherNameAt(aiIndex)
    If fatherNow == Game.GetPlayer().GetDisplayName()
        byPlayer = True
    EndIf
    If !byPlayer
        ; LOGGED, because silence here cost two births. Without this line a
        ; rejected event and an event that never arrived look identical from
        ; outside, and the whole of the first investigation went the wrong way
        ; because of it.
        Diag(LOG_DEBUG(), "Labor from " + mother.GetDisplayName() + " ignored - father '" + \
            fatherNow + "' is not the player.")
        Return
    EndIf
    ; Capture the father if conception never told us - same reasoning as above.
    If StorageUtil.GetStringValue(mother, "SNKin_LiveFather", "") == "" && fatherNow != ""
        StorageUtil.SetStringValue(mother, "SNKin_LiveFather", fatherNow)
        StoreSetText(mother, "father", fatherNow)
    EndIf
    CaptureFatherRef(mother, aiIndex, False)
    StorageUtil.SetIntValue(mother, "SNKin_ByPlayer", 1)
    StorageUtil.SetFloatValue(mother, "SNKin_BornAt", Utility.GetCurrentGameTime())
    WatchAdd(mother)
    Diag(LOG_INFO(), "Labor: " + mother.GetDisplayName() + " delivered the player's child.")

    ; RECORD IT NOW when we own this childhood. Waiting for Fertility Mode to
    ; register the child would mean waiting for the day-ten maturation that
    ; taking the baby item exists to prevent - the circularity that made
    ; kinStageConfiscate inert. The watch list above still runs, because it
    ; costs nothing and is what the un-owned path depends on.
    If OwnsFmrBirth()
        Int dadId = 0
        Actor dad = Game.GetPlayer()
        If fatherNow == dad.GetDisplayName()
            dadId = dad.GetFormID()
        Else
            ; A FEMALE PLAYER'S CHILDREN HAVE AN NPC FATHER, and he needs the
            ; same reverse index a mother gets or he cannot speak about his own
            ; children. PersonIdByName returns 0 for ambiguity as well as
            ; absence, so two NPCs sharing a display name leave the link
            ; nameless rather than guessed - the rule the whole store follows.
            dadId = PersonIdByName(fatherNow)
        EndIf
        ClaimFmrBirth(mother, fatherNow, dadId)
    EndIf
EndEvent

String Function FatherNameAt(Int aiIndex)
    { The father's name for a tracked mother, CURRENT FIRST then LAST.

      THE ORDER IS THE WHOLE POINT, and reading it the other way round lost two
      births on the live save.

      FMR LISTENS TO ITS OWN EVENT. _JSW_BB_HandlerQuestAliasScript dispatches
      FertilityModeLabor at :1470, and its own OnFertilityModeLabor handler at
      :797 is what moves CurrentFather into LastFather at :807. So at the
      instant the event is broadcast, LastFather is still EMPTY and the father
      is in CurrentFather. Two independent SKSE listeners have no ordering
      guarantee between them, so reading LastFather here is a race we lose
      about as often as we win.

      Reading both, current first, is correct at every point in the sequence:
      before FMR's handler runs the answer is in CurrentFather, after it runs
      the answer is in LastFather, and only one of them is ever populated.

      FOR MONTHS ONLY THE FIRST HALF OF THAT WORKED. The CurrentFather check was
      written `current != None`, and comparing an array with the None literal
      leaves the compiler's temporary poisoned - the LastFather read reused it
      and came back empty every time, with an error that named neither. So every
      labour where Fertility Mode's handler ran first lost its father, which is
      what happened to Thora. The note in tools/check.ps1 has the mechanism. }
    If _store == None || aiIndex < 0
        Return ""
    EndIf
    If FmPlus()
        Return FmPlusFatherName(aiIndex)
    EndIf
    String[] current = _store.CurrentFather
    If current && aiIndex < current.Length && current[aiIndex] != ""
        Return current[aiIndex]
    EndIf
    String[] last = _store.LastFather
    If last && aiIndex < last.Length
        Return last[aiIndex]
    EndIf
    Return ""
EndFunction

Function CaptureFatherRef(Actor akMother, Int aiIndex, Bool abCurrent)
    { Stores the father as a FORM, not just a name.

      THE NAME ALONE MAKES THE MODEL ASYMMETRIC. A mother was recorded with a
      FormID and so could be asked "which children did you bear"; a father was
      recorded as a bare string and could not be asked anything. On a female-
      player playthrough that is the ENTIRE parent side missing - the NPC who
      fathered the child would answer known:0 forever.

      FMR has carried the Form all along and it was simply never read:
      CurrentFatherRef during pregnancy, LastFatherRef from labor until the
      child record is written. abCurrent selects which, because the conception
      event fires while it is still "current" and labor moves it to "last".

      Stored on the MOTHER because she is the one thing we can key on at this
      point - the child does not exist yet. RecordChild moves it onto the child
      when it does. Forms survive a save reload in StorageUtil; strings do not,
      which is why this is kept separately from SNKin_LiveFather rather than
      being derived from it. }
    If akMother == None || _store == None || aiIndex < 0
        Return
    EndIf
    ; CURRENT FIRST, THEN LAST - and abCurrent is now only a hint about which is
    ; more likely, never a restriction. Same race as FatherNameAt: FMR moves
    ; CurrentFatherRef into LastFatherRef inside its OWN handler for the very
    ; event that brought us here, so which one holds the father depends on
    ; whose listener ran first. Checking both removes the race entirely.
    Actor father = None
    If FmPlus()
        father = FmPlusFather(aiIndex)
    Else
        Form[] refs = _store.CurrentFatherRef
        If refs && aiIndex < refs.Length
            father = refs[aiIndex] as Actor
        EndIf
        If father == None
            refs = _store.LastFatherRef
            If refs && aiIndex < refs.Length
                father = refs[aiIndex] as Actor
            EndIf
        EndIf
    EndIf
    If father == None
        Return
    EndIf
    ; NOBODY FATHERS A CHILD ON THEMSELVES. FMR can leave the mother in her own
    ; father slot after a futa self-insemination, and 1.0.4 clears only the
    ; Current arrays for those records - LastFatherRef, which the fallback above
    ; reads, keeps the stale self-reference.
    ;
    ; Capturing nothing is right. A blank father renders as someone the child
    ; has not been told about; the mother named twice would render as
    ; established fact that she bore a child to herself.
    If father == akMother
        Diag(LOG_WARN(), "Ignoring a father reference that is " + \
            akMother.GetDisplayName() + " herself.")
        Return
    EndIf
    StorageUtil.SetFormValue(akMother, "SNKin_LiveFatherRef", father)
    Diag(LOG_DEBUG(), "Captured father reference " + father.GetDisplayName() + \
        " for " + akMother.GetDisplayName() + ".")
EndFunction

Event OnMotherDeath(Form akMother, Int aiWasPregnant, Int aiHadBaby)
    Actor mother = akMother as Actor
    If mother == None
        Return
    EndIf
    ; FERTILITY MODE SAYS "MOTHER" FOR EVERY WOMAN IT TRACKS, which includes
    ; radiant bandits it picked up an hour ago. Announcing each of those in the
    ; console read as Kinship tracking random NPCs, so only the ones this mod
    ; actually cares about - watched, or with children on the roster - are
    ; reported at info, and nothing is written onto anyone else.
    Bool watched = StorageUtil.FormListFind(None, "SNKin_Watch", mother) >= 0
    Bool hasKids = JsonUtil.IntListCount(StoreFile(), ParentPath(mother.GetFormID())) > 0
    If !watched && !hasKids
        Diag(LOG_DEBUG(), "Fertility Mode reports a tracked woman died: " + \
            mother.GetDisplayName() + " - not one Kinship follows.")
        Return
    EndIf
    ; Stop watching, but DO NOT touch her stored children. Death does not undo
    ; parentage, and a child asking after a mother who died is exactly the kind
    ; of thing this mod exists to make possible.
    If watched
        WatchRemove(mother)
        StorageUtil.SetIntValue(mother, "SNKin_Awaiting", 0)
    EndIf
    Diag(LOG_INFO(), "Mother died: " + mother.GetDisplayName() + " - unwatched, records kept.")
EndEvent

; ===========================================================================
; The watch list
;
; Deliberately a SMALL explicit list rather than a scan of FMR's TrackedActors,
; which holds up to 256 entries. Only women carrying or delivering the player's
; child are ever on it, so the poll below stays a handful of array reads.
; ===========================================================================

Function WatchAdd(Actor akActor)
    If akActor == None
        Return
    EndIf
    StorageUtil.FormListAdd(None, "SNKin_Watch", akActor, False)
EndFunction

Function WatchRemove(Actor akActor)
    If akActor == None
        Return
    EndIf
    StorageUtil.FormListRemove(None, "SNKin_Watch", akActor, True)
EndFunction

; ===========================================================================
; The poll
; ===========================================================================

Event OnUpdate()
    { The deferred re-anchor, five real seconds after a load.

      ONE JOB, deliberately. This is not a second poll and must not become
      one: OnUpdateGameTime is the mod's actual heartbeat, and anything that
      belongs on a schedule belongs there. Nothing re-arms this, so it fires
      exactly once per Bootstrap. }
    If _ready && IsEnabled()
        ReanchorAll()
    EndIf
EndEvent

Event OnUpdateGameTime()
    { Game-time poll, matched to FMR's own cadence. FMR drives its whole
      simulation from RegisterForSingleUpdateGameTime(PollingInterval), so
      polling faster than it updates cannot find anything sooner and only
      spends Papyrus budget.

      ONUPDATEGAMETIME, NOT ONUPDATE. These are different events and the
      registration picks which one fires:

          RegisterForSingleUpdate(seconds)       -> OnUpdate()
          RegisterForSingleUpdateGameTime(hours) -> OnUpdateGameTime()

      This script registered the GAME TIME one and implemented the REAL TIME
      one, so the poll never fired even once. Papyrus reports nothing for this:
      no error, no warning, just an event that is never raised.

      It went unnoticed for the mod's whole life because Bootstrap also sweeps,
      and Bootstrap runs on every game load - so during development, where a
      save is loaded every few minutes, the sweep appeared to work. It only
      showed up in a long uninterrupted session: Fertility Mode kept polling on
      its own timer while this mod went silent for forty-three real minutes,
      and every sweep in the entire log turned out to be preceded by a
      "Bridge ready" line. }
    If _ready && IsEnabled()
        Sweep()
    EndIf
    RegisterForSingleUpdateGameTime(PollHours())
EndEvent

Function Sweep()
    { Two jobs, in order: notice deliveries, then notice new children.

      They are separate because FMR separates them. CheckBabyGrowth clears
      BabyAdded BEFORE calling GenerateName, and GenerateName BLOCKS on a menu
      the player may leave open indefinitely - so the delivery transition and
      the child record can land in different polls, or the same one, and this
      must be correct either way.

      NO LONGER REFUSES WITHOUT FERTILITY MODE. This used to return here, which
      meant every pass below it - the stage clock, the exports, the drift
      repair - existed only for people running FMR. The six passes that read
      FMR's arrays decline on their own now; the rest are about OUR records and
      have never needed it. }

    ; RE-ENTRANCY GUARD, and it is not theoretical. On the first live run this
    ; ran EIGHT times concurrently: the quest OnInit, the alias OnInit and
    ; OnPlayerLoadGame all call Bootstrap with abForce, which by design defeats
    ; the time debounce, and orphaned quest instances left by an earlier
    ; install added more. The log showed 8 seed passes and 62 "Recorded child"
    ; lines for 23 children.
    ;
    ; The end state happened to be correct, because StringListAdd deduplicates
    ; and the record writes are idempotent. Two things were NOT safe:
    ;
    ;   - FOUR concurrent schema migrations each called ClearAll. Had a mother
    ;     been entered by hand, one migration could have wiped what another had
    ;     just rebuilt.
    ;   - ClaimAwaitingMother mutates SNKin_Awaiting. Two sweeps racing it
    ;     could hand the same mother to two children, or clear her flag between
    ;     one sweep's count and its claim.
    ;
    ; A MEMBER FLAG IS NOT ENOUGH, and a live save proved it.
    ;
    ; The claim used to be that "every caller is on the same script instance".
    ; It is false, and MigrateStore's own comment already said so - eight
    ; concurrent sweeps were observed on the first live run. The evidence turned
    ; up again in the log of a real birth: every line doubled, "Remembered 70
    ; new person/people" twice, and a tie's shortlist copied onto the child
    ; TWICE, giving six candidate entries where three were found.
    ;
    ; _sweeping guards one instance against itself and nothing against the
    ; others. So this takes the same process-wide lock MigrateStore does, with
    ; the same staleness escape - Papyrus has no try/finally, and a holder that
    ; died mid-sweep would otherwise stop every later sweep forever.
    ; A BARE BOOLEAN HERE WAS A PERMANENT FAILURE WAITING TO HAPPEN. Papyrus
    ; has no try/finally, so any error between setting it and clearing it would
    ; block this instance's sweep FOREVER - and with the poll now actually
    ; firing, that would take the whole mod down silently rather than costing
    ; one pass. Stamped instead, with the same staleness escape the schema lock
    ; and the process-wide lock below already use.
    Float lockNow = Utility.GetCurrentRealTime()
    If _sweepingSince > 0.0 && _sweepingSince <= lockNow && \
            (lockNow - _sweepingSince) < 30.0
        Return
    EndIf
    Float lockHeld = StorageUtil.GetFloatValue(None, "SNKin_SweepLock", 0.0)
    ; held > now means the value came from a previous session: real time counts
    ; from launch and resets, the same trap the Bootstrap debounce documents.
    If lockHeld > 0.0 && lockHeld <= lockNow && (lockNow - lockHeld) < 30.0
        Return
    EndIf
    If lockHeld > 0.0 && lockHeld <= lockNow
        ReportUnfinishedSweep(lockNow - lockHeld)
    EndIf
    StorageUtil.SetFloatValue(None, "SNKin_SweepLock", lockNow)
    _sweepingSince = lockNow

    NoteStagesSwitch()
    SweepAt("MigrateStore")
    MigrateStore()
    ; AFTER the schema migration, which may already have swept, and before
    ; anything reads a parent id. A reshuffled load order breaks records
    ; silently; this is the only thing that notices.
    SweepAt("CheckLoadOrderDrift")
    CheckLoadOrderDrift()
    SweepAt("SeedPass")
    SeedPass()
    SweepAt("RememberPeople")
    RememberPeople()
    ; AFTER RememberPeople, never before: it resolves names against the roster,
    ; so the roster has to be current or a name that could have been linked this
    ; sweep is left for the next one.
    SweepAt("RepairParentIds")
    RepairParentIds()
    SweepAt("NoteDeliveries")
    NoteDeliveries()
    SweepAt("NoteNewChildren")
    NoteNewChildren()
    StorageUtil.UnsetIntValue(None, "SNKin_SeedBatch")
    ; Beeing Female's children arrive as spawned actors rather than through a
    ; registration array, so they are picked up by walking its own live list.
    ; Returns immediately when Beeing Female is absent.
    SweepAt("NoteBfChildren")
    NoteBfChildren()
    SweepAt("DetectBfGrowUp")
    DetectBfGrowUp()
    ; Babies already on the way when the feature was switched on. Runs before
    ; the naming prompt so an adopted birth can be named in the same sweep.
    SweepAt("AdoptInFlightBirths")
    AdoptInFlightBirths()
    ; Asks for one deferred name, and only when the player is able to answer.
    SweepAt("PromptPendingNames")
    PromptPendingNames()
    SweepAt("BindSpawnedChildren")
    BindSpawnedChildren()
    SweepAt("ReleaseDeadGrownSlots")
    ReleaseDeadGrownSlots(False)
    ; LAST, and it has to be. It publishes what the passes above just decided,
    ; so anything running earlier would export the previous sweep's answer.
    SweepAt("RefreshKinshipExports")
    RefreshKinshipExports()

    SweepAt("")
    _sweepingSince = 0.0
    StorageUtil.SetFloatValue(None, "SNKin_SweepLock", 0.0)
EndFunction

Function NoteStagesSwitch() Global
    { Records WHEN life stages were switched on, as soon as they are on.

      RefreshChildStage plants any child recorded before that moment at the
      backfill stage, because its birth stamp is only when the record was made.
      This moment used to be stamped lazily - on first contact with a stageless
      child. On an existing roster that is fine. On a NEW GAME the first stageless
      child is the first baby, so "switched on" became that baby's own birth
      instant, the baby predated it, and it was planted straight at Child.

      Stamped here on every sweep instead, which on a new game is long before any
      birth. Cleared while stages are off, so switching them back on later plants
      exactly the children recorded in between - what the setting promises. }
    Float since = JsonUtil.GetFloatValue(StoreFile(), "stagesEnabledAt", 0.0)
    If StagesEnabled()
        If since <= 0.0
            JsonUtil.SetFloatValue(StoreFile(), "stagesEnabledAt", Utility.GetCurrentGameTime())
            JsonUtil.Save(StoreFile())
        EndIf
    ElseIf since > 0.0
        JsonUtil.SetFloatValue(StoreFile(), "stagesEnabledAt", 0.0)
        JsonUtil.Save(StoreFile())
    EndIf
EndFunction

Function SweepAt(String asStep)
    { Where the running check has got to. Read only if it never finishes. }
    StorageUtil.SetStringValue(None, "SNKin_SweepStep", asStep)
EndFunction

Function ReportUnfinishedSweep(Float afSeconds)
    { Names where an unfinished check stopped, when a later one takes over.

      THE SENNA INVESTIGATION TOOK A 100MB PAPYRUS LOG TO ANSWER a question
      this line answers directly. A check that waits on a locked actor never
      errors and never returns, so from the outside it looks like the mod simply
      went quiet.

      Worded as "has not finished" rather than "is stuck": under heavy script
      lag a check can genuinely take longer than the thirty seconds the lock
      allows, and the same line then means slow, not blocked. A repeat naming
      the same character is the signature of blocked.

      The character is shown as the Form itself, which Papyrus prints as its
      FormID without calling anything on it - asking a locked actor for their
      name would stop this check in the same place.

      Held in a one-entry StorageUtil form LIST rather than a form value, so it
      is never cleared by storing None - see RememberOnce for why 1.9.7 keeps to
      calls 1.9.3 already made. }
    String stepName = StorageUtil.GetStringValue(None, "SNKin_SweepStep", "")
    If stepName == ""
        stepName = "an unknown step"
    EndIf
    Form who = None
    If StorageUtil.FormListCount(None, "SNKin_SweepWho") > 0
        who = StorageUtil.FormListGet(None, "SNKin_SweepWho", 0)
    EndIf
    String msg = "The previous check has not finished after " + (afSeconds as Int) + \
        "s. It was last at " + stepName
    If who != None
        msg += ", waiting on " + who + ". If this repeats naming the same " + \
            "character, another mod's script is holding them, and anything else " + \
            "that touches them will stall too - look them up with 'prid' plus " + \
            "that FormID in the console"
    EndIf
    Diag(LOG_WARN(), msg + ". Starting a fresh check.")
    ; Taken off once reported, so a later report cannot name a stale character.
    ; A check that does come back removes its own entry anyway.
    If who != None
        StorageUtil.FormListRemove(None, "SNKin_SweepWho", who, True)
    EndIf
EndFunction

Function RememberPeople()
    { Accumulates a PERMANENT roster of everyone who could plausibly be a
      parent, so the editor has something to offer that FMR cannot take away.

      THIS EXISTS BECAUSE FMR'S LISTS EVAPORATE. Every recovery path that read
      TrackedActors has now failed the same way three times: Camilla and Ganna,
      then Danica and Nilsine, all pruned out of FMR's tracking within game
      hours of their babies maturing. At that point they cannot be named, cannot
      be offered in a list, and cannot be assigned except by physically walking
      up to them.

      A name and a FormID cost nothing to keep. Anyone FMR has EVER tracked
      while this mod was running is remembered here, in our own JSON, and stays
      selectable forever - including after FMR has forgotten them entirely.

      Two aligned lists rather than one keyed object, matching how candidates
      are stored: duplicates are impossible because entries are deduped by ID
      before insertion, so the alignment cannot drift.

      THE FMR ARRAYS ARE ONE SOURCE, NOT THE REASON THIS RUNS. It used to
      decline outright without them, which left an install with no fertility
      mod holding an empty parent editor - including no PLAYER, who is the one
      entry an adoption actually needs. }
    MigratePeople()

    ; THE PLAYER IS ALWAYS A CANDIDATE PARENT and was missing entirely - he is
    ; the father of nearly every child in the store, yet appeared in no
    ; dropdown, because the roster was seeded only from FMR's arrays and from
    ; recorded fatherIds, which were still 0 on older records.
    String seenKey = SeenKey()
    SeedSeen(seenKey)
    Int added = RememberOnce(Game.GetPlayer(), seenKey)

    ; BOTH of FMR's arrays. TrackedActors holds the women it follows cycles
    ; for; TrackedFathers holds the men it has recorded as fathers. Reading only
    ; the first is why the Father dropdown offered nothing but women - there
    ; were no men in the roster at all.
    If _store != None
        added = RememberFrom(_store.TrackedActors, added, seenKey)
        added = RememberFrom(_store.TrackedFathers, added, seenKey)
    EndIf
    ; Also seed from parents ALREADY recorded, so the editor is useful on the
    ; very first run rather than only for people met afterwards. Without this
    ; the roster starts empty and every mother recorded before today - Kayla,
    ; Camilla, Elisif and the rest - would be unavailable in the dropdown
    ; despite being right there in the store.
    ;
    ; COUNTED ONLY WHEN SOMEONE IS ACTUALLY NEW. This used to add one for every
    ; recorded parent whether or not they were already known, so every hourly
    ; check announced "Remembered 112 new person/people" about a roster that had
    ; not changed in days.
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int c = 0
    While c < n
        Int mId = JsonUtil.GetIntValue(StoreFile(), "child." + c + ".motherId", 0)
        If mId != 0
            added += RememberOnce(Game.GetFormEx(mId) as Actor, seenKey)
        EndIf
        Int fId = JsonUtil.GetIntValue(StoreFile(), "child." + c + ".fatherId", 0)
        If fId != 0
            added += RememberOnce(Game.GetFormEx(fId) as Actor, seenKey)
        EndIf
        c += 1
    EndWhile

    If added > 0
        JsonUtil.Save(StoreFile())
        Diag(LOG_INFO(), "Remembered " + added + " new person/people for the parent editor (" + \
            JsonUtil.IntListCount(StoreFile(), "people.ids") + " known).")
    EndIf
EndFunction

Int Function RememberFrom(Form[] akSource, Int aiAlready, String asSeenKey)
    { Adds the unseen actors from one FMR array, recording each one's SEX so
      the editor can offer men for fathers and women for mothers. Returns the
      running total added. }
    If !akSource
        Return aiAlready
    EndIf
    Int added = aiAlready
    Int i = 0
    While i < akSource.Length
        added += RememberOnce(akSource[i] as Actor, asSeenKey)
        i += 1
    EndWhile
    Return added
EndFunction

String Function SeenKey() Global
    { The StorageUtil key that marks a character as already met, for THIS store.

      The marks live in the co-save, keyed on the character; the roster lives in
      a JSON file. A token written into that file at creation ties the two
      together: delete or replace the roster and its token goes with it, every
      old mark stops matching, and everyone is met again - rather than being
      skipped forever by marks that outlived the roster they described. }
    Int token = JsonUtil.GetIntValue(StoreFile(), "seenToken", 0)
    If token == 0
        token = Utility.RandomInt(1, 2000000000)
        JsonUtil.SetIntValue(StoreFile(), "seenToken", token)
        JsonUtil.Save(StoreFile())
    EndIf
    Return "SNKin_Seen." + token
EndFunction

Function SeedSeen(String asSeenKey) Global
    { Marks everyone the roster already knows as met, once per save.

      Without this the first check after updating would meet all two hundred
      known people again - calling into every one of them - and on a save where
      one of them is locked, that first check is exactly where it would stop.
      Game.GetFormEx takes an id and calls nothing on the actor it returns, and
      StorageUtil takes the actor as an argument, so this reaches everyone
      already known without touching any of them.

      The done-flag is in the co-save beside the marks, not in the JSON: load
      an older save and both are gone together, so the seed simply runs again.

      1.9.5 and 1.9.6 kept this list in the JSON as "people.seen", with the flag
      "peopleSeenSchema". Both are left where they are: nothing reads them, and
      removing them would take the very JsonUtil form call this version exists
      to stop making. }
    If StorageUtil.GetIntValue(None, asSeenKey + ".seeded", 0) == 1
        Return
    EndIf
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int i = 0
    While i < n
        Form f = Game.GetFormEx(JsonUtil.IntListGet(StoreFile(), "people.ids", i))
        If f != None
            StorageUtil.SetIntValue(f, asSeenKey, 1)
        EndIf
        i += 1
    EndWhile
    StorageUtil.SetIntValue(None, asSeenKey + ".seeded", 1)
EndFunction

Int Function RememberOnce(Actor akActor, String asSeenKey) Global
    { AppendPerson for the hourly passes, which touch each person ONCE EVER
      rather than once an hour. Returns 1 when a new person was recorded.

      AN HOURLY CHECK THAT CALLS INTO EVERY TRACKED ACTOR IS AS FRAGILE AS THE
      MOST FRAGILE OF THEM. Papyrus serialises calls on an object, and a call
      on one whose lock another script never gives back waits forever - there
      is no timeout. Senna was that actor: something left her locked, and the
      check stopped dead at her GetFormID, hour after hour, taking births,
      ageing and exports with it. It only ever reached her to learn what the
      roster already said.

      So the question "have we met them" is now asked WITHOUT calling anything
      on them. StorageUtil.GetIntValue is a global function that takes the
      actor as an argument, and passing an object touches no lock; GetFormID,
      GetDisplayName and GetSex are calls ON the actor, and do. Only someone
      genuinely new is called into, once, and then marked.

      A MARK ON THE CHARACTER, NOT A LIST IN THE JSON - and only calls 1.9.3
      already made. 1.9.5 kept the met list as a JsonUtil form list, the first
      game objects this mod ever wrote into a JSON file, and cleared the
      breadcrumb below by storing None in a form value, which 1.9.3 never did
      either. A Skyrim VR player reported a silent crash to desktop on later
      versions, and their log stopped right before this call. Keyed per
      character in the co-save is how SNKin_ByPlayer has worked since long
      before 1.9.3, on every runtime, so it is what this uses. SeenKey ties the
      marks to the roster they describe.

      Explicit choices - RememberPerson, from the panel and the crosshair - still
      go straight to AppendPerson; this is only the sweep. }
    If akActor == None
        Return 0
    EndIf
    If StorageUtil.GetIntValue(akActor, asSeenKey, 0) == 1
        Return 0
    EndIf
    ; The breadcrumb Sweep reports if this call never returns.
    StorageUtil.FormListAdd(None, "SNKin_SweepWho", akActor, False)
    Int before = JsonUtil.IntListCount(StoreFile(), "people.ids")
    AppendPerson(akActor)
    StorageUtil.SetIntValue(akActor, asSeenKey, 1)
    StorageUtil.FormListRemove(None, "SNKin_SweepWho", akActor, True)
    If JsonUtil.IntListCount(StoreFile(), "people.ids") > before
        Return 1
    EndIf
    Return 0
EndFunction

Function AppendPerson(Actor akActor) Global
    { One KEYED RECORD per person, not three parallel lists.

      THE PARALLEL-LIST DESIGN FAILED IN PRODUCTION. people.ids, people.names
      and people.sex were kept index-aligned by only ever appending together -
      and they drifted anyway: 206 ids against 266 sex entries, twelve exact
      duplicate FormIDs, and a female showing up under Fathers because the sex
      being read belonged to somebody else entirely.

      An invariant maintained by discipline across several call sites is not an
      invariant. Now each person is person.<id>.name and person.<id>.sex, which
      cannot misalign because there is nothing to align: the id IS the key.
      people.ids survives only as an enumeration index, and dedupe asks whether
      the record already exists rather than searching a list.

      Sex is 0 male, 1 female, matching GetSex, with -1 for unresolved. }
    If akActor == None
        Return
    EndIf
    Int id = akActor.GetFormID()
    If id == 0
        Return
    EndIf
    ; The record's own existence is the dedupe test - no list search, so a
    ; failed IntListFind cannot admit a duplicate.
    If JsonUtil.GetStringValue(StoreFile(), "person." + id + ".name", "") != ""
        Return
    EndIf

    ; AND THE SAME FORM UNDER A DIFFERENT RUNTIME ID. A light plugin's FormID
    ; encodes its load order position, so adding or removing any mod renumbers
    ; every ESL-sourced form and this function would file the same follower
    ; again. One accumulated four entries that way, three of them unusable.
    ;
    ; Keyed on name plus LOCAL id: the local is arithmetic on the id and holds
    ; across any load order, while the plugin name needs a live lookup that a
    ; stale index answers wrongly. O(1), because the alternative is scanning
    ; two hundred people on every add.
    String pk = "pkey." + akActor.GetDisplayName() + "." + LocalFormId(id)
    If IsLightFormId(id)
        pk += ".L"
    EndIf
    Int known = JsonUtil.GetIntValue(StoreFile(), pk, 0)
    If known != 0 && known != id && Game.GetFormEx(known) != None
        Return
    EndIf
    JsonUtil.SetIntValue(StoreFile(), pk, id)

    ; THE SOURCE PLUGIN, CAPTURED NOW WHILE THE FORM IS STILL ALIVE.
    ;
    ; This is the whole difference between a repairable record and a lost one. A
    ; dead FormID cannot be decoded after the fact - its index names whatever mod
    ; occupies that slot today, and three dead entries for one follower decoded
    ; to cowperktree.esp, companionsskillltree.esp and mawassets.esp. Written
    ; here, the pair survives any reshuffle and repair becomes a direct lookup
    ; rather than a search for a surviving twin.
    ;
    ; Runtime spawns get "" and are skipped: they have no source file and cannot
    ; outlive the save anyway.
    String plug = SourcePlugin(id)
    If plug != ""
        JsonUtil.SetStringValue(StoreFile(), "person." + id + ".plugin", plug)
        JsonUtil.SetIntValue(StoreFile(), "person." + id + ".local", LocalFormId(id))
    EndIf
    Int sex = -1
    If akActor.GetActorBase() != None
        sex = akActor.GetActorBase().GetSex()
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "person." + id + ".name", akActor.GetDisplayName())
    JsonUtil.SetIntValue(StoreFile(), "person." + id + ".sex", sex)
    JsonUtil.IntListAdd(StoreFile(), "people.ids", id, False)
EndFunction

Function MigratePeople() Global
    { Converts the old parallel-list roster to keyed records, ONCE.

      The old lists are known to be corrupt on at least one live save -
      duplicated ids and a sex list 60 entries longer than the id list - so this
      does not attempt to preserve them faithfully. It re-derives each person
      from their FormID, which is the one field that was never in doubt, and
      discards the rest. Anything unresolvable is simply dropped and will be
      re-learned the next time FMR reports them. }
    If JsonUtil.GetIntValue(StoreFile(), "peopleSchema", 0) == 1
        Return
    EndIf
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int kept = 0
    Int i = 0
    While i < n
        Int id = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        Actor a = Game.GetFormEx(id) as Actor
        If a != None
            ; AppendPerson re-adds to people.ids, so clear it first or every
            ; surviving entry would be listed twice over.
            kept += 1
        EndIf
        i += 1
    EndWhile

    ; Rebuild from scratch: wipe the index, then re-add what resolves.
    Form[] resolved = new Form[128]
    Int r = 0
    i = 0
    While i < n && r < 128
        Actor a = Game.GetFormEx(JsonUtil.IntListGet(StoreFile(), "people.ids", i)) as Actor
        If a != None && resolved.Find(a) < 0
            resolved[r] = a
            r += 1
        EndIf
        i += 1
    EndWhile

    JsonUtil.IntListClear(StoreFile(), "people.ids")
    JsonUtil.StringListClear(StoreFile(), "people.names")
    JsonUtil.IntListClear(StoreFile(), "people.sex")
    i = 0
    While i < r
        AppendPerson(resolved[i] as Actor)
        i += 1
    EndWhile
    JsonUtil.SetIntValue(StoreFile(), "peopleSchema", 1)
    JsonUtil.Save(StoreFile())
    Diag(LOG_WARN(), "Rebuilt the people roster as keyed records: " + n + \
        " old entries in, " + r + " distinct people out.")
EndFunction

Function RememberPerson(Actor akActor) Global
    { Adds one actor to the permanent roster. Called whenever a parent is set,
      so anyone chosen by hand - via the crosshair, say - remains offerable
      later even if FMR never tracked them at all. }
    If akActor == None
        Return
    EndIf
    AppendPerson(akActor)
    JsonUtil.Save(StoreFile())
EndFunction

Function SeedPass()
    { Runs exactly once, on the first sweep after installation.

      Children who already existed cannot have their MOTHER recovered - FMR
      never stored it, and there is nothing in the save that implies it. Their
      FATHER is recoverable, because PlayerChildName only ever receives the
      player's children, so seeding records the father and leaves the mother
      blank for SetParentage to fill in by hand.

      With seeding off, the pre-existing names go on an `ignored` list instead.
      That is NOT the same as doing nothing: without it, the very first sweep
      would see every old child as brand new and record it anyway, which is
      precisely what the setting is meant to prevent. }
    If _store == None
        ; Nothing to seed FROM. Not marked seeded either: install FMR later and
        ; this still gets its one pass.
        Return
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "seeded", 0) == 1
        Return
    EndIf
    String[] names = _store.PlayerChildName
    ; FMR has not finished initialising its arrays. Retry on the next poll
    ; rather than burning the one-shot seed on an empty read - marking seeded
    ; here would permanently skip every child the player already has.
    ;
    ; COMPARED AGAINST A TYPED NONE, NOT THE LITERAL - see the note on arrays
    ; and None in tools/check.ps1.
    ; Every other array check in this file uses !names, but that cannot be used
    ; here: an EMPTY list is a real answer (no children yet, seed nothing and
    ; mark it done), and only a list that does not exist means "not ready".
    String[] notYet
    If names == notYet
        Return
    EndIf

    Int seededNames = 0
    If !SeedExisting()
        Int i = 0
        While i < names.Length
            If names[i] != ""
                JsonUtil.StringListAdd(StoreFile(), "ignored", names[i], False)
            EndIf
            i += 1
        EndWhile
        Diag(LOG_INFO(), "Seeding disabled - existing children ignored, only future births tracked.")
    Else
        Diag(LOG_INFO(), "First sweep: seeding existing children with the player as their parent.")
        ; RecordChild reads this to tell the seed batch from a birth. Cleared
        ; by the sweep straight after NoteNewChildren records the batch.
        StorageUtil.SetIntValue(None, "SNKin_SeedBatch", 1)
        Int j = 0
        While j < names.Length
            If names[j] != ""
                seededNames += 1
            EndIf
            j += 1
        EndWhile
    EndIf

    JsonUtil.SetIntValue(StoreFile(), "seeded", 1)
    ; WHEN, not just whether. Every child seeded in this pass gets `born` set to
    ; this instant, because that is when the record was made - it says nothing
    ; about their age. Life stages need to tell those apart from genuine births:
    ; a child born at 177.9 really is a newborn, while twenty-three children all
    ; born at 163.13 are one seeding batch of unknown ages wearing a timestamp.
    ; Without this the two are indistinguishable and every seeded child has to
    ; be planted by hand.
    ;
    ; ONLY WHEN SOMETHING WAS SEEDED. The stamp opens a window that plants
    ; everything recorded inside it. On a new game the list is empty - and with
    ; Take Fertility Mode's Baby Item on it stays empty, so this pass could
    ; first succeed right beside the first birth and plant that newborn at
    ; Child. No batch, no window.
    If seededNames > 0
        JsonUtil.SetFloatValue(StoreFile(), "seedAt", Utility.GetCurrentGameTime())
    EndIf
    JsonUtil.Save(StoreFile())
EndFunction

Function AdoptBabiesInFlight()
    { Picks up mothers who are ALREADY carrying the player's baby at install.

      Their labor fired before this mod existed, so OnLabor never saw it and
      they are on no watch list. Without this they would deliver into a child
      record with no mother, for no reason the player could ever discover.

      The window is identifiable precisely: BabyAdded > 0 means a baby item is
      being carried, and LastFather still holds the father's name because
      CheckBabyGrowth does not clear it until the child record is written. Both
      conditions are true only during exactly this window.

      A ONE-TIME bounded scan over TrackedActors (up to 256), which is why it
      lives in the seed pass and not in the poll. }
    If _store == None
        Return
    EndIf
    Form[] tracked = _store.TrackedActors
    Float[] babyAdded = _store.BabyAdded
    If !tracked || !babyAdded
        Return
    EndIf
    String playerName = Game.GetPlayer().GetDisplayName()
    Int adopted = 0
    Int i = 0
    While i < tracked.Length
        Actor mother = tracked[i] as Actor
        ; FatherNameAt, not LastFather directly - same current-then-last
        ; reasoning, and this runs at an arbitrary moment in FMR's cycle rather
        ; than at a known point in it.
        ; NO FATHER-NAME FILTER. It used to require FatherNameAt == the player,
        ; and on the live save that is EMPTY for every carrying mother - so this
        ; adopted nobody and two births went unwatched. (It was not really
        ; empty: the name was in LastFather, which FatherNameAt could not read
        ; until 1.9.6. The filter stays gone either way.) Carrying a baby at all
        ; is enough to be worth watching; FMR only ever creates a child record
        ; for the player's children anyway (the gate in CheckBabyGrowth), so a
        ; mother watched in vain simply never produces one.
        If mother != None && i < babyAdded.Length && \
           StorageUtil.GetIntValue(mother, "SNKin_ByPlayer", 0) != 1
            If babyAdded[i] > 0.0
                StorageUtil.SetIntValue(mother, "SNKin_ByPlayer", 1)
                StorageUtil.SetStringValue(mother, "SNKin_LiveFather", playerName)
                StoreSetText(mother, "father", playerName)
                ; Take the father REFERENCE too, not just the name. Omitting
                ; this is why Gaius has a father called Haruk and a fatherId of
                ; 0. Usually the arrays are empty by now - which is why the name
                ; fallback exists - but when FMR still holds a real NPC father
                ; this is the only chance to capture him, and on a female-player
                ; save he is the only parent worth recording an ID for.
                CaptureFatherRef(mother, i, True)
                ; Seed the transition watcher with the CURRENT value, so the
                ; fall to 0.0 is still seen as a transition rather than being
                ; mistaken for the -1.0 "never looked" state.
                StorageUtil.SetFloatValue(mother, "SNKin_LastBaby", babyAdded[i])
                WatchAdd(mother)
                adopted += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    If adopted > 0
        Diag(LOG_INFO(), "Adopted " + adopted + " mother(s) already carrying the player's baby.")
    EndIf
EndFunction

Function NoteDeliveries()
    { Watches BabyAdded fall from >0 to 0, which is FMR's own signal that a
      baby has finished growing and a child record is about to be written. }
    If _store == None
        Return
    EndIf
    Form[] tracked = _store.TrackedActors
    If !tracked || tracked.Length == 0
        Return
    EndIf
    Float[] babyAdded = _store.BabyAdded
    If !babyAdded
        Return
    EndIf

    Int i = StorageUtil.FormListCount(None, "SNKin_Watch")
    While i > 0
        i -= 1
        Actor mother = StorageUtil.FormListGet(None, "SNKin_Watch", i) as Actor
        If mother != None
            Int idx = tracked.Find(mother)
            If idx >= 0 && idx < babyAdded.Length
                Float prev = StorageUtil.GetFloatValue(mother, "SNKin_LastBaby", -1.0)
                Float cur = babyAdded[idx]
                StorageUtil.SetFloatValue(mother, "SNKin_LastBaby", cur)
                If prev > 0.0 && cur == 0.0
                    ; Her baby just matured into a child record.
                    StorageUtil.SetIntValue(mother, "SNKin_Awaiting", 1)
                    ; STAMPED WITH WHEN SHE GAVE BIRTH, NOT WHEN WE NOTICED.
                    ;
                    ; `prev` is her own BabyAdded - the moment Fertility Mode
                    ; handed her the baby item. GetCurrentGameTime() was the
                    ; moment this sweep ran, which is the same value for every
                    ; mother noticed in the same pass, and that is what produced
                    ; false ties on a live save: Fenja and Hermir delivered an
                    ; hour apart (181.5910 against 181.6342) and were recorded
                    ; as indistinguishable, because the evidence that separated
                    ; them was overwritten with "now".
                    ;
                    ; The sweep runs hourly, so anything finer than an hour was
                    ; being thrown away every single time. This keeps it.
                    StorageUtil.SetFloatValue(mother, "SNKin_AwaitingAt", prev)
                    ; TWO CLOCKS, BECAUSE THEY ANSWER TWO QUESTIONS.
                    ;
                    ; AwaitingAt is WHEN SHE GAVE BIRTH and orders the claim -
                    ; the earliest delivery is matched first. AwaitingSince is
                    ; WHEN WE NOTICED and drives expiry, which asks how long a
                    ; flag has gone unresolved.
                    ;
                    ; Conflating them retires a mother the moment she becomes
                    ; relevant. Ingun Black-Briar's baby took twenty-two days to
                    ; mature, so the instant her flag was raised it was already
                    ; older than the staleness window and was retired 0.9 days
                    ; later - discarding a delivery that had only just happened.
                    StorageUtil.SetFloatValue(mother, "SNKin_AwaitingSince", \
                        Utility.GetCurrentGameTime())
                    Diag(LOG_INFO(), "Delivery matured: " + mother.GetDisplayName() + " awaiting a child record.")
                EndIf
            EndIf
        EndIf
    EndWhile
EndFunction

Function NoteNewChildren()
    { Reconciles FMR's PlayerChildName array against our roster.

      Keyed on NAME, not on array index: FMR's PlayerChildRemove SHIFTS every
      later entry down, so an index is not a stable identity. FMR enforces name
      uniqueness at naming time (PlayerChildName.Find(proposedName) == -1), so
      a name is. }
    If _store == None
        Return
    EndIf
    String[] names = _store.PlayerChildName
    If !names || names.Length == 0
        Return
    EndIf
    Int[] genders = _store.PlayerChildGender
    String[] races
    String[] fathers
    If FmPlus()
        ; FM+ keeps races as forms and has no father-name array at all.
        races = SNKin_Native.FmStrings("PlayerChildRace")
        fathers = SNKin_Native.FmStrings("PlayerChildFatherName")
    Else
        races = _store.PlayerChildRace
        fathers = _store.PlayerChildFatherName
    EndIf

    Int i = 0
    While i < names.Length
        String nm = names[i]
        If nm != "" && !HasChild(nm)
            String gender = ""
            If genders && i < genders.Length && genders[i] == 1
                gender = "daughter"
            ElseIf genders && i < genders.Length
                gender = "son"
            EndIf
            ; NOT "race" - Race is a Papyrus type, and naming a local after one
            ; fails with "cannot name a variable or property the same as a
            ; known type or script".
            String raceName = ""
            If races && i < races.Length
                raceName = races[i]
            EndIf
            String fmrFather = ""
            If fathers && i < fathers.Length
                fmrFather = fathers[i]
            EndIf
            ; The duplicate guard lives in RecordChild, where the mother has
            ; actually been resolved. Testing it here would only know that SOME
            ; claimed birth was pending, not whether it was THIS one - and would
            ; drop a legitimate child whenever an unrelated claim was in flight.
            RecordChild(nm, gender, raceName, fmrFather)
        EndIf
        i += 1
    EndWhile
EndFunction

Function RecordChild(String asName, String asGender, String asRace, String asFmrFather)
    { Writes one child. FAILS CLOSED on maternity: an unresolvable mother
      records the father link only and leaves the mother blank forever rather
      than guessing. A wrong mother is permanent, is rendered as fact, and is
      worse than silence. }
    Actor mother = ClaimAwaitingMother()

    ; FALLBACK: nothing was awaiting, so ask FMR's data who just matured.
    ;
    ; This is not belt-and-braces, it is the path that actually works. The watch
    ; list depends on having captured a labour, which depends on the father's
    ; name being readable at that instant - and on the live save it is empty for
    ; every carrying mother, so the watch list stayed empty through two real
    ; births. Deriving the answer from state at record time needs nothing to
    ; have been observed ten days earlier.
    ;
    ; A tolerance of one day: the only imprecision is our poll interval and
    ; FMR's, both an hour or less, so a day is generous without being loose
    ; enough to pull in an unrelated birth.
    ; DERIVED HERE, NEVER HANDED OVER FROM ClaimAwaitingMother.
    ;
    ; The shortlist used to be passed through a _tieCandidates member variable
    ; set inside ClaimAwaitingMother. On the live save that silently arrived
    ; EMPTY: Danica and Nilsine tied, the tie was detected and logged, and both
    ; children were still written with no mother and no candidates. The same
    ; JsonUtil calls invoked from ResolveByBirthSignature - which builds its
    ; list in a LOCAL - worked on the very same records moments later, which is
    ; what identified the hand-off rather than the write as the fault.
    ;
    ; Rather than chase why a member array does not survive the call, the
    ; hand-off is gone: the shortlist is computed where it is consumed, by the
    ; one method already proven to work. ClaimAwaitingMother now only answers
    ; the yes/no question it is named for.
    Form[] shortlist
    If mother == None
        ; THE TIE'S OWN LIST FIRST, written by ClaimAwaitingMother at the instant
        ; it detected the tie. It needs nothing from FMR and no time window, so
        ; it is right even when FMR has already moved on - the case that left
        ; Almed with a logged tie and an empty shortlist.
        shortlist = PendingCandidates()
        If shortlist.Length == 0
            ; Nothing was flagged. Fall back to reading who matured, which also
            ; covers births the watch list never saw at all.
            shortlist = MothersMaturedRecently(1.0)
        EndIf
        If shortlist.Length == 1
            mother = shortlist[0] as Actor
            Diag(LOG_INFO(), "No single watched mother, but " + mother.GetDisplayName() + \
                " is the only one whose baby matured just now.")
        ElseIf shortlist.Length > 1
            Diag(LOG_WARN(), shortlist.Length + " mothers matured together - recording a " + \
                "candidate list instead of guessing.")
        EndIf
    EndIf

    String motherName = ""
    Int motherId = 0
    String father = ""
    Int fatherId = 0

    If mother != None
        motherName = mother.GetDisplayName()
        motherId = mother.GetFormID()
        father = StorageUtil.GetStringValue(mother, "SNKin_LiveFather", "")
        If father == ""
            father = StoreGetText(mother, "father")
        EndIf
        ; The father as a REFERENCE, captured at conception or labor. This is
        ; what lets him be asked about his children too - see CaptureFatherRef.
        Actor fatherRef = StorageUtil.GetFormValue(mother, "SNKin_LiveFatherRef") as Actor
        If fatherRef != None
            fatherId = fatherRef.GetFormID()
            If father == ""
                father = fatherRef.GetDisplayName()
            EndIf
        EndIf
    EndIf

    ; A FEMALE PLAYER IS THE MOTHER OF THE CHILDREN SHE ALREADY HAD (1.12.1).
    ;
    ; The seed batch is every child Fertility Mode listed as the player's when
    ; this mod first ran, and nothing about them was observed: no labour, no
    ; mother. The ladder below then named the player as father - right for a
    ; male player, and for a female one a claim that she fathered every child
    ; she bore. Fertility Mode lists a child as hers when she carried it, so
    ; she is recorded as the mother and the father is left to its own record.
    ;
    ; ONE EXCEPTION, read from Fertility Mode's own father field: if it names
    ; her, she fathered the child (a futa setup), and the ladder handles it.
    ; ONLY THE SEED BATCH. A live birth with no mother is a birth this mod
    ; could not attribute, and it stays blank - see the header.
    Actor pc = Game.GetPlayer()
    If mother == None && (!shortlist || shortlist.Length == 0) && \
            StorageUtil.GetIntValue(None, "SNKin_SeedBatch", 0) == 1 && \
            pc.GetActorBase() != None && pc.GetActorBase().GetSex() == 1 && \
            asFmrFather != pc.GetDisplayName()
        mother = pc
        motherName = pc.GetDisplayName()
        motherId = pc.GetFormID()
        Diag(LOG_INFO(), "Seeding " + asName + " with the player as mother.")
    EndIf

    ; Father fallback ladder, most trustworthy first:
    ;   1. what we captured at conception or labour (above)
    ;   2. FMR's own record, IF it is not the "Unknown" the automatic path
    ;      always writes - see the header note
    ;   3. the player, because PlayerChildName only ever receives the player's
    ;      children (the gate at HandlerQuestAliasScript:1570)
    Actor player = Game.GetPlayer()
    If father == "" && asFmrFather != "" && asFmrFather != "Unknown"
        father = asFmrFather
    EndIf
    ; RUNG 3 IS GATED ON THE PLAYER NOT BEING THE MOTHER. Without that guard, a
    ; FEMALE player bearing an NPC's child is recorded as her own child's
    ; father: the gate at :1570 only says the child is the PLAYER'S, and when
    ; she carried it herself that says nothing whatever about who fathered it.
    ; Leaving the name blank is correct there - it is genuinely unknown, and the
    ; prompt already renders an unknown parent as someone nobody has told.
    If father == "" && mother != player
        father = player.GetDisplayName()
    EndIf

    ; Make the ID agree with the NAME. This is not a new inference: if the
    ; father is recorded as the player, the player's FormID is simply the same
    ; fact written the other way. Leaving it at 0 meant a father with a name and
    ; no reverse index - so he could be described in a child's bio but could
    ; never be ASKED about his own children, which is exactly the asymmetry
    ; schema 3 existed to remove. Gaius shipped that way.
    If fatherId == 0 && father != "" && father == player.GetDisplayName()
        fatherId = player.GetFormID()
    EndIf

    ; A CHILD CANNOT HAVE THE SAME PARENT TWICE. SetParentStatic refuses this on
    ; the manual path; nothing refused it here, and the automatic path can reach
    ; it - every rung of the ladder above can yield the mother. FMR's father
    ; slots can hold her after a futa self-insemination, and asFmrFather is
    ; whatever FMR stored.
    ;
    ; Belt and braces to CaptureFatherRef's own check, deliberately: that one
    ; only sees the reference, and the NAME arrives by three other routes.
    ;
    ; Blank, never the mother. An unknown father reads as someone the child has
    ; not been told about, which is true; naming her twice would render in the
    ; child's own bio as established fact that she bore a child to herself.
    If (fatherId != 0 && fatherId == motherId) || \
       (father != "" && motherName != "" && father == motherName)
        Diag(LOG_WARN(), "RecordChild: the father resolved to the mother (" + \
            motherName + ") for '" + asName + "' - recording him as unknown instead.")
        father = ""
        fatherId = 0
    EndIf

    ; ONE CHILD, ONE RECORD. Reachable only when confiscation missed: if the
    ; item had been taken, Fertility Mode could never have got as far as naming
    ; this child. So the mother was untracked at the moment we tried, or a
    ; Fertility Mode update moved the gate.
    ;
    ; Checked HERE rather than in NoteNewChildren because this is the first
    ; point at which the mother is actually known. Asking earlier could only
    ; establish that SOME claim was pending, and would drop a legitimate child
    ; whenever an unrelated birth happened to be in flight.
    ;
    ; TAKE THE NAME RATHER THAN DISCARDING IT. Fertility Mode reaching this
    ; point means it prompted the player, so this name is very likely the one
    ; they chose - better than the placeholder the claim is carrying.
    Int claimed = OwnedBirthFor(motherId)
    If claimed >= 0
        If JsonUtil.GetIntValue(StoreFile(), "child." + claimed + ".needsName", 0) == 1
            RenameChildRecord(claimed, asName)
            Diag(LOG_WARN(), "Fertility Mode named '" + asName + "' before the baby item " + \
                "could be taken. Keeping the claimed record and adopting that name " + \
                "rather than recording the child twice.")
        Else
            Diag(LOG_WARN(), "Fertility Mode registered '" + asName + "' for a birth this " + \
                "mod already claimed as '" + JsonUtil.GetStringValue(StoreFile(), \
                "child." + claimed + ".name", "?") + "'. Not recording it twice.")
        EndIf
        Return
    EndIf

    ; Append to the roster FIRST - the index it lands at is the record key.
    JsonUtil.StringListAdd(StoreFile(), "roster", asName, False)
    Int idx = JsonUtil.StringListFind(StoreFile(), "roster", asName)
    If idx < 0
        Diag(LOG_ERROR(), "RecordChild: '" + asName + "' would not stay on the roster - not recorded.")
        Return
    EndIf

    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".name", asName)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".father", father)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".mother", motherName)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".motherId", motherId)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".fatherId", fatherId)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".gender", asGender)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".race", asRace)
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".born", Utility.GetCurrentGameTime())
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".source", SRC_FMR())
    ; A GROUP OF ONE, not a blank. Fertility Mode delivers a single child per
    ; pregnancy, so every one of its children is an only child of that birth -
    ; which is a fact, not an absence. Giving it a real group id means "who
    ; shared your birth" is answered the same way for both sources instead of
    ; needing to know which mod recorded you.
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".birthGroup", NextBirthGroup())

    ; BOTH parents get a reverse index, by the same rule and with no special
    ; case for either. A female player's children have an NPC father, and he
    ; must be able to speak about them exactly as a mother would.
    If motherId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(motherId), idx, False)
    EndIf
    If fatherId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(fatherId), idx, False)
    EndIf
    JsonUtil.Save(StoreFile())

    ; Carry a tie's shortlist onto the child so it can be resolved later.
    ; Both lists ALLOW DUPLICATES so their indices stay aligned - deduplicating
    ; the names would shift them out of step with the FormIDs the moment two
    ; candidates shared a display name, and silently assign the wrong mother.
    Int nCand = 0
    If mother == None && shortlist && shortlist.Length > 1
        Int cand = 0
        While cand < shortlist.Length
            Actor c = shortlist[cand] as Actor
            If c != None
                JsonUtil.IntListAdd(StoreFile(), "child." + idx + ".candidates", c.GetFormID(), True)
                JsonUtil.StringListAdd(StoreFile(), "child." + idx + ".candidateNames", c.GetDisplayName(), True)
            EndIf
            cand += 1
        EndWhile
        nCand = shortlist.Length
    EndIf
    JsonUtil.Save(StoreFile())

    If mother != None
        Diag(LOG_INFO(), "Recorded child " + asName + ": mother " + motherName + ", father " + father + ".")
        If Notify()
            Debug.Notification("[Kinship] " + asName + " - " + motherName + " and " + father)
        EndIf
    ElseIf nCand > 0
        Diag(LOG_WARN(), "Recorded child " + asName + " with father " + father + \
            " and " + nCand + " possible mothers. Resolve it from the in-game menu.")
        If Notify()
            Debug.Notification("[Kinship] " + asName + " needs a mother chosen (" + nCand + " possible)")
        EndIf
    Else
        Diag(LOG_WARN(), "Recorded child " + asName + " with father " + father + \
            " and NO mother - none awaiting, or more than one. Set it by hand with SetParentage.")
        If Notify()
            Debug.Notification("[Kinship] " + asName + " recorded without a mother")
        EndIf
    EndIf
    ; Not for the first sweep's catch-up: those children were born long ago.
    If StorageUtil.GetIntValue(None, "SNKin_SeedBatch", 0) != 1
        SignalBirth(idx)
    EndIf
EndFunction

Form[] Function MothersMaturedRecently(Float afTolerance)
    { Every tracked mother whose baby matured about now, found from FMR's own
      data with no prior watching required.

      THE SIGNATURE: babyAdded == 0 (the item is gone) together with lastBirth
      roughly BabyDuration days back (she carried it the full term). FMR zeroes
      babyAdded at the moment it names the child, so a mother matching this has
      just produced one.

      THIS IS NOW THE PRIMARY IDENTIFICATION, and the watch list is a fallback
      rather than the other way round. The watch list is built by
      AdoptBabiesInFlight and OnLabor, both of which key off the father's name -
      and on the live save that name is EMPTY for every carrying mother, so
      neither ever fired. (Empty as read, not as stored: see FatherNameAt.) Camilla and Ganna carried the player's children for
      ten days, matured, and were never once watched; Titus and Leif recorded
      with no mother and not even a candidate list, because nothing was
      awaiting to tie.

      Deriving it from state, at the moment it matters, depends on nothing
      having been observed earlier - which is the property the watch list
      lacked. Returns an empty array rather than None when nothing matches. }
    Form[] hits = new Form[8]
    Int n = 0
    If _store == None
        Return Utility.ResizeFormArray(hits, 0)
    EndIf
    Float dur = BabyDurationDays()
    If dur <= 0.0
        Return Utility.ResizeFormArray(hits, 0)
    EndIf
    Form[] tracked = _store.TrackedActors
    Float[] births = _store.LastBirth
    Float[] babies = _store.BabyAdded
    If !tracked || !births || !babies
        Return Utility.ResizeFormArray(hits, 0)
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Int i = 0
    While i < tracked.Length && n < 8
        Actor a = tracked[i] as Actor
        If a != None && i < births.Length && i < babies.Length
            If babies[i] == 0.0 && births[i] > 0.0
                Float ago = now - births[i]
                If ago >= (dur - afTolerance) && ago <= (dur + afTolerance)
                    hits[n] = a
                    n += 1
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Return Utility.ResizeFormArray(hits, n)
EndFunction

Bool Function HasChildBornSince(Int aiParentFormID, Float afSince) Global
    { True when this parent already has a recorded child born at or after the
      given moment.

      Reads the reverse index rather than scanning the roster, so it costs one
      walk over this parent's own children - typically one or two entries.
      Hidden records do not count: a tombstoned child is one the player said
      does not belong to this playthrough, and it cannot be the answer to a
      delivery that is still outstanding. }
    If aiParentFormID == 0
        Return False
    EndIf
    String path = ParentPath(aiParentFormID)
    Int n = JsonUtil.IntListCount(StoreFile(), path)
    Int i = 0
    While i < n
        Int idx = JsonUtil.IntListGet(StoreFile(), path, i)
        If JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".hidden", 0) != 1
            If JsonUtil.GetFloatValue(StoreFile(), "child." + idx + ".born", 0.0) >= afSince
                Return True
            EndIf
        EndIf
        i += 1
    EndWhile
    Return False
EndFunction

Actor Function ClaimAwaitingMother()
    { Returns the mother who bore the child now being recorded, or None.

      ONE candidate is the easy case. With SEVERAL, this claims the one who
      delivered EARLIEST - but only when that earliest time is unique.

      That is not a coin flip, and the distinction matters. FMR creates child
      records one at a time, in the order it clears each mother's BabyAdded,
      and we observe those clears with timestamps. So when two mothers matured
      in DIFFERENT sweeps the order between them is genuinely known, and
      first-delivered-first-recorded is the mechanism rather than a guess.

      A TIE - two mothers whose babies matured inside the same sweep - carries
      no such evidence, and there this still FAILS CLOSED and records nothing.
      A blank mother is logged, visible, and fixable with one SetParentage
      call. A wrong one is permanent, renders in the child's own bio as
      established fact, and would never be noticed.

      This matters in practice rather than in theory: six mothers were carrying
      the player's child simultaneously on the save this was written against,
      and under the old "exactly one or nothing" rule most of those births
      would have lost their mother for no recoverable reason. }
    Int n = StorageUtil.FormListCount(None, "SNKin_Watch")
    Actor best = None
    Float bestAt = 0.0
    Int found = 0
    Int tied = 0
    ; Every awaiting mother, kept so a tie can be HANDED ON rather than thrown
    ; away. Capped at 8: more than that in one sweep is not a tie, it is a
    ; population, and a picker with nine identical-looking rows helps nobody.
    Form[] awaiting = new Form[8]
    Int nAwaiting = 0

    ; A FLAG THAT WAS NEVER RESOLVED MUST NOT OUTRANK A BIRTH HAPPENING NOW.
    ;
    ; This is the bug that put the WRONG mothers on a real child. SNKin_Awaiting
    ; is cleared on the success path and left alone everywhere else, so a mother
    ; whose child was assigned by hand - or never recorded at all - stays flagged
    ; forever. And since `best` is the EARLIEST awaiting, a stale flag always
    ; wins.
    ;
    ; On the live save Danica Pure-Spring and Nilsine Shatter-Shield had been
    ; sitting flagged from an earlier birth. When Fenja and Hermir delivered,
    ; the tie was computed among the two stale ones, and the shortlist recorded
    ; on both children named neither mother who had actually just given birth.
    ; The picker could not have produced the right answer from it.
    ;
    ; Expiry is generous on purpose - a flag is only wrong once it is older than
    ; any birth it could still belong to. AwaitingAt is now the mother's own
    ; BabyAdded, so the age of the flag is the age of the BIRTH, and a birth
    ; older than a full baby duration plus slack has either been recorded
    ; already or is never going to be.
    Float staleAfter = BabyDurationDays()
    If staleAfter <= 0.0
        staleAfter = 14.0
    EndIf
    staleAfter += 5.0
    Float rightNow = Utility.GetCurrentGameTime()

    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNKin_Watch", i) as Actor
        If a != None && StorageUtil.GetIntValue(a, "SNKin_Awaiting", 0) == 1
            Float at = StorageUtil.GetFloatValue(a, "SNKin_AwaitingAt", 0.0)

            ; ALREADY ANSWERED. Self-healing, and it is what retires flags left
            ; behind before any of this existed - including one assigned by hand
            ; before SetParent learned to clear it.
            ;
            ; If she already has a child recorded whose birth is at or after
            ; this delivery, that delivery HAS produced a record and the flag is
            ; a leftover. A mother who delivers again gets a fresh, later
            ; AwaitingAt, so a new pregnancy cannot be cancelled by an old child.
            If at > 0.0 && HasChildBornSince(a.GetFormID(), at - 0.05)
                StorageUtil.SetIntValue(a, "SNKin_Awaiting", 0)
                Diag(LOG_INFO(), "Cleared " + a.GetDisplayName() + \
                    "'s pending delivery - a child of hers is already recorded for it.")
                a = None
            EndIf

            ; TOO OLD TO STILL BE WAITING, measured from when we NOTICED rather
            ; than from the birth. See the two-clock note where these are
            ; stamped: a baby that took longer than the window to mature would
            ; otherwise be retired the moment it finally arrived, which is what
            ; happened to Ingun Black-Briar.
            ;
            ; A flag raised by an older build has no AwaitingSince. Treating
            ; that as infinitely old would retire every pending mother on the
            ; first sweep after upgrading, so it falls back to the birth stamp -
            ; the previous behaviour, which is right for exactly those flags.
            If a != None
                Float since = StorageUtil.GetFloatValue(a, "SNKin_AwaitingSince", 0.0)
                If since <= 0.0
                    since = at
                EndIf
                If since > 0.0 && (rightNow - since) > staleAfter
                    ; Retire it rather than skipping it, or every later sweep
                    ; pays the same lookup to reach the same conclusion.
                    StorageUtil.SetIntValue(a, "SNKin_Awaiting", 0)
                    ; INFO, NOT DEBUG. This fires at most once per stale flag
                    ; ever, and it is the visible trace of the defect that put
                    ; two wrong mothers on a real child. At debug it would be
                    ; invisible at the default log level - which is to say,
                    ; invisible exactly when someone is working out why a tie
                    ; resolved oddly.
                    Diag(LOG_INFO(), "Retired a stale delivery flag on " + \
                        a.GetDisplayName() + " - it was " + (rightNow - since) + \
                        " days old and no child was ever recorded against it.")
                    a = None
                EndIf
            EndIf
        EndIf
        If a != None && StorageUtil.GetIntValue(a, "SNKin_Awaiting", 0) == 1
            Float at = StorageUtil.GetFloatValue(a, "SNKin_AwaitingAt", 0.0)
            found += 1
            If nAwaiting < 8
                awaiting[nAwaiting] = a
                nAwaiting += 1
            EndIf
            If best == None || at < bestAt
                best = a
                bestAt = at
                tied = 0
            ElseIf at == bestAt
                tied += 1
            EndIf
        EndIf
        i += 1
    EndWhile

    If found == 0
        ClearPendingCandidates()
        Return None
    EndIf
    If tied > 0
        ; FAILS CLOSED on the mother, but the SHORTLIST IS WRITTEN HERE, to the
        ; store, at the moment the tie is known.
        ;
        ; Two earlier designs both lost it. Handing the array back through a
        ; member variable arrived empty and cost Danica and Nilsine theirs.
        ; Re-deriving it in RecordChild from MothersMaturedRecently cured that
        ; and introduced a different hole: the tie is detected from OUR durable
        ; SNKin_Awaiting flags, while the derivation reads FMR's LastBirth and
        ; only matches inside BabyDuration +/- tolerance. When those disagree the
        ; tie is logged and the candidates are still empty - which is exactly how
        ; Almed was recorded with no mother and no shortlist.
        ;
        ; A JsonUtil write needs no hand-off and no window. The evidence exists
        ; right here; this is where it gets persisted.
        JsonUtil.IntListClear(StoreFile(), "pending.candidates")
        JsonUtil.StringListClear(StoreFile(), "pending.candidateNames")
        Int c = 0
        While c < nAwaiting
            Actor cand = awaiting[c] as Actor
            ; Only those tied at the earliest delivery. A mother who delivered
            ; later is distinguishable and is not a candidate for THIS child.
            If cand != None && StorageUtil.GetFloatValue(cand, "SNKin_AwaitingAt", 0.0) == bestAt
                ; Duplicates allowed so the two lists stay index-aligned, the
                ; same rule the per-child lists follow.
                JsonUtil.IntListAdd(StoreFile(), "pending.candidates", cand.GetFormID(), True)
                JsonUtil.StringListAdd(StoreFile(), "pending.candidateNames", cand.GetDisplayName(), True)
            EndIf
            c += 1
        EndWhile
        JsonUtil.Save(StoreFile())
        Diag(LOG_WARN(), (tied + 1) + " mothers delivered in the same sweep - nothing " + \
            "distinguishes them, so this child is recorded with a CANDIDATE LIST " + \
            "instead of a mother. Resolve it from the in-game menu.")
        Return None
    EndIf
    If found > 1
        Diag(LOG_INFO(), found + " mothers awaiting; claimed the earliest delivery.")
    EndIf
    ; A mother was claimed, so nothing is pending. Clearing here stops a tie from
    ; an earlier birth being applied to an unrelated child later.
    ClearPendingCandidates()
    StorageUtil.SetIntValue(best, "SNKin_Awaiting", 0)
    WatchRemove(best)
    Return best
EndFunction

; ===========================================================================
; DURABLE FORM IDENTITY
;
; A runtime FormID is NOT a durable identity. Its top byte is the plugin's
; position in the load order, and for a light plugin the top THREE hex digits
; are - so adding or removing any mod shifts every ESL-sourced FormID.
;
; This is not theoretical. Two hand-entered mothers became unresolvable after an
; unrelated plugin was added and removed, while every vanilla-space parent on the
; same roster survived untouched. And the people roster accumulated FOUR entries
; for one follower, one per load order the game had seen, because AppendPerson
; keys on the runtime id and each shift looked like a new person.
;
; The durable pair is the source plugin's FILENAME plus the LOCAL id within it -
; exactly what GetFormFromFile takes. That survives any load order.
;
; Papyrus Ints are SIGNED, so a FormID above 0x7FFFFFFF is negative and a plain
; RightShift sign-extends. Every shift below is masked afterwards for that reason.
; ===========================================================================

Bool Function IsLightFormId(Int aiFormID) Global
    ; 0xFE in the top byte marks a light (ESL) plugin.
    Return Math.LogicalAnd(Math.RightShift(aiFormID, 24), 0xFF) == 0xFE
EndFunction

String Function SourcePlugin(Int aiFormID) Global
    ; The filename the form came from, or "" when it has none.
    ;
    ; A 0xFF form is a RUNTIME SPAWN with no source file at all - every Fertility
    ; Mode child is one - so those get "" and keep using the raw id, which is
    ; correct: they are per-save by nature and cannot outlive it anyway.
    Int top = Math.LogicalAnd(Math.RightShift(aiFormID, 24), 0xFF)
    If top == 0xFF
        Return ""
    EndIf
    If top == 0xFE
        Return Game.GetLightModName(Math.LogicalAnd(Math.RightShift(aiFormID, 12), 0xFFF))
    EndIf
    Return Game.GetModName(top)
EndFunction

Int Function LocalFormId(Int aiFormID) Global
    ; The id WITHIN its plugin: 12 bits for a light plugin, 24 otherwise.
    If IsLightFormId(aiFormID)
        Return Math.LogicalAnd(aiFormID, 0xFFF)
    EndIf
    Return Math.LogicalAnd(aiFormID, 0xFFFFFF)
EndFunction

Int Function ResolveFormId(String asPlugin, Int aiLocal) Global
    ; Back to a runtime FormID under the CURRENT load order, or 0.
    If asPlugin == "" || aiLocal == 0
        Return 0
    EndIf
    Form f = Game.GetFormFromFile(aiLocal, asPlugin)
    If f == None
        Return 0
    EndIf
    Return f.GetFormID()
EndFunction

Int Function LivePersonTwin(Int aiDeadId) Global
    ; The live roster entry for the SAME form as a dead id, or 0.
    ;
    ; Matched on NAME plus LOCAL id, never on the decoded plugin. The local is
    ; pure arithmetic on the id and stays true however the load order moves; the
    ; plugin NAME is a lookup against the current order, so a dead index names
    ; whatever mod occupies that slot today. Measured: three dead Fenja entries
    ; decode to cowperktree.esp, companionsskillltree.esp and mawassets.esp.
    ; Trusting that would have written a cow perk as somebody's mother.
    ;
    ; The light/regular kind must match too, or a vanilla 0x000814 and an ESL
    ; local 0x814 would look like the same form.
    ; THE CAPTURED PAIR FIRST, when there is one. Recorded while the form was
    ; alive, so it needs no surviving twin and cannot be fooled by a reshuffled
    ; index - this is the path every record written from now on will take.
    String kept = JsonUtil.GetStringValue(StoreFile(), "person." + aiDeadId + ".plugin", "")
    If kept != ""
        Int direct = ResolveFormId(kept, JsonUtil.GetIntValue(StoreFile(), "person." + aiDeadId + ".local", 0))
        If direct != 0 && direct != aiDeadId
            Return direct
        EndIf
    EndIf

    ; Otherwise fall back to finding a live twin. Everything written before the
    ; pair was captured takes this route, matched on name plus LOCAL id - the
    ; local is arithmetic and holds, the plugin name is a lookup a stale index
    ; answers wrongly.
    String nm = JsonUtil.GetStringValue(StoreFile(), "person." + aiDeadId + ".name", "")
    If nm == ""
        Return 0
    EndIf
    ; NOT "light" - Light is a Skyrim form type, and Papyrus refuses a local
    ; named after one. Same trap as Race, Key and Parent elsewhere in this file.
    Bool isLight = IsLightFormId(aiDeadId)
    Int loc = LocalFormId(aiDeadId)
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int i = 0
    While i < n
        Int other = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        If other != aiDeadId && IsLightFormId(other) == isLight && LocalFormId(other) == loc
            If JsonUtil.GetStringValue(StoreFile(), "person." + other + ".name", "") == nm
                If Game.GetFormEx(other) != None
                    Return other
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Return 0
EndFunction

Function RepointPerson(Int aiDeadId, Int aiLiveId) Global
    ; Moves every reference from a dead FormID onto its live twin.
    If aiDeadId == 0 || aiLiveId == 0 || aiDeadId == aiLiveId
        Return
    EndIf
    ; CARRY THE RECORD ACROSS FIRST when the live id is new to the roster. A
    ; twin already has its own record, but an id that came from re-resolving the
    ; captured plugin pair has none - repointing to it without this would leave
    ; every reference aimed at a person with no name, which renders as blank.
    If JsonUtil.GetStringValue(StoreFile(), "person." + aiLiveId + ".name", "") == ""
        JsonUtil.SetStringValue(StoreFile(), "person." + aiLiveId + ".name", \
            JsonUtil.GetStringValue(StoreFile(), "person." + aiDeadId + ".name", ""))
        JsonUtil.SetIntValue(StoreFile(), "person." + aiLiveId + ".sex", \
            JsonUtil.GetIntValue(StoreFile(), "person." + aiDeadId + ".sex", -1))
        JsonUtil.SetStringValue(StoreFile(), "person." + aiLiveId + ".plugin", \
            JsonUtil.GetStringValue(StoreFile(), "person." + aiDeadId + ".plugin", ""))
        JsonUtil.SetIntValue(StoreFile(), "person." + aiLiveId + ".local", \
            JsonUtil.GetIntValue(StoreFile(), "person." + aiDeadId + ".local", 0))
        JsonUtil.IntListAdd(StoreFile(), "people.ids", aiLiveId, False)
    EndIf
    ; Parent links on children.
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0) == aiDeadId
            JsonUtil.SetIntValue(StoreFile(), "child." + i + ".motherId", aiLiveId)
        EndIf
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".fatherId", 0) == aiDeadId
            JsonUtil.SetIntValue(StoreFile(), "child." + i + ".fatherId", aiLiveId)
        EndIf
        i += 1
    EndWhile
    ; The reverse index, merged rather than replaced - the live id may already
    ; own children of its own.
    Int k = JsonUtil.IntListCount(StoreFile(), ParentPath(aiDeadId))
    Int j = 0
    While j < k
        JsonUtil.IntListAdd(StoreFile(), ParentPath(aiLiveId), \
            JsonUtil.IntListGet(StoreFile(), ParentPath(aiDeadId), j), False)
        j += 1
    EndWhile
    JsonUtil.IntListClear(StoreFile(), ParentPath(aiDeadId))
    ; And the person record itself.
    JsonUtil.SetStringValue(StoreFile(), "person." + aiDeadId + ".name", "")
    JsonUtil.IntListRemove(StoreFile(), "people.ids", aiDeadId, True)
EndFunction

Int Function RepairFormDrift() Global
    ; Collapses roster entries that a load order change split into duplicates.
    ;
    ; A light plugin's FormID carries its load order position in the top three
    ; hex digits, so adding or removing any mod rewrites every ESL-sourced id.
    ; AppendPerson keyed on the raw id, so each shift looked like a new person -
    ; one follower accumulated FOUR entries, of which three could never be
    ; selected because the picker cannot resolve them to an Actor.
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int repaired = 0
    Int orphaned = 0
    ; Downwards: RepointPerson removes entries, and walking up would skip the
    ; element shifted into the slot just vacated.
    Int i = n - 1
    While i >= 0
        Int id = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        If id != 0 && Game.GetFormEx(id) == None
            Int live = LivePersonTwin(id)
            If live != 0
                String nm = JsonUtil.GetStringValue(StoreFile(), "person." + id + ".name", "?")
                RepointPerson(id, live)
                repaired += 1
                Diag(LOG_INFO(), "Drift: " + nm + " had a dead duplicate; folded it into the live record.")
            Else
                ; Dead with no live twin. LEFT ALONE - the person may simply not
                ; be loaded in this playthrough, and deleting them would lose a
                ; hand-entered parent link with nothing to put in its place.
                orphaned += 1
            EndIf
        EndIf
        i -= 1
    EndWhile
    If repaired > 0 || orphaned > 0
        JsonUtil.Save(StoreFile())
        Diag(LOG_WARN(), "Form drift repair: " + repaired + " duplicate(s) folded, " + \
            orphaned + " dead entr(ies) with no live twin left untouched.")
    EndIf
    Return repaired
EndFunction

Int Function RepairDrift()
    { Instance entry point for the web API. See RepairFormDrift. }
    Return RepairFormDrift()
EndFunction

Int Function CountBrokenRecords() Global
    ; How many recorded people no longer resolve. Drives the menu's count, so it
    ; is a plain O(people) scan with no repair attempted and nothing written.
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int broken = 0
    Int i = 0
    While i < n
        Int id = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        ; A runtime spawn that has gone is not "broken" - it is a dead reference
        ; from a previous session and there is nothing to repair it to.
        If id != 0 && SourcePlugin(id) != "" && Game.GetFormEx(id) == None
            broken += 1
        EndIf
        i += 1
    EndWhile
    Return broken
EndFunction

Function CheckLoadOrderDrift() Global
    ; Repairs the roster WHEN THE LOAD ORDER HAS ACTUALLY CHANGED, and does
    ; nothing at all when it has not.
    ;
    ; This has to be continuous rather than a one-off migration: a light
    ; plugin's FormID carries its load order position, so every mod a player
    ; adds or removes renumbers every ESL-sourced form they have recorded. For
    ; anyone running custom followers - which is most people with children by
    ; NPCs - that is a routine event, not an edge case.
    ;
    ; But the repair is O(people^2) in the legacy path, and running that on
    ; every sweep for two hundred people would be indefensible. The plugin
    ; counts are two native calls and change whenever anything is added or
    ; removed, so they gate the expensive work behind the only event that can
    ; cause the damage.
    ;
    ; A pure REORDER with no count change slips through this. That is accepted:
    ; it is rarer, it still gets caught by the next add or remove, and the
    ; manual RepairDrift is there meanwhile. A cheap check that catches the
    ; common case beats an expensive one that catches everything.
    Int fp = Game.GetModCount() * 100000 + Game.GetLightModCount()
    If fp == JsonUtil.GetIntValue(StoreFile(), "loadOrderFp", 0)
        Return
    EndIf
    Int was = JsonUtil.GetIntValue(StoreFile(), "loadOrderFp", 0)
    JsonUtil.SetIntValue(StoreFile(), "loadOrderFp", fp)
    JsonUtil.Save(StoreFile())
    If was == 0
        ; First run on this store - nothing to compare against, and the schema
        ; migration has already swept. Just record the fingerprint.
        Return
    EndIf
    Diag(LOG_WARN(), "Load order changed since the last session - checking the " + \
        "people roster for records the reshuffle broke.")
    RepairFormDrift()
EndFunction

String Function DumpFormSources()
    { Round-trip check for the durable pair, over the real people roster.

      Proves the encoding BEFORE anything is stored on it: every person is
      decomposed to plugin plus local id and resolved back, and any row where the
      round trip does not return the original is a bug in the maths rather than
      in the data. Rows that already fail to resolve are the ESL casualties. }
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Diag(LOG_INFO(), "--- form sources --- " + n + " people")
    Int ok = 0
    Int drift = 0
    Int dead = 0
    Int i = 0
    While i < n
        Int id = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        String nm = JsonUtil.GetStringValue(StoreFile(), "person." + id + ".name", "?")
        String plug = SourcePlugin(id)
        Int loc = LocalFormId(id)
        Int back = ResolveFormId(plug, loc)
        String verdict = "ok"
        If Game.GetFormEx(id) == None
            verdict = "DEAD (id no longer resolves)"
            dead += 1
        ElseIf back == 0
            verdict = "NO ROUND TRIP"
            drift += 1
        ElseIf back != id
            verdict = "DRIFTED -> 0x" + back
            drift += 1
        Else
            ok += 1
        EndIf
        Diag(LOG_INFO(), "  " + nm + "  id=0x" + id + "  plugin='" + plug + "' local=0x" + loc + "  " + verdict)
        i += 1
    EndWhile
    Diag(LOG_INFO(), "--- end form sources --- ok=" + ok + " drifted=" + drift + " dead=" + dead)
    Return "ok"
EndFunction

Function ClearPendingCandidates() Global
    ; Pending exists only while a tie is live. Every exit from
    ; ClaimAwaitingMother that is NOT a tie clears it, so RecordChild can trust
    ; a non-empty list to be about the child it is recording right now, with no
    ; timestamp and no staleness window to reason about.
    JsonUtil.IntListClear(StoreFile(), "pending.candidates")
    JsonUtil.StringListClear(StoreFile(), "pending.candidateNames")
    JsonUtil.Save(StoreFile())
EndFunction

Form[] Function PendingCandidates() Global
    ; The tied mothers ClaimAwaitingMother persisted, as Actors.
    ;
    ; A FormID that no longer resolves is skipped rather than dropped as a hole,
    ; so the returned array is always dense and its length is a true count.
    Form[] hits = new Form[8]
    Int n = 0
    Int total = JsonUtil.IntListCount(StoreFile(), "pending.candidates")
    Int i = 0
    While i < total && n < 8
        Actor a = Game.GetFormEx(JsonUtil.IntListGet(StoreFile(), "pending.candidates", i)) as Actor
        If a != None
            hits[n] = a
            n += 1
        EndIf
        i += 1
    EndWhile
    Return Utility.ResizeFormArray(hits, n)
EndFunction

; ===========================================================================
; Binding a spawned child actor
;
; A child exists as a NAME long before it exists as an Actor - FMR only calls
; PlaceActorAtMe when the player adopts or trains it through the MCM. Until
; then there is nothing to decorate, which is why binding happens here rather
; than at record time.
; ===========================================================================

Function BindSpawnedChildren()
    { Walks FMR's SpawnedChildActorRefs and stamps each one with the roster key
      of the child it is.

      Matching is by DISPLAY NAME because that is what FMR sets on the spawned
      reference (Util.RenameChild -> SetDisplayName). The ActorBase is a shared
      generic - Nicollette's is literally "Player's Nord Mage Daughter" - so it
      cannot identify anyone. }
    If _store == None || FmPlus()
        ; FM+ has no SpawnedChildActorRefs: its summoned children are its own.
        Return
    EndIf
    Actor[] spawned = _store.SpawnedChildActorRefs
    If !spawned
        Return
    EndIf
    Int i = 0
    While i < spawned.Length
        Actor c = spawned[i]
        If c != None
            If StorageUtil.GetIntValue(c, "SNKin_Bound", 0) != 1
                Int idx = ChildIndex(c.GetDisplayName())
                If idx >= 0 && BindChildRef(c, idx)
                    Diag(LOG_INFO(), "Bound " + c.GetDisplayName() + " to record " + idx + ".")
                EndIf
            EndIf
            ; STAMPED EVEN WHEN THE BINDING WAS REFUSED, and that is the whole
            ; point. BindChildRef returns False when two children share one
            ; spawned actor, but that actor is still the player's child - and a
            ; consumer gating romance on it must not be told otherwise.
            StampChildActor(c)
        EndIf
        i += 1
    EndWhile
EndFunction

; ===========================================================================
; Manual entry, for children who already existed when this was installed
;
; Their maternity is genuinely gone - FMR never stored it - so it has to be
; typed in. Dispatched from the SkyrimNet web API:
;
;   POST /papyrus/execute-quest-script-function
;   { "questEditorId": "SNKin_Kinship", "scriptName": "SNKin_Bridge",
;     "functionName": "SetParentage", "args": ["Toryy", "<mother uuid>"] }
;
; NOT Global, and every parameter is explicit: execute-quest-script-function
; cannot call Global functions, and Papyrus default parameter values do NOT
; apply through it - the argument count must match the signature exactly or the
; call dies with an error visible only in SkyrimNet.log.
; ===========================================================================

Bool Function SetParent(String asChildName, Actor akParent, Int aiIsFather)
    { Instance entry point, kept because the web API can only dispatch to a
      script attached to a quest. The work is in SetParentStatic. }
    Return SetParentStatic(asChildName, akParent, aiIsFather)
EndFunction

Bool Function SetParentStatic(String asChildName, Actor akParent, Int aiIsFather) Global
    { Sets or corrects EITHER parent by hand. aiIsFather: 0 mother, 1 father.

      GLOBAL, so the in-game picker can call it without holding a reference to
      the quest. SNKin_Picker is a Hidden script attached to nothing - that is
      what lets the whole UI ship as loose files with no Creation Kit work -
      and a Global cannot call a member function. Everything this needs
      (ChildIndex, ParentPath, StoreFile, Diag) is already Global, so there is
      nothing to resolve a quest for.

      An Int rather than a Bool for the role because this is also dispatched
      over the web API, and an Int is the one thing that survives that boundary
      without ambiguity - the same reasoning as the JSON payloads.

      Returns False and changes nothing if the child is not on the roster, so a
      typo cannot invent one. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SetParent: no child named '" + asChildName + "' on the roster.")
        Return False
    EndIf
    If akParent == None
        Diag(LOG_ERROR(), "SetParent: parent resolved to None for '" + asChildName + "'.")
        Return False
    EndIf

    String role = "mother"
    String idField = "child." + idx + ".motherId"
    String nameField = "child." + idx + ".mother"
    String otherField = "child." + idx + ".fatherId"
    If aiIsFather == 1
        role = "father"
        idField = "child." + idx + ".fatherId"
        nameField = "child." + idx + ".father"
        otherField = "child." + idx + ".motherId"
    EndIf

    ; ONE PERSON CANNOT BE BOTH PARENTS OF THE SAME CHILD. Easy to do by
    ; accident from a dropdown that lists anyone whose sex is unresolved in both
    ; columns, and the result would be a bio claiming someone bore a child to
    ; themselves.
    If JsonUtil.GetIntValue(StoreFile(), otherField, 0) == akParent.GetFormID()
        Diag(LOG_ERROR(), "SetParent: " + akParent.GetDisplayName() + \
            " is already the other parent of " + asChildName + " - refusing.")
        Return False
    EndIf

    ; Drop the old reverse link if this is a correction rather than a first
    ; entry, or the previous parent keeps claiming a child that is not theirs.
    Int oldId = JsonUtil.GetIntValue(StoreFile(), idField, 0)
    If oldId != 0
        JsonUtil.IntListRemove(StoreFile(), ParentPath(oldId), idx, True)
    EndIf

    Int newId = akParent.GetFormID()
    JsonUtil.SetStringValue(StoreFile(), nameField, akParent.GetDisplayName())
    JsonUtil.SetIntValue(StoreFile(), idField, newId)
    JsonUtil.IntListAdd(StoreFile(), ParentPath(newId), idx, False)

    ; WHEN the link was made, not just when the child was born. Without this the
    ; rewind check is only half a check: a child born before a save point but
    ; whose mother was assigned after it would look entirely consistent, and the
    ; player would keep a parent link belonging to a future they abandoned.
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + "." + role + "SetAt", \
        Utility.GetCurrentGameTime())

    ; THE SHORTLIST IS KEPT, NOT RETIRED.
    ;
    ; It used to be cleared here on the reasoning that an answered question
    ; should stop being asked. That was wrong, and the panel proved it: one
    ; misclick assigned Yrsa to the wrong candidate, and because the shortlist
    ; had just been destroyed there was no way to choose the other one - the
    ; information needed to correct the mistake was deleted BY the mistake.
    ;
    ; Nothing needs it gone. "Waiting" is motherId == 0 AND candidates > 0, so a
    ; resolved child drops out of the queue on the motherId alone. Keeping the
    ; list turns every past decision into an editable one.
    JsonUtil.Save(StoreFile())

    ; Anyone deliberately chosen stays offerable in the editor forever, even if
    ; FMR never tracked them or has since forgotten them.
    RememberPerson(akParent)

    ; BOTH ends of a correction. The parent losing the child needs republishing
    ; every bit as much as the one gaining it, and oldId is the only place its
    ; FormID is still known.
    RefreshParentCount(oldId)
    RefreshParentCount(newId)

    ; NAMING HER AS THE MOTHER IS THE ANSWER TO "WHO DELIVERED THIS CHILD".
    ;
    ; SNKin_Awaiting was only ever cleared on the automatic success path, so a
    ; mother whose child was assigned BY HAND stayed flagged forever - and since
    ; the earliest awaiting wins, she then captured somebody else's baby.
    ;
    ; Measured, not theorised. Fenja Secret-Fire and Hermir Strong-Heart were
    ; assigned to Decimus and Aulus by hand on day 192; five days later a child
    ; called Tova was born to a different mother entirely and was offered those
    ; same two as its candidates, because their flags had never been retired.
    ;
    ; Only the mother, because only a delivery is what the flag records. A
    ; father is not awaiting anything.
    If aiIsFather == 0 && StorageUtil.GetIntValue(akParent, "SNKin_Awaiting", 0) == 1
        StorageUtil.SetIntValue(akParent, "SNKin_Awaiting", 0)
        Diag(LOG_INFO(), "Cleared " + akParent.GetDisplayName() + \
            "'s pending delivery - it is now answered by " + asChildName + ".")
    EndIf

    Diag(LOG_INFO(), "SetParent: " + asChildName + " -> " + role + " " + \
        akParent.GetDisplayName() + ".")
    Return True
EndFunction

Bool Function SetParentage(String asChildName, Actor akMother)
    { Mother-only wrapper, kept so anything written against the earlier API
      keeps working. New callers should use SetParent. }
    Return SetParent(asChildName, akMother, 0)
EndFunction

Bool Function SetParentageById(String asChildName, Int aiMotherFormID)
    { SetParentage for a mother who is NOT currently loaded, which is nearly
      all of them.

      NO BRACES IN THIS DOCSTRING, deliberately - a literal opening brace
      CLOSES a Papyrus docstring, and everything after it is then parsed as
      code. Writing a JSON example here cost one build already.

      THE WEB API CANNOT MARSHAL AN UNLOADED ACTOR. Measured against the live
      game: passing a NEARBY NPC's FormID echoes the argument back as an Actor
      with value 0x000198a2, while an ABSENT one echoes an Actor with value
      null - and SkyrimNet then abandons the dispatch without ever entering
      Papyrus, so not even an error is logged. True with and without the 0x
      prefix; it is not a formatting problem.

      Since maternity has to be entered by hand for every child that predates
      this mod, and those mothers are scattered across Skyrim, requiring the
      player to stand next to each one would make the feature close to
      unusable. An Int survives the boundary intact, so the lookup happens here
      instead.

      GetFormEx, not GetForm: the SKSE version takes the full unsigned 32-bit
      range. Ordinary GetForm mangles anything above 0x7FFFFFFF, which is every
      ESL reference and every runtime spawn - and Kayla, the mother this was
      written for, is 0xFE21C812. }
    Return SetParentById(asChildName, aiMotherFormID, 0)
EndFunction

Bool Function SetParentByIdStatic(String asChildName, Int aiParentFormID, Int aiIsFather) Global
    { Global twin of SetParentById, for the in-game picker.

      The picker is a Hidden script attached to nothing, so it cannot call a
      member function - and it needs the FormID path specifically, because a
      shortlisted mother is almost never loaded when the player gets round to
      answering. GetFormEx handles the full unsigned range, which ESL and
      runtime references both need. }
    Actor who = Game.GetFormEx(aiParentFormID) as Actor
    If who == None
        Diag(LOG_ERROR(), "SetParentByIdStatic: " + aiParentFormID + " is not an Actor.")
        Return False
    EndIf
    Return SetParentStatic(asChildName, who, aiIsFather)
EndFunction

Bool Function SetParentById(String asChildName, Int aiParentFormID, Int aiIsFather)
    { SetParent for a parent who is NOT currently loaded - see the note on
      SetParentageById for why an Int is required. aiIsFather: 0 mother,
      1 father. This is the entry point the MCM and the helper script use. }
    ; NOT "parent" - that is a reserved Papyrus identifier for base-class
    ; access, and a local of that name fails with "function variable parent
    ; already defined in the same scope".
    Actor who = Game.GetFormEx(aiParentFormID) as Actor
    If who == None
        Diag(LOG_ERROR(), "SetParentById: " + aiParentFormID + \
            " is not an Actor. Pass the DECIMAL form of the reference FormID, " + \
            "and check it is a reference rather than a base record.")
        Return False
    EndIf
    Return SetParent(asChildName, who, aiIsFather)
EndFunction

Float Function BabyDurationDays() Global
    { Game days a baby item is carried before the child is named, read LIVE
      from Fertility Mode rather than assumed. Returns -1.0 if unavailable.

      WHY THE MOD DOES NOT OTHERWISE DEPEND ON THIS: the automatic pipeline
      watches BabyAdded flip from >0 to 0, which is FMR's own signal and fires
      whenever IT decides the baby matured. So a player running 3 days or 30,
      or changing the slider halfway through a save, needs no special handling.
      This value is for the RECOVERY tools and for diagnostics that would
      otherwise be reporting in units they cannot name.

      0x00EAA6 was read out of the ESM's GLOB records rather than guessed. The
      same parse returns 0x000D67 for CycleDuration, which is the FormID the
      shipped SeverActions bridge hardcodes for that global - so the offsets
      are confirmed against a known-good third party, not just self-consistent.

      Guarded rather than trusted: a future FMR release can renumber records, so
      a missing or nonsensical value degrades to -1.0 and callers say "unknown"
      instead of quietly computing with a zero. }
    If Game.GetModByName("Fertility Mode.esm") == 255
        Return -1.0
    EndIf
    GlobalVariable g = Game.GetFormFromFile(0x00EAA6, "Fertility Mode.esm") as GlobalVariable
    If g == None
        Return -1.0
    EndIf
    Float v = g.GetValue()
    If v <= 0.0
        Return -1.0
    EndIf
    Return v
EndFunction

Float Function FmrPollHours() Global
    { FMR's own update interval, for sanity-checking kinPollHours. Polling
      faster than FMR simulates cannot find anything sooner. }
    If Game.GetModByName("Fertility Mode.esm") == 255
        Return -1.0
    EndIf
    GlobalVariable g = Game.GetFormFromFile(0x001D95, "Fertility Mode.esm") as GlobalVariable
    If g == None
        Return -1.0
    EndIf
    Return g.GetValue()
EndFunction

Float Function TimelineEpsilon() Global
    { Slack before a record counts as being from the future. A save reloaded at
      almost the same moment must not look like a rewind, and game time is a
      float. Fifteen game minutes is far below any real difference and far
      above any rounding. }
    Return 0.01
EndFunction

Int Function CountFutureChildren() Global
    { Children recorded LATER than the current game time - i.e. from a future
      that no longer happened because an earlier save was loaded.

      This is the one check SkyrimNet cannot do for us and we cannot ask it
      about: it broadcasts no timeline event, so there is nothing to subscribe
      to. It does not matter, because born is our own timestamp and this is a
      question about our own records.

      NOT the same problem as cross-playthrough contamination, and neither
      check catches the other. Nicollette1 came from a different character at
      game time 62 while this one stood at 175 - EARLIER, so no timeline test
      would ever have flagged her. That is what per-save store files are for. }
    Float now = Utility.GetCurrentGameTime() + TimelineEpsilon()
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int count = 0
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            If JsonUtil.GetFloatValue(StoreFile(), "child." + i + ".born", 0.0) > now
                count += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    Return count
EndFunction

String Function FutureChildNames() Global
    { The names behind that count, newline separated, so a prompt can show the
      player exactly what they are about to lose rather than a bare number. }
    Float now = Utility.GetCurrentGameTime() + TimelineEpsilon()
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    String out = ""
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            If JsonUtil.GetFloatValue(StoreFile(), "child." + i + ".born", 0.0) > now
                If out != ""
                    out += NL()
                EndIf
                out += JsonUtil.GetStringValue(StoreFile(), "child." + i + ".name", "?")
            EndIf
        EndIf
        i += 1
    EndWhile
    Return out
EndFunction

Int Function ForgetFutureChildren() Global
    { Tombstones every child recorded after the current game time. Returns how
      many.

      ONLY EVER CALLED FROM AN EXPLICIT CONFIRMATION. Never from Bootstrap,
      never from Sweep. A player who loads an old save to check something and
      then returns to their newer one must find their family intact - deleting
      it silently would be unrecoverable and would look like the mod had eaten
      their save. The detection runs automatically; the deletion never does. }
    Float now = Utility.GetCurrentGameTime() + TimelineEpsilon()
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int forgotten = 0
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            If JsonUtil.GetFloatValue(StoreFile(), "child." + i + ".born", 0.0) > now
                If ForgetChildStatic(JsonUtil.GetStringValue(StoreFile(), "child." + i + ".name", ""))
                    forgotten += 1
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_WARN(), "Timeline: forgot " + forgotten + " child record(s) from after this save point.")
    Return forgotten
EndFunction

Bool Function AddChildStatic(String asChildName, Int aiChildFormID, Int aiMotherFormID, Int aiFatherFormID) Global
    { Creates a child record by hand.

      THE FALLBACK FOR EVERY AUTOMATIC PATH FAILING - including a player who
      forgot a child by mistake and wants it back, or one whose birth was never
      captured at all. Without it, "permanently deletes" would have no undo of
      any kind, which is a bad property for a destructive action to have.

      aiChildFormID may be 0. The record still renders on the parents' side;
      it simply cannot be bound to a spawned actor, so the CHILD's own bio will
      not carry it until BindSpawnedChildren matches the name later.

      Refuses to create a duplicate: an existing name returns False rather than
      quietly making a second record that would then compete for the same
      spawned actor. }
    If asChildName == ""
        Return False
    EndIf
    If ChildIndex(asChildName) >= 0
        Diag(LOG_ERROR(), "AddChild: '" + asChildName + "' is already on the roster.")
        Return False
    EndIf

    JsonUtil.StringListAdd(StoreFile(), "roster", asChildName, False)
    Int idx = JsonUtil.StringListFind(StoreFile(), "roster", asChildName)
    If idx < 0
        Return False
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".name", asChildName)
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".born", Utility.GetCurrentGameTime())
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".hidden", 0)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".manual", 1)
    JsonUtil.Save(StoreFile())

    Actor kid = Game.GetFormEx(aiChildFormID) as Actor
    If kid != None
        BindChildRef(kid, idx)
        JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".gender", GenderWord(kid))
        JsonUtil.Save(StoreFile())
    EndIf

    If aiMotherFormID != 0
        SetParentByIdStatic(asChildName, aiMotherFormID, 0)
    EndIf
    If aiFatherFormID != 0
        SetParentByIdStatic(asChildName, aiFatherFormID, 1)
    EndIf
    ; Parent counts are already republished by SetParentByIdStatic; the total is
    ; not, and a manually added child moves it.
    RefreshChildTotal()
    Diag(LOG_INFO(), "AddChild: created '" + asChildName + "' at roster index " + idx + ".")
    Return True
EndFunction

; ===========================================================================
; ADOPTION
;
; TAKING OVER A CHILD THAT ALREADY EXISTS, rather than emulating Hearthfire.
; The backlog said adoption was out of scope and it was right about the half it
; was answering: this mod does not need to ADOPT anyone, because Hearthfire and
; every adoption overhaul already do that part well. What it could not do was
; take a child the game had already given the player and treat them like one of
; ours - a record, a life stage, a persona that grows.
;
; AN ADOPTED CHILD IS THE EASIEST CASE THIS MOD HAS, in the one way that has
; cost it the most. Every child either fertility mod spawns is a runtime 0xFF
; reference: it cannot be declared in a succession, and a linked reference to
; one does not survive a save. An adopted child is a PERSISTENT reference with
; a real plugin and local id. It is the only population here for which the
; grown-up identity carry-over could ever work as designed.
;
; SO WE TOUCH AS LITTLE AS POSSIBLE. The adoption quest holds these children in
; a quest ALIAS, and an alias package outranks anything on the actor - which is
; precisely why the two children genuinely at home on the development save were
; the two adopted ones, while thirty of ours were standing in a field. Kinship
; does not move them, does not anchor them and does not send them home. It
; records who they are to the player and how old they are. That is the whole
; feature, and the restraint is the feature.
; ===========================================================================

Int Function SRC_ADOPTED() Global
    Return 3
EndFunction

Bool Function IsAdopted(Int aiIdx) Global
    { True for a child the player took in rather than fathered.

      WHAT IT CHANGES IS NARROW, and deliberately narrower than it was. 1.9.0
      also used this to refuse every home operation, reasoning that an adoption
      quest's alias outranks our packages. True, and the wrong conclusion - see
      SendChildHome. An adopted child now goes home, gets a home set, and is
      re-anchored exactly like any other.

      What is left: the two stage inferences that would otherwise read a bound
      reference as a grown one, the confiscation path that would go looking
      through a female player's own inventory for a baby that never existed,
      the decorator payloads that stop a bio narrating a birth that did not
      happen, and the Forget/Restore pair that hands a persistent NPC back
      cleanly. }
    If aiIdx < 0
        Return False
    EndIf
    Return JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".adopted", 0) == 1
EndFunction

Bool Function AdoptChildStatic(Int aiRefId, Int aiStage) Global
    { The DLL's entry point before 1.12.1. aiStage of -1 means "decide from the
      body". Kept for a DLL older than these scripts; it records the player as
      a parent who took the child in, which is all it ever meant.

      SIGNED, like every other FormID crossing this boundary - Papyrus has no
      unsigned type and Game.GetFormEx takes the full range. }
    Return AdoptChild(Game.GetFormEx(aiRefId) as Actor, aiStage, KIND_ADOPTIVE())
EndFunction

Bool Function AdoptChildAsStatic(Int aiRefId, Int aiStage, Int aiKind) Global
    { The panel's "Add as my child" (1.12.1). aiKind says how the PLAYER is
      this child's parent: KIND_BIRTH or KIND_ADOPTIVE. }
    Return AdoptChild(Game.GetFormEx(aiRefId) as Actor, aiStage, aiKind)
EndFunction

; ===========================================================================
; HOW EACH PARENT IS A PARENT (1.12.1)
;
; child.N.motherKind / child.N.fatherKind: 1 by birth, 2 adoptive. 0 or
; missing on every record made before 1.12.1, and read then from the record's
; `adopted` flag - so nothing already recorded changes meaning.
;
; `adopted` ITSELF NO LONGER SAYS WHO BORE WHOM. It says the record was made
; for a person who already existed - a persistent NPC claimed by hand rather
; than a birth a fertility mod reported - and the mechanics that depend on that
; (no baby item to take, stage inference, Hearthfire's hold, Forget handing a
; persistent NPC back) still read it. What the BIO says comes from the kinds,
; per parent: a female player can have borne a child who was a custom NPC all
; along, and her husband can have taken that child in as his own.
; ===========================================================================

Int Function KIND_BIRTH() Global
    Return 1
EndFunction

Int Function KIND_ADOPTIVE() Global
    Return 2
EndFunction

Int Function ParentKind(Int aiIdx, Int aiIsFather) Global
    { KIND_BIRTH or KIND_ADOPTIVE for one parent slot, whether or not anyone
      is recorded in it. }
    If aiIdx < 0
        Return KIND_BIRTH()
    EndIf
    String field = "child." + aiIdx + ".motherKind"
    If aiIsFather == 1
        field = "child." + aiIdx + ".fatherKind"
    EndIf
    Int k = JsonUtil.GetIntValue(StoreFile(), field, 0)
    If k == KIND_BIRTH() || k == KIND_ADOPTIVE()
        Return k
    EndIf
    If IsAdopted(aiIdx)
        Return KIND_ADOPTIVE()
    EndIf
    Return KIND_BIRTH()
EndFunction

Bool Function TakenInByAll(Int aiIdx) Global
    { True when every RECORDED parent took this child in and none bore or
      fathered them - what `adopted` meant to a bio before 1.12.1, and what the
      decorators and the read API still publish under that name. A child with
      no parent recorded at all reads as the record's own flag. }
    String f = StoreFile()
    Bool hasMother = JsonUtil.GetIntValue(f, "child." + aiIdx + ".motherId", 0) != 0 || \
        JsonUtil.GetStringValue(f, "child." + aiIdx + ".mother", "") != ""
    Bool hasFather = JsonUtil.GetIntValue(f, "child." + aiIdx + ".fatherId", 0) != 0 || \
        JsonUtil.GetStringValue(f, "child." + aiIdx + ".father", "") != ""
    If !hasMother && !hasFather
        Return IsAdopted(aiIdx)
    EndIf
    If hasMother && ParentKind(aiIdx, 0) == KIND_BIRTH()
        Return False
    EndIf
    If hasFather && ParentKind(aiIdx, 1) == KIND_BIRTH()
        Return False
    EndIf
    Return True
EndFunction

String Function KindWord(Int aiKind) Global
    { FOR THE LOG ONLY. Papyrus shares string literals without regard to
      case, so a lone word like this one can come out capitalised by another
      string elsewhere in the script - in play "birth" was logged as "Birth".
      Nothing may compare against it; the decorators send the Int. }
    If aiKind == KIND_ADOPTIVE()
        Return "an adoptive parent"
    EndIf
    Return "a birth parent"
EndFunction

Bool Function SetParentKindAtStatic(Int aiIdx, Int aiIsFather, Int aiKind) Global
    { Says whether one parent slot is a birth parent or an adoptive one. By
      row, like Forget and Restore, because the roster can hold a name twice.
      Written whether or not anyone is in the slot yet, so the answer is there
      when the parent is. }
    If aiIdx < 0 || aiIdx >= JsonUtil.StringListCount(StoreFile(), "roster")
        Diag(LOG_ERROR(), "SetParentKind: no row " + aiIdx + " on the roster.")
        Return False
    EndIf
    If aiKind != KIND_BIRTH() && aiKind != KIND_ADOPTIVE()
        Diag(LOG_ERROR(), "SetParentKind: " + aiKind + " is neither birth (1) nor adoptive (2).")
        Return False
    EndIf
    String role = "mother"
    If aiIsFather == 1
        role = "father"
    EndIf
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + "." + role + "Kind", aiKind)
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "SetParentKind: " + JsonUtil.StringListGet(StoreFile(), "roster", aiIdx) + \
        "'s " + role + " is " + KindWord(aiKind) + ".")
    Return True
EndFunction

Bool Function EditParentsAtStatic(Int aiIdx, Int aiMotherId, Int aiFatherId, Int aiMotherKind, Int aiFatherKind, \
        Int aiChangeMother, Int aiChangeFather) Global
    { The panel's Save for both parent slots, in ONE call (1.12.1).

      ONE CALL BECAUSE THE ORDER MATTERS. Moving the player from father to
      mother means clearing the father before setting the mother - SetParent
      refuses one person as both parents - and two separate dispatches set the
      mother first and were refused. Here clears run first, then sets, then
      the kinds, on one stack.

      aiChangeMother / aiChangeFather are 1 when that slot was edited; its id
      is then the new parent, or 0 to clear it. A kind of 0 leaves it alone. }
    If aiIdx < 0 || aiIdx >= JsonUtil.StringListCount(StoreFile(), "roster")
        Diag(LOG_ERROR(), "EditParents: no row " + aiIdx + " on the roster.")
        Return False
    EndIf
    String nm = JsonUtil.StringListGet(StoreFile(), "roster", aiIdx)
    Bool ok = True
    If aiChangeMother == 1 && aiMotherId == 0
        ok = ClearParentStatic(nm, 0) && ok
    EndIf
    If aiChangeFather == 1 && aiFatherId == 0
        ok = ClearParentStatic(nm, 1) && ok
    EndIf
    If aiChangeMother == 1 && aiMotherId != 0
        ok = SetParentByIdStatic(nm, aiMotherId, 0) && ok
    EndIf
    If aiChangeFather == 1 && aiFatherId != 0
        ok = SetParentByIdStatic(nm, aiFatherId, 1) && ok
    EndIf
    If aiMotherKind != 0 && aiMotherKind != ParentKind(aiIdx, 0)
        ok = SetParentKindAtStatic(aiIdx, 0, aiMotherKind) && ok
    EndIf
    If aiFatherKind != 0 && aiFatherKind != ParentKind(aiIdx, 1)
        ok = SetParentKindAtStatic(aiIdx, 1, aiFatherKind) && ok
    EndIf
    Return ok
EndFunction

Bool Function AdoptChild(Actor akWho, Int aiStage = -1, Int aiKind = 2) Global
    { Puts an actor who already exists onto the roster as the player's child.

      FOR HEARTHFIRE ADOPTIONS FIRST, but nothing here is Hearthfire-specific
      and deliberately so: it works for a child from any adoption overhaul, a
      follower mod's orphan, or an NPC the player has simply decided is theirs.
      Asking which quest owns them would make this depend on the one thing that
      varies most between load orders.

      THE STAGE STARTS AT CHILD, not newborn, and that is the whole shape of
      the request. There is no birth to count from - the record is created
      today for a person who has been alive the whole time - so the clock is
      planted where the body already is and runs on from there: child, then
      adolescent, then adult, exactly as for a child taken at birth.

      REFUSES RATHER THAN GUESSES in all four ways it can go wrong, because
      each one produces a record that is worse than no record:

        - the player, who cannot be his own son;
        - an actor already bound to a record, which would give one NPC two
          identities - the same failure BindChildRef exists to refuse;
        - a name already on the roster, which is keyed by name, so the second
          one could never be found again;
        - an actor with no name at all. }
    If akWho == None
        Diag(LOG_ERROR(), "Adopt: no actor.")
        Return False
    EndIf
    If akWho == Game.GetPlayer()
        Diag(LOG_ERROR(), "Adopt: that is you.")
        Return False
    EndIf
    Int refId = akWho.GetFormID()
    Int already = JsonUtil.GetIntValue(StoreFile(), "ref." + refId + ".child", -1)
    If already >= 0
        String had = JsonUtil.GetStringValue(StoreFile(), "child." + already + ".name", "?")
        If JsonUtil.GetIntValue(StoreFile(), "child." + already + ".hidden", 0) == 1
            Diag(LOG_WARN(), "Adopt: " + had + " is already on the roster as record " + \
                already + ", tombstoned. Restore that record rather than making a " + \
                "second one - the first still holds their parents and their stage.")
        Else
            Diag(LOG_WARN(), "Adopt: " + had + " is already record " + already + ".")
        EndIf
        Return False
    EndIf
    String nm = akWho.GetDisplayName()
    If nm == ""
        Diag(LOG_ERROR(), "Adopt: that actor has no name to key a record on.")
        Return False
    EndIf
    If ChildIndex(nm) >= 0
        Diag(LOG_ERROR(), "Adopt: there is already a child called '" + nm + "'. The " + \
            "roster is keyed by name, so a second one could never be looked up. " + \
            "Rename one of them first.")
        Return False
    EndIf

    JsonUtil.StringListAdd(StoreFile(), "roster", nm, False)
    Int idx = JsonUtil.StringListFind(StoreFile(), "roster", nm)
    If idx < 0
        Return False
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".name", nm)
    ; `born` IS WHEN THE RECORD WAS MADE and is honest about that here, exactly
    ; as it is for a seeded child. It is not used to compute this child's stage -
    ; stageBase is, and PlantStage sets it below - so nothing reads it as a
    ; birthday. See StageForChild.
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".born", Utility.GetCurrentGameTime())
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".hidden", 0)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".manual", 1)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".adopted", 1)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".source", SRC_ADOPTED())
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".gender", GenderWord(akWho))
    JsonUtil.Save(StoreFile())

    BindChildRef(akWho, idx)
    MarkChildActor(akWho, idx)

    ; HOW THE PLAYER IS THEIR PARENT, and the same for the other slot until
    ; someone says otherwise: a child you bore is most often your partner's by
    ; birth too, and a child you took in was most often taken in by both of
    ; you. Either is one click to change in the panel.
    If aiKind != KIND_BIRTH()
        aiKind = KIND_ADOPTIVE()
    EndIf
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".motherKind", aiKind)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".fatherKind", aiKind)
    JsonUtil.Save(StoreFile())

    ; THE PLAYER IS THE PARENT, on whichever side they are. Taken from sex
    ; rather than assumed, the same rule the rest of the store follows - a
    ; female player is a mother, not a father with a different pronoun.
    Actor pc = Game.GetPlayer()
    Int isFather = 1
    If pc.GetActorBase() != None && pc.GetActorBase().GetSex() == 1
        isFather = 0
    EndIf
    SetParentByIdStatic(nm, pc.GetFormID(), isFather)

    ; THE OTHER PARENT FROM THE GAME'S OWN RECORDS (1.12.1). Mila Valentia is
    ; Carlotta's daughter in Skyrim.esm, and was recorded with no mother. The
    ; game's relationship records say who an NPC's parents are; the one on the
    ; other side from the player fills the empty slot, as a BIRTH parent, since
    ; that is what those records describe. Only a single clear answer is
    ; taken - two candidates for the slot, or none, leave it empty.
    ;
    ; THE SEX IS isFather ITSELF, not its opposite: the player in the father
    ; slot (1) leaves the mother's to fill, and a mother is sex 1. dev1 asked
    ; for 1 - isFather - the player's own sex - and found nobody for Mila.
    Actor gameParent = SNKin_Native.GameParentOf(akWho, isFather)
    If gameParent != None && gameParent != pc
        If SetParentByIdStatic(nm, gameParent.GetFormID(), 1 - isFather)
            String slot = "motherKind"
            If isFather == 0
                slot = "fatherKind"
            EndIf
            JsonUtil.SetIntValue(StoreFile(), "child." + idx + "." + slot, KIND_BIRTH())
            JsonUtil.Save(StoreFile())
            Diag(LOG_INFO(), nm + "'s other parent is " + gameParent.GetDisplayName() + \
                ", from the game's own family records.")
        EndIf
    EndIf

    Int stage = aiStage
    If stage < 0 || stage > STAGE_ADULT()
        ; THE BODY ANSWERS WHEREVER IT CAN, which is the same rule the stage
        ; clock uses. IsChild reads the race off the 3D, so it is only
        ; meaningful for an actor that is loaded - and an adoption happens with
        ; the child standing in front of you, which is exactly when it is.
        stage = 3   ; child
        If akWho.Is3DLoaded() && !akWho.IsChild()
            stage = STAGE_ADULT()
        EndIf
    EndIf
    PlantStage(idx, stage)

    RefreshChildTotal()
    Diag(LOG_INFO(), "Recorded " + nm + " as record " + idx + " (the player is " + \
        KindWord(aiKind) + "), planted at " + StageName(stage) + \
        ". Kinship records them and ages them; it does NOT move them or manage " + \
        "their home - whatever holds them already does.")
    If Notify()
        Debug.Notification("[Kinship] " + nm + " is now recorded as your child")
    EndIf
    SignalBirth(idx)
    Return True
EndFunction

String Function GenderWord(Actor akActor) Global
    If akActor == None || akActor.GetActorBase() == None
        Return ""
    EndIf
    If akActor.GetActorBase().GetSex() == 1
        Return "daughter"
    EndIf
    Return "son"
EndFunction

Bool Function BindChildRef(Actor akChild, Int aiIdx) Global
    { Binds one actor reference to one child record, and REFUSES to bind a
      reference that already belongs to a different child.

      Fertility Mode makes this a real risk rather than a theoretical one:
      SpawnedChildActorRefs is keyed by APPEARANCE ARCHETYPE, not by child, so
      two of the player's children sharing a class, race and gender share one
      slot - and FMR re-summons the first one's actor for the second without
      renaming it. Binding blindly would then hand one NPC two identities, and
      whichever record was read last would win.

      Returns False when the reference is already spoken for. }
    If akChild == None || aiIdx < 0
        Return False
    EndIf
    Int refId = akChild.GetFormID()
    Int existing = JsonUtil.GetIntValue(StoreFile(), "ref." + refId + ".child", -1)
    If existing >= 0 && existing != aiIdx
        Diag(LOG_WARN(), akChild.GetDisplayName() + " is already bound to record " + \
            existing + "; refusing to also bind it to " + aiIdx + \
            ". Two children are sharing one spawned actor - Fertility Mode reuses " + \
            "an actor when two children share an appearance archetype.")
        Return False
    EndIf
    StorageUtil.SetIntValue(akChild, "SNKin_Bound", 1)
    JsonUtil.SetIntValue(StoreFile(), "ref." + refId + ".child", aiIdx)
    JsonUtil.Save(StoreFile())
    ; SNKin_Bound is OURS and may be cleared wholesale by a migration. The
    ; exported flag is published separately so consumers never read it.
    StampChildActor(akChild)
    Return True
EndFunction

Bool Function ForgetChild(String asChildName)
    { Instance entry point for the web API. See ForgetChildStatic. }
    Return ForgetChildStatic(asChildName)
EndFunction

Bool Function ForgetChildAtStatic(Int aiIndex) Global
    { Hides a roster entry BY INDEX, which is the only unambiguous way to name
      one.

      EVERY OTHER ENTRY POINT RESOLVES BY NAME, and the roster can legitimately
      hold the same name twice. Loading a save from before a birth and letting
      it happen again leaves two records called "Fastred's daughter" - both
      real, one belonging to a timeline that no longer exists - and
      StringListFind returns the FIRST, so by-name Forget and by-name rename
      both aim at whichever came earlier regardless of which the player meant.

      The panel already knows the index of the row the player clicked. Passing
      it through, rather than the display name, removes the ambiguity instead
      of asking the player to work around it. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    If aiIndex < 0 || aiIndex >= n
        Diag(LOG_ERROR(), "ForgetChildAt: index " + aiIndex + " is not on the roster.")
        Return False
    EndIf
    Return ForgetAtIndex(aiIndex, JsonUtil.GetStringValue(StoreFile(), \
        "child." + aiIndex + ".name", "child." + aiIndex))
EndFunction

Bool Function ForgetChildStatic(String asChildName) Global
    { Hides a roster entry that should not be there.

      A TOMBSTONE, NEVER A REMOVAL. The roster index IS the record key, and
      both parent.<id>.kids and ref.<formid>.child store those indices - so
      deleting entry 29 would shift 30 and 31 down and silently repoint every
      reverse index at the wrong child. The slot stays; only its visibility
      changes.

      The parent links ARE withdrawn, because a hidden child should stop
      appearing in its parents' bios immediately - that is usually the whole
      reason for hiding it.

      Written for cross-playthrough contamination: JsonUtil keeps ONE file per
      install rather than per save, so a second character's children appear in
      the first character's roster. Nicollette1 arrived that way, recorded at
      game time 62 in a playthrough that had nothing to do with this one. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "ForgetChild: no child named '" + asChildName + "' on the roster.")
        Return False
    EndIf
    Return ForgetAtIndex(idx, asChildName)
EndFunction

Bool Function ForgetAtIndex(Int aiIndex, String asLabel) Global
    { The tombstone itself. Both Forget entry points end here, so the by-name
      and by-index routes cannot drift apart. asLabel is for the log only. }
    Int mId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIndex + ".motherId", 0)
    If mId != 0
        JsonUtil.IntListRemove(StoreFile(), ParentPath(mId), aiIndex, True)
    EndIf
    Int fId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIndex + ".fatherId", 0)
    If fId != 0
        JsonUtil.IntListRemove(StoreFile(), ParentPath(fId), aiIndex, True)
    EndIf
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIndex + ".hidden", 1)
    JsonUtil.Save(StoreFile())

    ; Republish immediately rather than waiting for the next sweep. A hidden
    ; record is this mod stating the actor is not the player's child in this
    ; timeline, and the exported flag has to agree from that instant - a guard
    ; reading a stale 1 would keep blocking, which is at least safe, but a stale
    ; count feeds a disposition and would simply be wrong.
    Actor kid = Game.GetFormEx(JsonUtil.GetIntValue(StoreFile(), \
        "child." + aiIndex + ".refId", 0)) as Actor
    If kid != None
        StorageUtil.SetIntValue(kid, "SNKin_IsPlayerChild", 0)
        ; AN ADOPTED CHILD IS GIVEN BACK PROPERLY, and this is the one kind
        ; where that matters. Every other child on this roster is a runtime
        ; spawn: forget it and the reference is gone, so whatever stayed
        ; stamped on it went with it. An adopted child is a PERSISTENT NPC who
        ; carries on living in the world - Lucia does not stop existing because
        ; a record was tombstoned - and a stale SNKin_ChildStage on her would
        ; keep answering for a record that no longer speaks.
        ;
        ; SNKin_Bound is cleared for adopted children ONLY. BindSpawnedChildren
        ; walks Fertility Mode's own array and would simply re-bind one of its
        ; spawns on the next sweep, once per sweep, forever; it can never see a
        ; vanilla NPC, so there is nothing to re-bind here.
        ;
        ; UNSET RATHER THAN ZEROED for the three that are read as values. A
        ; stage of 0 is `newborn` and a plasticity of 0 is a person nobody can
        ; reach - both are claims, and this is the absence of a claim. Removing
        ; the entry hands every consumer back its own default, which is what
        ; they had before this mod ever saw the actor.
        If IsAdopted(aiIndex)
            StorageUtil.SetIntValue(kid, "SNKin_Bound", 0)
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildStage")
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildPlasticity")
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildRecordId")
        EndIf
    EndIf
    RefreshParentCount(mId)
    RefreshParentCount(fId)
    RefreshChildTotal()

    Diag(LOG_INFO(), "ForgetChild: " + asLabel + " (row " + aiIndex + \
        ") hidden and unlinked from both parents.")
    Return True
EndFunction

Bool Function RestoreChildStatic(String asChildName) Global
    { Undoes ForgetChild. Hiding is reversible on purpose - it is a judgement
      about which save a record belongs to, not a statement that the record is
      wrong, and those judgements can be mistaken. Parent links must be
      re-made by hand, since withdrawing them was the point. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Return False
    EndIf
    Return RestoreAtIndex(idx, asChildName)
EndFunction

Bool Function RestoreChildAtStatic(Int aiIndex) Global
    { The panel's Restore. BY ROW, for the reason Forget is: two records can
      share a name, and a by-name restore would bring back the first of them
      whichever row was clicked.

      NOTHING CALLED A RESTORE BEFORE 1.12.1. Forget kept the actor tied to
      its hidden record, so adopting them again was refused - with a log line
      telling the player to restore a record no button could restore. }
    If aiIndex < 0 || aiIndex >= JsonUtil.StringListCount(StoreFile(), "roster")
        Diag(LOG_ERROR(), "RestoreChild: no row " + aiIndex + " on the roster.")
        Return False
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIndex + ".hidden", 0) != 1
        Diag(LOG_WARN(), "RestoreChild: row " + aiIndex + " was not forgotten.")
        Return False
    EndIf
    Return RestoreAtIndex(aiIndex, JsonUtil.StringListGet(StoreFile(), "roster", aiIndex))
EndFunction

Bool Function RestoreAtIndex(Int idx, String asChildName) Global
    { The restore itself. Both entry points end here. }
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".hidden", 0)
    JsonUtil.Save(StoreFile())
    Actor kid = Game.GetFormEx(JsonUtil.GetIntValue(StoreFile(), \
        "child." + idx + ".refId", 0)) as Actor
    If kid != None
        StorageUtil.SetIntValue(kid, "SNKin_IsPlayerChild", 1)
        ; PUTS BACK EXACTLY WHAT FORGETTING TOOK OFF. Only an adopted child
        ; loses its binding on the way out - see ForgetAtIndex - and without
        ; this the record would come back while the decorator still could not
        ; find it from the actor, which is a restore in name only. The stage
        ; keys re-publish on the next sweep from the record, which is where
        ; they came from.
        If IsAdopted(idx)
            BindChildRef(kid, idx)
            MarkChildActor(kid, idx)
        EndIf
    EndIf
    RefreshChildTotal()
    Diag(LOG_INFO(), "RestoreChild: " + asChildName + " is visible again.")
    Return True
EndFunction

Bool Function ResetAllRecordsStatic() Global
    { Empties this playthrough's store: the panel's Start over.

      IN THE GAME, NOT BY DELETING A FILE. Since 1.11 every save carries its
      own copy of the store and writes it back while loading, so a player who
      deletes the JSON gets it back on the next load. Emptying the document
      here, then saving the game, is the reset that sticks.

      The DLL has already copied the file aside (.before-reset-<time>) before
      dispatching this; that copy is the only way back.

      EVERY MARK THIS MOD PUT ON AN ACTOR GOES TOO. Children lose the public
      contract keys, parents their counts, watched mothers their pending
      birth. Unset rather than zeroed, so each consumer gets back the default
      it had before Kinship ever saw the actor.

      KEPT: the schema numbers, so the next sweep does not run every migration
      on an empty document. Actors already in the world stay there - Kinship
      only stops treating them as family. }
    Float now = Utility.GetCurrentRealTime()
    Float held = StorageUtil.GetFloatValue(None, "SNKin_SweepLock", 0.0)
    If held > 0.0 && held <= now && (now - held) < 30.0
        Diag(LOG_WARN(), "Reset: a check is running. Nothing was erased - try again in a moment.")
        Debug.Notification("Kinship is busy - try Start over again in a moment.")
        Return False
    EndIf
    ; Held for the duration, so a sweep cannot write records back mid-reset.
    StorageUtil.SetFloatValue(None, "SNKin_SweepLock", now)

    String f = StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")
    Int i = 0
    While i < n
        Actor kid = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + i + ".refId", 0)) as Actor
        If kid
            StorageUtil.UnsetIntValue(kid, "SNKin_IsPlayerChild")
            StorageUtil.UnsetIntValue(kid, "SNKin_Bound")
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildStage")
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildPlasticity")
            StorageUtil.UnsetIntValue(kid, "SNKin_ChildRecordId")
        EndIf
        i += 1
    EndWhile

    Int np = JsonUtil.IntListCount(f, "people.ids")
    i = 0
    While i < np
        Actor p = Game.GetFormEx(JsonUtil.IntListGet(f, "people.ids", i)) as Actor
        If p
            StorageUtil.UnsetIntValue(p, "SNKin_ChildrenByPlayer")
        EndIf
        i += 1
    EndWhile

    Int nw = StorageUtil.FormListCount(None, "SNKin_Watch")
    i = 0
    While i < nw
        Form m = StorageUtil.FormListGet(None, "SNKin_Watch", i)
        If m
            StorageUtil.UnsetIntValue(m, "SNKin_Awaiting")
            StorageUtil.UnsetFloatValue(m, "SNKin_AwaitingAt")
            StorageUtil.UnsetFloatValue(m, "SNKin_AwaitingSince")
            StorageUtil.UnsetFloatValue(m, "SNKin_BornAt")
            StorageUtil.UnsetIntValue(m, "SNKin_ByPlayer")
            StorageUtil.UnsetFloatValue(m, "SNKin_LastBaby")
            StorageUtil.UnsetStringValue(m, "SNKin_LiveFather")
            StorageUtil.UnsetFormValue(m, "SNKin_LiveFatherRef")
        EndIf
        i += 1
    EndWhile
    StorageUtil.FormListClear(None, "SNKin_Watch")
    StorageUtil.FormListClear(None, "SNKin_SweepWho")
    StorageUtil.SetIntValue(None, "SNKin_PlayerChildTotal", 0)

    Int schema = JsonUtil.GetIntValue(f, "schema", 0)
    Int peopleSchema = JsonUtil.GetIntValue(f, "peopleSchema", 0)
    JsonUtil.ClearAll(f)
    If schema > 0
        JsonUtil.SetIntValue(f, "schema", schema)
    EndIf
    If peopleSchema > 0
        JsonUtil.SetIntValue(f, "peopleSchema", peopleSchema)
    EndIf
    JsonUtil.Save(f)

    StorageUtil.SetFloatValue(None, "SNKin_SweepLock", 0.0)
    Diag(LOG_WARN(), "Reset: every record erased (" + n + " children, " + np + \
        " people, " + nw + " watched). The copy taken before is beside the store.")
    Debug.Notification("Kinship: every record erased. Save your game to keep the reset.")
    Return True
EndFunction

; ===========================================================================
; THE PUBLIC PAPYRUS CONTRACT
;
; Three StorageUtil keys other mods may read. Everything else in this script -
; including SNKin_Bound - is internal and may change or be cleared wholesale by
; a migration without notice.
;
;   SNKin_IsPlayerChild     Int, per actor. 1 if this actor is one of the
;                           player's children on our roster.
;   SNKin_ChildrenByPlayer  Int, per actor. Non-hidden children this actor
;                           co-parents with the player.
;   SNKin_PlayerChildTotal  Int, global (None scope). Non-hidden children on
;                           the roster.
;
; INTS, NOT STRINGS: StorageUtil Strings do not survive a save reload. Ints,
; Floats and Forms do.
;
; GROUND TRUTH, NOT KNOWLEDGE. A count of 2 says nothing about whether anyone
; has heard of either child. A consumer that treats these as knowledge will
; produce omniscient NPCs; who knows what belongs to the mod modelling
; perception, not to the one keeping the records.
;
; Kinship's roster holds ONLY the player's children, so "how many children does
; she have" is a question this cannot answer - only "how many by the player".
; The key is named for what it actually means.
; ===========================================================================

Function StampChildActor(Actor akChild) Global
    ; Publishes SNKin_IsPlayerChild for one actor.
    ;
    ; Resolves the same way the decorator does - bound reference first, display
    ; name second - so the Papyrus flag and kinship_is_child cannot disagree.
    ; They used to: an unbound child read as "not a child" here while rendering
    ; a full parentage block there, and a guard reading the flag would have let
    ; the player romance his own daughter.
    ;
    ; Also writes child.<idx>.refId, the reverse of ref.<formid>.child, so
    ; ForgetChild can reach the actor to clear the flag without a search.
    If akChild == None
        Return
    EndIf
    Int idx = JsonUtil.GetIntValue(StoreFile(), "ref." + akChild.GetFormID() + ".child", -1)
    If idx < 0
        idx = ChildIndex(akChild.GetDisplayName())
    EndIf
    If MarkChildActor(akChild, idx)
        Return
    EndIf
    StorageUtil.SetIntValue(akChild, "SNKin_IsPlayerChild", 0)
EndFunction

Bool Function MarkChildActorById(Int aiRefId, Int aiIdx) Global
    { MarkChildActor for the native decorators (1.12.1), which find a child
      during a prompt render and queue this to the game thread rather than
      write from inside the render. }
    Return MarkChildActor(Game.GetFormEx(aiRefId) as Actor, aiIdx)
EndFunction

Bool Function MarkChildActor(Actor akChild, Int aiIdx) Global
    ; Flags one actor as the player's child, given an ALREADY RESOLVED roster
    ; index. Returns False without writing anything if the index is not a live
    ; child, so a caller can tell "marked" from "not one".
    ;
    ; SPLIT OUT FROM StampChildActor BECAUSE THE SWEEP CANNOT FIND MOST
    ; CHILDREN. Stamping only what walks out of SpawnedChildActorRefs reached 2
    ; of 32 on the development save - that array is new Actor[128] over an
    ; archetype space of 220 and is keyed by appearance, not by child, so it is
    ; a cache of a few summoned adults rather than a list of anyone. Toryy has
    ; been summoned AND followed the player and is still not in it.
    ;
    ; The decorators do not have that problem: they resolve whatever actor they
    ; are handed. So they call this, and every child SkyrimNet renders a bio for
    ; gets flagged - which for a romance guard is exactly the right population,
    ; since nobody romances an NPC they have never spoken to.
    ;
    ; ONLY EVER WRITES A 1. Writing a 0 from a decorator would add a co-save
    ; entry for every NPC in Skyrim - 3,151 of them on this install - to record
    ; a value identical to the default. Clearing is left to the paths that know
    ; a child STOPPED being one: ForgetChild, and the sweep over bound refs.
    If akChild == None || aiIdx < 0
        Return False
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".hidden", 0) == 1
        Return False
    EndIf
    StorageUtil.SetIntValue(akChild, "SNKin_IsPlayerChild", 1)
    ; Reverse pointer, so ForgetChild can reach this actor to clear the flag.
    ; Written once per child and then never again, so the save stays off the
    ; hot path of a decorator that runs on every bio build.
    Int refId = akChild.GetFormID()
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0) != refId
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".refId", refId)
        JsonUtil.Save(StoreFile())
    EndIf
    ; THE EARLIEST MOMENT A UUID CAN BE READ, and for many children the only
    ; one. Growing up destroys this reference - Beeing Female deletes it
    ; outright - so a UUID not captured while the child is alive is a UUID that
    ; can never be captured. Writes once and then costs a single string read.
    CaptureUuid(aiIdx, akChild)

    ; A HANDLE THAT OUTLIVES THE ACTOR, published for other mods.
    ;
    ; ASKED FOR BY Relationships, and it inverts a problem this mod got wrong
    ; first. The obvious offer was a pointer to the previous reference - and it
    ; is useless, because that reference has been DELETED by the time anyone
    ; could follow it. Beeing Female calls child.Delete() in the same function
    ; that spawns the adult, and StorageUtil reads are keyed by form: the
    ; pointer would be the address of a demolished house.
    ;
    ; So publish the record instead. A consumer keys its own state to this
    ; rather than to the actor, and then nothing needs migrating at the
    ; transition, because nothing was ever attached to the thing that gets
    ; destroyed. No timing window, no migration code, and it survives all five
    ; stage changes rather than needing a pointer chain walked back.
    ;
    ; +1 SO THAT ZERO MEANS ABSENT. The roster index is 0-based and index 0 is
    ; a perfectly ordinary child - on the development save it is Nicollette -
    ; so publishing it raw would make exactly one child indistinguishable from
    ; "no record". That is the worst kind of bug: correct for everyone except
    ; one person, forever.
    ;
    ; TREAT IT AS OPAQUE. It is a stable identifier, not an index into anything
    ; of ours, and it is only stable because this roster is append-only:
    ; ForgetChild tombstones and never removes, precisely because the index is
    ; already load-bearing as a record key internally.
    StorageUtil.SetIntValue(akChild, "SNKin_ChildRecordId", aiIdx + 1)
    Return True
EndFunction

Function RefreshParentCount(Int aiFormID) Global
    ; Publishes SNKin_ChildrenByPlayer for one parent.
    ;
    ; The reverse index already excludes hidden children - ForgetChild withdraws
    ; both parent links - so its length IS the count, with no filtering here.
    If aiFormID == 0
        Return
    EndIf
    Actor p = Game.GetFormEx(aiFormID) as Actor
    If p == None
        Return
    EndIf
    StorageUtil.SetIntValue(p, "SNKin_ChildrenByPlayer", \
        JsonUtil.IntListCount(StoreFile(), ParentPath(aiFormID)))
EndFunction

Int Function RefreshChildTotal() Global
    ; Publishes SNKin_PlayerChildTotal and returns it.
    ;
    ; Lets a consumer skip its whole jealousy path in one Papyrus read when the
    ; player has fathered nobody, before spending anything on an LLM call.
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int total = 0
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            total += 1
        EndIf
        i += 1
    EndWhile
    StorageUtil.SetIntValue(None, "SNKin_PlayerChildTotal", total)
    Return total
EndFunction

String Function DumpExports()
    { Writes every exported key to snkin.log, for verifying the contract from
      outside the game. Instance, not Global, so the web API can dispatch it.

      The line that matters is any child reading IsPlayerChild=1 Bound=0. That
      is a child the OLD Papyrus guard could not see - the flag now resolves by
      bound reference OR display name, the same two paths the decorator uses,
      instead of by the binding result alone. Before this, such a child looked
      like a stranger to any mod gating on SNKin_Bound. }
    Diag(LOG_INFO(), "--- exports --- SNKin_PlayerChildTotal = " + \
        StorageUtil.GetIntValue(None, "SNKin_PlayerChildTotal", 0))
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            String line = "  " + JsonUtil.GetStringValue(StoreFile(), "child." + i + ".name", "?")
            Actor kid = Game.GetFormEx(JsonUtil.GetIntValue(StoreFile(), \
                "child." + i + ".refId", 0)) as Actor
            If kid == None
                line += ": no actor of its own"
            Else
                line += ": IsPlayerChild=" + StorageUtil.GetIntValue(kid, "SNKin_IsPlayerChild", 0) + \
                    " Bound=" + StorageUtil.GetIntValue(kid, "SNKin_Bound", 0)
            EndIf
            line += "  mother " + ExportedParent(JsonUtil.GetIntValue(StoreFile(), \
                "child." + i + ".motherId", 0))
            line += "  father " + ExportedParent(JsonUtil.GetIntValue(StoreFile(), \
                "child." + i + ".fatherId", 0))
            If StagesEnabled()
                Int st = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".stage", -1)
                line += "  stage " + StageName(st) + "/" + PlasticityFor(st)
            EndIf
            Diag(LOG_INFO(), line)
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "--- end exports ---")
    Return "ok"
EndFunction

String Function ExportedParent(Int aiFormID) Global
    { One parent rendered as name[count], or "-" when unrecorded. Reads the
      published key rather than recomputing it, so a drift between the store and
      what was exported shows up here instead of being papered over. }
    If aiFormID == 0
        Return "-"
    EndIf
    Actor p = Game.GetFormEx(aiFormID) as Actor
    If p == None
        Return "(unresolvable)"
    EndIf
    Return p.GetDisplayName() + "[" + \
        StorageUtil.GetIntValue(p, "SNKin_ChildrenByPlayer", 0) + "]"
EndFunction

Function RefreshKinshipExports() Global
    ; Full republish, driven from the sweep.
    ;
    ; Walks the roster rather than any list of parents, because there is no such
    ; list - a parent exists only as a reverse index keyed by FormID. A parent
    ; whose last child was withdrawn is therefore NOT visited here and would
    ; keep a stale count; ClearParent and ForgetChild refresh those precisely at
    ; the point of change, which is the only moment the affected FormID is known.
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            RefreshParentCount(JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0))
            RefreshParentCount(JsonUtil.GetIntValue(StoreFile(), "child." + i + ".fatherId", 0))

            ; RE-STAMP FROM THE STORED REFERENCE, because the flag and the
            ; records live in different places and can disagree.
            ;
            ; SNKin_IsPlayerChild is a StorageUtil value, which lives in the
            ; CO-SAVE and follows save state. The roster lives in a JsonUtil
            ; file, which is per-install and does not. Load an earlier save and
            ; the flag reverts while the record stays - measured, not theorised:
            ; Toryy read IsPlayerChild=1 one session and 0 the next, having been
            ; stamped by a conversation that the reloaded save predated.
            ;
            ; Bound children were never affected, because BindSpawnedChildren
            ; re-stamps them every sweep. This does the same for everyone else,
            ; using the refId MarkChildActor recorded the first time the child
            ; was ever resolved. So the flag is durable after first contact
            ; rather than needing a fresh conversation after every save load.
            Int refId = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".refId", 0)
            Actor kid = None
            If refId != 0
                kid = Game.GetFormEx(refId) as Actor
                If kid != None
                    MarkChildActor(kid, i)
                EndIf
            EndIf
            ; Ages the record whether or not the child has an actor, and stamps
            ; the actor when there is one. Most of the player's children never
            ; spawn an NPC at all and they still grow up.
            RefreshChildStage(i, kid)
        EndIf
        i += 1
    EndWhile
    RefreshChildTotal()
EndFunction

; ===========================================================================
; LIFE STAGES
;
; A stage is DATA, not geometry. Skyrim has child races and adult races and
; nothing between, so there is no body for a toddler or an adolescent - but a
; stage does not need one. It needs a record and a persona, and SkyrimNet gives
; distinct personas to distinct references even when they share an ActorBase.
; Two of the player's sons, engine-identical in every rendered respect, already
; play as different people.
;
; Off by default. Everything here is inert unless kinStagesEnabled is set, so
; an existing install updating into this sees exactly what it had.
;
; Published for consumers:
;   SNKin_ChildStage       Int, per actor. 0 newborn .. 5 adult.
;   SNKin_ChildPlasticity  Int, per actor. 0-100, how far this child's values
;                          can still be moved by the people around them.
;
; PLASTICITY IS THE POINT OF HAVING STAGES AT ALL. Without it a stage is a
; label; with it, childhood is a WINDOW - values bend early and set later, so
; when you try to shape a child matters as much as whether you try. What a
; child actually values is not ours to hold: that belongs to whichever mod
; models disposition, exactly as knowledge belongs to whichever mod models
; perception. This publishes how movable they are and stays out of the rest.
; ===========================================================================

Int Function STAGE_ADULT() Global
    Return 5
EndFunction

Bool Function StagesEnabled() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinStagesEnabled", False)
EndFunction

Int Function StageCap() Global
    ; THE OLDEST A CHILD'S CLOCK MAY TAKE THEM (1.13): a player's request for
    ; children who never grow up. Adult is the old behaviour and the default;
    ; Adolescent or Child stops the clock there, and with it everything that
    ; hangs off reaching adult - the adult body, the rewritten bio, the
    ; succession. Anything that is not exactly one of the other two reads as
    ; Adult, so a mistyped value never freezes anyone.
    ;
    ; IT CAPS THE CLOCK, NOT THE EVIDENCE. A child already grown stays grown,
    ; and a child another mod grows up - Fertility Mode's trained adults,
    ; Beeing Female's own grow-up - is still that mod's call. See StageForChild.
    String s = SkyrimNetApi.GetConfigString(CFG(), "kinStageMax", "Adult")
    If s == "Child"
        Return 3
    ElseIf s == "Adolescent"
        Return 4
    EndIf
    Return STAGE_ADULT()
EndFunction

String Function StageName(Int aiStage) Global
    If aiStage <= 0
        Return "newborn"
    ElseIf aiStage == 1
        Return "infant"
    ElseIf aiStage == 2
        Return "toddler"
    ElseIf aiStage == 3
        Return "child"
    ElseIf aiStage == 4
        Return "adolescent"
    EndIf
    Return "adult"
EndFunction

Float Function StageDurationDays(Int aiStage) Global
    ; GAME DAYS PER STAGE, and deliberately NOT derived from FMR's BabyDuration.
    ; Pacing that depends on another mod's global is pacing we do not control -
    ; the same coupling the parent records were pulled out of.
    If aiStage == 0
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinStageNewbornDays", 3.0)
    ElseIf aiStage == 1
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinStageInfantDays", 14.0)
    ElseIf aiStage == 2
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinStageToddlerDays", 30.0)
    ElseIf aiStage == 3
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinStageChildDays", 90.0)
    ElseIf aiStage == 4
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinStageAdolescentDays", 60.0)
    EndIf
    Return 0.0
EndFunction

Int Function PlasticityFor(Int aiStage) Global
    ; 0-100. Not a probability - a weight a consumer scales its own odds by, so
    ; it can decide what "hard to change" means for its own data.
    ;
    ; Never reaches 0. An adult who cannot be moved at all by anyone is a rock,
    ; not a person, and it would make every attempt on a grown child pointless
    ; rather than difficult.
    If aiStage <= 1
        Return 100
    ElseIf aiStage == 2
        Return 90
    ElseIf aiStage == 3
        Return 70
    ElseIf aiStage == 4
        Return 40
    EndIf
    Return 10
EndFunction

; ===========================================================================
; FERTILITY SOURCES
;
; A fertility mod is a BIRTH DETECTOR and, sometimes, a childhood. Everything
; downstream of the record - the roster, the decorators, the prompt, the
; picker, the panel, drift repair - is already source-agnostic and stays that
; way. Only ingestion differs.
;
; THE TWO SUPPORTED SOURCES WANT OPPOSITE TREATMENT, and that is the whole
; design rather than an inconsistency:
;
;   Fertility Mode Reloaded has a THIN childhood - a carried item, a ten-day
;   timer, a class-training path to adulthood. We supersede it, because the
;   life-stage model is strictly richer and the two cannot both be true.
;
;   Beeing Female NG has a RICH one - continuous scale growth, grow-to-adult
;   with inherited stats, an add-on framework for child bases across races. We
;   CONSUME it. Re-implementing growth on top of a system that already does it
;   well would be duplicated effort fighting a better implementation, and its
;   grow-to-adult already solves the problem we have no answer for.
;
; So `SourceOwnsGrowth` is the switch the whole life-stage layer hangs off.
; Where it answers True, our stages read theirs; where False, we provide them.
;
; NO TYPED SCRIPT DEPENDENCY ON BEEING FEMALE, deliberately. FMR needs
; _JSW_BB_Storage, which has to be vendored to compile against and cannot be
; redistributed. BF NG exposes everything through documented StorageUtil keys
; and mod events (docs/authors/state-data.md), so this reads it with nothing
; vendored at all. Any future source added the same way costs a config table
; rather than a compile-time dependency.
; ===========================================================================

Int Function SRC_NONE() Global
    Return 0
EndFunction

Int Function SRC_FMR() Global
    Return 1
EndFunction

Int Function SRC_BFNG() Global
    Return 2
EndFunction

String Function SourceName(Int aiSource) Global
    If aiSource == SRC_FMR()
        Return "Fertility Mode"
    ElseIf aiSource == SRC_BFNG()
        Return "Beeing Female"
    ElseIf aiSource == SRC_ADOPTED()
        Return "adoption"
    EndIf
    Return "unknown"
EndFunction

Bool Function HasFmr() Global
    ; Fertility Mode v3 masters Fertility Mode.esm and resolves every FormID
    ; this mod hardcodes identically, so it satisfies this the same way FMR
    ; does and needs no separate case.
    Return Game.GetModByName("Fertility Mode.esm") != 255
EndFunction

Bool Function HasBfng() Global
    ; Checked as both a regular and a light plugin. BeeingFemale.esm ships as a
    ; full master today, but a future ESL-flagged build would answer 255 to
    ; GetModByName and silently disable the whole path.
    If Game.GetModByName("BeeingFemale.esm") != 255
        Return True
    EndIf
    Return Game.GetLightModByName("BeeingFemale.esm") != 255
EndFunction

Bool Function SourceOwnsGrowth(Int aiSource) Global
    { True when the fertility mod runs its own childhood and ours must stand
      down. See the section header - this is the switch, not a detail. }
    Return aiSource == SRC_BFNG()
EndFunction

Int Function NextBirthGroup() Global
    { An id shared by every child of ONE pregnancy.

      NOT DERIVED FROM THE BIRTH TIME, and this save is why. Titus and Leif
      carry the same stamp to four decimals - 167.4088 - and are not siblings
      at all: Camilla Valerius and Ganna Uriel delivered in the same instant,
      each to a different child, which is the same simultaneous maturation the
      tie detector exists for. Grouping by timestamp would have declared them
      twins AND given each the other's mother.

      So the group comes from the labour event - one event, one pregnancy, one
      mother - and never from coincidence. A counter is enough. }
    Int n = JsonUtil.GetIntValue(StoreFile(), "nextBirthGroup", 1)
    JsonUtil.SetIntValue(StoreFile(), "nextBirthGroup", n + 1)
    JsonUtil.Save(StoreFile())
    Return n
EndFunction

Function CaptureUuid(Int aiIdx, Actor akWho) Global
    { Records this child's SkyrimNet UUID while the actor is alive.

      THE WHOLE POINT IS TO DO THIS EARLY. When a child grows up the earlier
      reference is DESTROYED - Beeing Female's GrowChildToAdult calls
      child.Delete() in the same function that spawns the adult, and no mod
      event marks the moment. A UUID captured only at transition time would
      therefore never be captured at all.

      The uuid_mappings row outlives the reference, so a succession declared
      afterwards is still well-defined - but only if we kept the UUID. }
    If akWho == None || aiIdx < 0
        Return
    EndIf
    If JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".uuid", "") != ""
        Return
    EndIf
    String u = SkyrimNetApi.GetEntityUUID(akWho)
    If u == ""
        Return
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "child." + aiIdx + ".uuid", u)
    JsonUtil.Save(StoreFile())
EndFunction

; ---------------------------------------------------------------------------
; KINSHIP'S MOMENTS, FOR OTHER MODS (1.13)
;
; Sent through the DLL as SKSE mod events in the standard shape, so another
; DLL hears them as well as a script: sender form, a JSON object as the
; string, 0 as the number. Names and payloads are the shared contract's
; (docs/EVENTS.md), working until both authors agree them. Only for what
; happens in play: a first sweep's catch-up, a backfill and a record entered
; by hand send nothing. Without the DLL, nothing is sent.

Function SignalChild(String asName, Int aiIdx, String asMore, Actor akSender) Global
    { Sends asName for the child at roster index aiIdx: their record id and
      reference, then asMore (",\"key\":value" pairs, or ""). }
    If aiIdx < 0 || SKSE.GetPluginVersion("SkyrimNetKinship") < 0
        Return
    EndIf
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0)
    If rid == -1
        rid = 0
    EndIf
    String json = "{\"record\":" + (aiIdx + 1) + ",\"refId\":" + SNKin_Native.UnsignedId(rid) + asMore + "}"
    SNKin_Native.Signal(asName, json, akSender)
EndFunction

Function SignalBirth(Int aiIdx) Global
    { SNKin_BirthRecorded: a birth, or a child taken in, recorded in play. }
    String c = "child." + aiIdx + "."
    String f = StoreFile()
    Bool adopted = JsonUtil.GetIntValue(f, c + "adopted", 0) == 1
    Int src = JsonUtil.GetIntValue(f, c + "source", 0)
    ; The same test as the read API's bornKnown.
    Bool bornKnown = JsonUtil.GetIntValue(f, c + "manual", 0) != 1 && \
        (src == 1 || src == 2 || JsonUtil.GetIntValue(f, c + "owned", 0) == 1)
    String more = ",\"mother\":" + SNKin_Native.UnsignedId(JsonUtil.GetIntValue(f, c + "motherId", 0)) + \
        ",\"father\":" + SNKin_Native.UnsignedId(JsonUtil.GetIntValue(f, c + "fatherId", 0)) + \
        ",\"motherKind\":\"" + KindName(JsonUtil.GetIntValue(f, c + "motherKind", 0), adopted) + "\"" + \
        ",\"fatherKind\":\"" + KindName(JsonUtil.GetIntValue(f, c + "fatherKind", 0), adopted) + "\"" + \
        ",\"adopted\":" + JsonBool(adopted) + ",\"bornKnown\":" + JsonBool(bornKnown)
    SignalChild("SNKin_BirthRecorded", aiIdx, more, Game.GetFormEx(JsonUtil.GetIntValue(f, c + "refId", 0)) as Actor)
EndFunction

String Function KindName(Int aiKind, Bool abAdopted) Global
    ; 0 is a record from before 1.12.1: adoptive when the record is.
    If aiKind == 2 || (aiKind == 0 && abAdopted)
        Return "adoptive"
    EndIf
    Return "birth"
EndFunction

String Function JsonBool(Bool abValue) Global
    If abValue
        Return "true"
    EndIf
    Return "false"
EndFunction

Function RelativeSeen(Int aiRefId, Int aiIdx, String asIs) Global
    { SNKin_RelativeMet. The DLL calls this when a relative of one of the
      player's children - through the child's other parent - is loaded near
      the player; the store says whether it is the first time, ever. }
    Actor who = Game.GetFormEx(aiRefId) as Actor
    String f = StoreFile()
    ; Never news while the record is being built: a first sweep would say the
    ; whole wider family was met at once.
    If JsonUtil.GetIntValue(f, "seeded", 0) != 1
        Return
    EndIf
    If who == None || JsonUtil.GetIntValue(f, "met." + aiRefId, 0) == 1
        Return
    EndIf
    JsonUtil.SetIntValue(f, "met." + aiRefId, 1)
    JsonUtil.Save(f)
    Diag(LOG_INFO(), "Met " + who.GetDisplayName() + ", " + \
        JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "?") + "'s " + asIs + ".")
    Int rid = JsonUtil.GetIntValue(f, "child." + aiIdx + ".refId", 0)
    If rid == -1
        rid = 0
    EndIf
    String json = "{\"relation\":\"" + asIs + "\",\"child\":" + (aiIdx + 1) + \
        ",\"childRefId\":" + SNKin_Native.UnsignedId(rid) + "}"
    SNKin_Native.Signal("SNKin_RelativeMet", json, who)
EndFunction

Function RecordSuccession(Int aiIdx, Actor akGrown) Global
    { Notes that this child now lives in a different reference, and hands the
      pair to whatever can carry the persona across.

      THE LEDGER IS KEPT WHETHER OR NOT ANYTHING CAN USE IT YET. SkyrimNet has
      the machinery - identity_aliases, co-identity memory search, diary
      merging across co-identities - but its declared successions only accept
      refs with a stable plugin+local form id, and every actor either fertility
      mod spawns is a 0xFF runtime reference. A request is open upstream.

      Keeping the ledger now is what makes that request retroactive: if the
      API lands after children have already grown up, this walks its own
      history and declares every past succession then. Nothing is lost by
      waiting, which is the only reason waiting is safe. }
    If aiIdx < 0 || akGrown == None
        Return
    EndIf
    String was = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".uuid", "")
    Int wasRef = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0)
    If wasRef != 0
        JsonUtil.IntListAdd(StoreFile(), "child." + aiIdx + ".priorRefs", wasRef, True)
    EndIf
    If was != ""
        JsonUtil.StringListAdd(StoreFile(), "child." + aiIdx + ".priorUuids", was, True)
    EndIf
    ; The new reference becomes the current one, and its UUID is captured fresh.
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".refId", akGrown.GetFormID())
    JsonUtil.SetStringValue(StoreFile(), "child." + aiIdx + ".uuid", "")
    JsonUtil.Save(StoreFile())
    CaptureUuid(aiIdx, akGrown)
    BindChildRef(akGrown, aiIdx)
    MarkChildActor(akGrown, aiIdx)

    String now = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".uuid", "")
    CarryIdentity(aiIdx, was, now)

    ; ANNOUNCED, so a consumer can greet a grown child correctly rather than
    ; noticing on its own next pass.
    ;
    ; HONEST ABOUT WHEN IT FIRES: at the moment KINSHIP notices, not at the
    ; moment the transition happened. Where this mod runs the childhood those
    ; are the same instant; where Beeing Female does, nothing announces the
    ; change and we find it on a later sweep. Late, never wrong - and a
    ; consumer keyed to the record id has lost nothing by the delay.
    Int h = ModEvent.Create("SNKin_ChildGrewUp")
    If h
        ModEvent.PushForm(h, akGrown)
        ModEvent.PushInt(h, aiIdx + 1)
        ModEvent.Send(h)
    EndIf
    ; THE SAME, FOR DLLS TOO (1.13). SNKin_ChildGrewUp above is a Papyrus-only
    ; event and stays as it is for the scripts that listen to it.
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".grewUpSent", 1)
    SignalChild("SNKin_GrewUp", aiIdx, ",\"wasRefId\":" + SNKin_Native.UnsignedId(wasRef), akGrown)
EndFunction

Event OnBfLabor(Form akMother, Int aiChildCount, Form akFather0, Form akFather1, Form akFather2)
    { Beeing Female delivering. Signature per docs/authors/modevents.md:
      Mother, ChildCount, Father0..2.

      THE EVENT IS A GROUPING SIGNAL, NOT THE RECORD. Beeing Female emits this
      BEFORE it spawns the child actors, and it stamps each spawned child with
      its own FW.Child.Mother / FW.Child.Father / FW.Child.Name - so the actor
      is the authority on its own parentage and we do not have to thread it
      through from here. What only this moment can tell us is which children
      belong to ONE pregnancy.

      Father0..2 IS A TRUNCATED PREVIEW. The authoritative list is
      FW.ChildFather on the mother, one entry per child matching FW.NumChilds -
      Beeing Female models different fathers within a single birth. We do not
      need it here for the reason above, but nothing downstream should ever
      treat three as the maximum. }
    If !IsEnabled()
        Return
    EndIf
    Actor mum = akMother as Actor
    If mum == None
        Return
    EndIf
    Int n = aiChildCount
    If n < 1
        n = 1
    EndIf
    Int grp = NextBirthGroup()
    JsonUtil.SetIntValue(StoreFile(), "bfPending." + mum.GetFormID() + ".group", grp)
    JsonUtil.SetIntValue(StoreFile(), "bfPending." + mum.GetFormID() + ".count", n)
    JsonUtil.SetFloatValue(StoreFile(), "bfPending." + mum.GetFormID() + ".at", \
        Utility.GetCurrentGameTime())
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "Beeing Female: " + mum.GetDisplayName() + " delivering " + n + \
        " child(ren), birth group " + grp + ".")
EndEvent

Function NoteBfChildren() Global
    { Picks up Beeing Female's spawned children and records the player's.

      Walks FW.Babys, the global FormList of live child actors that Beeing
      Female documents for exactly this purpose. Cheap enough for the sweep:
      the list holds live children only, and every entry is skipped in one
      lookup once it has been recorded. }
    If !HasBfng()
        Return
    EndIf
    Int n = StorageUtil.FormListCount(None, "FW.Babys")
    If n <= 0
        Return
    EndIf
    Actor player = Game.GetPlayer()
    Int i = 0
    While i < n
        Actor kid = StorageUtil.FormListGet(None, "FW.Babys", i) as Actor
        If kid != None && JsonUtil.GetIntValue(StoreFile(), \
                "ref." + kid.GetFormID() + ".child", -1) < 0
            Actor mum = StorageUtil.GetFormValue(kid, "FW.Child.Mother", None) as Actor
            Actor dad = StorageUtil.GetFormValue(kid, "FW.Child.Father", None) as Actor
            ; MOD SCOPE. Beeing Female tracks every woman in Skyrim; this mod is
            ; about the player's family. A child of two NPCs is somebody else's
            ; business and recording it would bloat the roster with people the
            ; player will never be told about.
            If mum == player || dad == player
                RecordBfChild(kid, mum, dad)
            EndIf
        EndIf
        i += 1
    EndWhile
EndFunction

Function RecordBfChild(Actor akKid, Actor akMother, Actor akFather) Global
    { One Beeing Female child, with both parents already known.

      A SEPARATE PATH FROM RecordChild ON PURPOSE. That one exists to RECOVER a
      mother Fertility Mode never stored - the awaiting watch list, the tie
      shortlists, the candidate ladder. None of that applies here, because
      Beeing Female hands us both parents outright. Routing this through the
      recovery machinery would mean running an elaborate guess over an answer
      we already have, and risking it overriding the truth. }
    If akKid == None
        Return
    EndIf
    String nm = akKid.GetDisplayName()
    If nm == ""
        Return
    EndIf

    Int grp = 0
    If akMother != None
        Float at = JsonUtil.GetFloatValue(StoreFile(), \
            "bfPending." + akMother.GetFormID() + ".at", 0.0)
        ; A WINDOW, because the labour event fires before the spawn and the
        ; sweep arrives later still. Two game days is far wider than that gap
        ; and far narrower than any plausible next pregnancy - Beeing Female
        ; will not deliver the same mother twice inside it.
        If at > 0.0 && (Utility.GetCurrentGameTime() - at) < 2.0
            grp = JsonUtil.GetIntValue(StoreFile(), \
                "bfPending." + akMother.GetFormID() + ".group", 0)
        EndIf
    EndIf

    JsonUtil.StringListAdd(StoreFile(), "roster", nm, False)
    Int idx = JsonUtil.StringListFind(StoreFile(), "roster", nm)
    If idx < 0
        Diag(LOG_ERROR(), "RecordBfChild: '" + nm + "' would not stay on the roster.")
        Return
    EndIf

    String mumName = ""
    Int mumId = 0
    If akMother != None
        mumName = akMother.GetDisplayName()
        mumId = akMother.GetFormID()
        RememberPerson(akMother)
    EndIf
    String dadName = ""
    Int dadId = 0
    If akFather != None
        dadName = akFather.GetDisplayName()
        dadId = akFather.GetFormID()
        RememberPerson(akFather)
    EndIf
    ; Same rule as the Fertility Mode path: a parent can never be both.
    If dadId != 0 && dadId == mumId
        dadName = ""
        dadId = 0
    EndIf

    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".name", nm)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".mother", mumName)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".father", dadName)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".motherId", mumId)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".fatherId", dadId)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".gender", GenderWord(akKid))
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".source", SRC_BFNG())
    ; THE BARE GIVEN NAME, kept alongside the display name. Beeing Female sets
    ; the display name to childName + a family name, and carries only the bare
    ; childName in FW.Child.Name onto the grown adult - so this is the half that
    ; survives growing up and the half DetectBfGrowUp matches on.
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".bfName", \
        StorageUtil.GetStringValue(akKid, "FW.Child.Name", ""))
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".birthGroup", grp)
    ; BEEING FEMALE'S OWN DATE OF BIRTH, not ours. It records FW.Child.DOB at
    ; the actual birth; our own stamp would be whenever the sweep first noticed,
    ; which is the very error that makes seeded children compute as newborns.
    Float dob = StorageUtil.GetFloatValue(akKid, "FW.Child.DOB", 0.0)
    If dob <= 0.0
        dob = Utility.GetCurrentGameTime()
    EndIf
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".born", dob)
    If mumId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(mumId), idx, False)
    EndIf
    If dadId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(dadId), idx, False)
    EndIf
    JsonUtil.Save(StoreFile())

    BindChildRef(akKid, idx)
    MarkChildActor(akKid, idx)
    CaptureUuid(idx, akKid)
    RefreshParentCount(mumId)
    RefreshParentCount(dadId)
    RefreshChildTotal()

    Diag(LOG_INFO(), "Beeing Female child recorded: " + nm + " - mother " + \
        mumName + ", father " + dadName + ", birth group " + grp + ".")
    ; A birth only when its labour was seen in play. A child with no labour
    ; behind it was already in the world when this save first ran Kinship.
    If grp != 0
        SignalBirth(idx)
    EndIf
EndFunction

Function DetectBfGrowUp() Global
    { Notices a Beeing Female child who has become an adult.

      NOTHING ANNOUNCES THIS. FWSystem.GrowChildToAdult spawns the adult,
      copies the identity keys onto it, then calls child.Delete() in the same
      function - and emits no mod event. So the only way to see it is to find
      the adult afterwards, carrying the child's identity.

      Which is precisely why CaptureUuid runs at record time rather than here:
      by the time this notices, the child reference no longer exists and its
      SkyrimNet UUID could never be read again.

      MATCHED ON THE BARE NAME PLUS THE MOTHER. Beeing Female's display name is
      childName + a family name, so siblings and cousins can share it; the
      mother disambiguates. Deliberately NOT matched on display name alone -
      the same rule that stops the roster repair merging two people who happen
      to be called Kayla. }
    If !HasBfng()
        Return
    EndIf

    ; CHEAP FIRST PASS. Almost always finds nothing, and when it does the
    ; expensive scan below is the only way to resolve it. One GetFormEx per
    ; Beeing Female child beats walking FW.Babys on every sweep forever.
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Bool anyLost = False
    Int i = 0
    While i < n && !anyLost
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".source", 0) == SRC_BFNG()
            Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".refId", 0)
            ; -1 is a grown child whose body was removed after they died, not
            ; one Beeing Female has moved.
            If rid != 0 && rid != -1 && Game.GetFormEx(rid) == None
                anyLost = True
            EndIf
        EndIf
        i += 1
    EndWhile
    If !anyLost
        Return
    EndIf

    Int babies = StorageUtil.FormListCount(None, "FW.Babys")
    i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".source", 0) == SRC_BFNG()
            Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".refId", 0)
            If rid != 0 && rid != -1 && Game.GetFormEx(rid) == None
                String want = JsonUtil.GetStringValue(StoreFile(), "child." + i + ".bfName", "")
                Int wantMum = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0)
                Int b = 0
                Bool done = False
                While b < babies && !done
                    Actor cand = StorageUtil.FormListGet(None, "FW.Babys", b) as Actor
                    If cand != None && StorageUtil.GetIntValue(cand, "FW.Child.GrownUp", 0) == 1
                        Actor cm = StorageUtil.GetFormValue(cand, "FW.Child.Mother", None) as Actor
                        Int cmId = 0
                        If cm != None
                            cmId = cm.GetFormID()
                        EndIf
                        String cn = StorageUtil.GetStringValue(cand, "FW.Child.Name", "")
                        If want != "" && cn == want && cmId == wantMum
                            Diag(LOG_INFO(), JsonUtil.GetStringValue(StoreFile(), \
                                "child." + i + ".name", "?") + " has grown up (Beeing Female).")
                            RecordSuccession(i, cand)
                            done = True
                        EndIf
                    EndIf
                    b += 1
                EndWhile
            EndIf
        EndIf
        i += 1
    EndWhile
EndFunction

; ---------------------------------------------------------------------------
; OWNING A FERTILITY MODE BIRTH
;
; Fertility Mode registers a child when it MATURES, not when it is born -
; PlayerChildAdd is called from inside CheckBabyGrowth's day-ten spawn branch.
; Everything this mod knew about a child therefore arrived ten days late, from
; the very event that taking the baby item is meant to prevent. That circularity
; is why kinStageConfiscate did nothing at all until now.
;
; So when the item is taken, the birth has to be recorded from the LABOUR event
; instead, and this mod takes over what Fertility Mode would have decided:
; gender, name, and when a body appears.
;
; STRICTLY OPT-IN, AND OFF BY DEFAULT. With kinStageConfiscate off, none of this
; runs and the original day-ten path is untouched - which matters because that
; path is the one with play-verified behaviour behind it.
; ---------------------------------------------------------------------------

Bool Function OwnsFmrBirth() Global
    { True when this mod, not Fertility Mode, is running the childhood. }
    Return HasFmr() && StagesEnabled() && ConfiscateEnabled()
EndFunction

Int Function RaceRowFor(_JSW_BB_Storage akStore, Actor akWho) Global
    { One actor's row in Fertility Mode's parallel race arrays, or -1.

      Vampires live in a second array of the same order, so a hit in either
      yields the same index. }
    If akStore == None || akWho == None
        Return -1
    EndIf
    Race r = akWho.GetRace()
    If r == None
        Return -1
    EndIf
    Race[] normal = akStore.BirthMotherRace
    Int hit = -1
    If normal
        hit = normal.Find(r)
    EndIf
    If hit < 0
        Race[] vamp = akStore.BirthMotherRaceVampire
        If vamp
            hit = vamp.Find(r)
        EndIf
    EndIf
    If hit >= 0
        Return hit
    EndIf
    ; A VAMPIRE RACE IS BUILT ON A MORTAL ONE, so ask what it was built on.
    ;
    ; Fertility Mode carries a vampire array parallel to its mortal one, which
    ; covers the vanilla vampire races - but not a modded one, and Sybille
    ; Stentor is exactly that: her race is in neither array, so her son had no
    ; body until the father's race was consulted.
    ;
    ; The RACE record's armor parent is the honest link. It exists so a vampire
    ; can wear the armour of whatever they were turned from, so essentially
    ; every vampire race points at its base - including modded ones, which is
    ; the case the parallel array cannot cover. Matching "Vampire" in a name
    ; would be the alternative and it would be guesswork.
    ;
    ; Needs the DLL. Without it GetParentRace returns None, this adds nothing,
    ; and the mother-father-player chain still applies.
    Race parent = SNKin_Native.GetParentRace(r)
    If parent != None && parent != r
        If normal
            hit = normal.Find(parent)
        EndIf
        If hit >= 0
            Diag(LOG_DEBUG(), akWho.GetDisplayName() + "'s race is unknown to " + \
                "Fertility Mode, but it is built on one that is not.")
        EndIf
    EndIf
    Return hit
EndFunction

Int Function FmrRaceIndex(_JSW_BB_Storage akStore, Actor akMother, Actor akFather = None) Global
    { The row to build this child's body from - the mother's if Fertility Mode
      knows her race, otherwise the father's, otherwise the player's.

      A CHILD WITH AN UNRECOGNISED MOTHER USED TO GET NOTHING AT ALL. Yannick
      is the case: his mother is Sybille Stentor, whose race is in neither of
      Fertility Mode's arrays, so the lookup returned -1, spawnFailed was set,
      and a child this mod had claimed at labour and named was left permanently
      bodiless. The record was fine; there was simply no base to build from.

      Falling back to the father is not a cosmetic compromise - half the child's
      parentage is his, and Fertility Mode itself keeps a father race array for
      exactly this reason. The player is the last resort because on the ordinary
      playthrough he IS the father, so it is usually the same answer arrived at
      by a longer road.

      NEVER SILENT. Whichever parent supplied the race is logged, because a
      child who does not look like their mother is something a player will
      notice and should be able to explain. }
    Int hit = RaceRowFor(akStore, akMother)
    If hit >= 0
        Return hit
    EndIf
    String who = "?"
    If akMother != None
        who = akMother.GetDisplayName()
    EndIf
    hit = RaceRowFor(akStore, akFather)
    If hit >= 0
        Diag(LOG_WARN(), "Fertility Mode does not recognise " + who + "'s race, " + \
            "so the child's body is built from the father's instead.")
        Return hit
    EndIf
    hit = RaceRowFor(akStore, Game.GetPlayer())
    If hit >= 0
        Diag(LOG_WARN(), "Neither parent's race is one Fertility Mode knows for " + \
            who + "'s child, so the body is built from the player's.")
        Return hit
    EndIf
    Return -1
EndFunction

Function ClaimFmrBirth(Actor akMother, String asFather, Int aiFatherId) Global
    { Records a Fertility Mode birth at the moment it happens.

      THE NAME IS DEFERRED, NOT SKIPPED. A roster entry is keyed by its name,
      so one is needed now; but labour fires wherever the mother is, which may
      be mid-combat or on the far side of Skyrim, and a modal text box there is
      hostile. The record takes a placeholder and raises needsName, and
      PromptPendingNames asks when the player is actually able to answer. }
    If akMother == None
        Return
    EndIf
    ; Before the record exists, so a birth arriving between switching stages on
    ; and the next sweep still postdates the switch.
    NoteStagesSwitch()
    Int grp = NextBirthGroup()
    String placeholder = "(unnamed " + grp + ")"
    JsonUtil.StringListAdd(StoreFile(), "roster", placeholder, False)
    Int idx = JsonUtil.StringListFind(StoreFile(), "roster", placeholder)
    If idx < 0
        Diag(LOG_ERROR(), "ClaimFmrBirth: could not open a roster entry.")
        Return
    EndIf

    ; GENDER IS OURS NOW. Fertility Mode rolled it at spawn time, inside the
    ; branch we are suppressing, so nobody else is going to decide it.
    Int sex = Utility.RandomInt(0, 1)
    String word = "son"
    If sex == 1
        word = "daughter"
    EndIf

    String mumName = akMother.GetDisplayName()
    Int mumId = akMother.GetFormID()
    RememberPerson(akMother)

    ; A FATHER FERTILITY MODE HAS ALREADY FORGOTTEN IS NOT AN UNKNOWN FATHER.
    ;
    ; Thora is the case: Iddra went into labour with Fertility Mode's father
    ; already moved into LastFather, which FatherNameAt could not read at the
    ; time (see its note), so OnLabor passed a blank name and a zero id - while
    ; the name it had captured at conception fifty-five game days earlier sat
    ; unread on Iddra, and the birth was claimed as the player's on the strength
    ; of that very capture. The log said "the player's child" and the record
    ; said nobody's.
    ;
    ; Same ladder RecordChild has always used, in the same order: the name
    ; captured at conception, then the stored text, then the captured reference.
    ; Only then the player - and not for a player giving birth herself, whose
    ; child's father is somebody else entirely. Every caller reaches this only
    ; for a birth already attributed to the player, so that last rung restates
    ; the decision already made rather than guessing.
    If asFather == "" && aiFatherId == 0
        Actor player = Game.GetPlayer()
        asFather = StorageUtil.GetStringValue(akMother, "SNKin_LiveFather", "")
        If asFather == ""
            asFather = StoreGetText(akMother, "father")
        EndIf
        Actor dadRef = StorageUtil.GetFormValue(akMother, "SNKin_LiveFatherRef") as Actor
        If dadRef == akMother
            dadRef = None
        EndIf
        If asFather == "" && dadRef != None
            asFather = dadRef.GetDisplayName()
        EndIf
        If asFather == "" && akMother != player
            asFather = player.GetDisplayName()
        EndIf
        If asFather != ""
            If asFather == player.GetDisplayName()
                aiFatherId = player.GetFormID()
            ElseIf dadRef != None && dadRef.GetDisplayName() == asFather
                aiFatherId = dadRef.GetFormID()
            Else
                aiFatherId = PersonIdByName(asFather)
            EndIf
            Diag(LOG_INFO(), "Fertility Mode no longer held the father of " + mumName + \
                "'s baby at labour; recorded " + asFather + " from what was captured earlier.")
        EndIf
    EndIf

    ; The mother can never also be the father - same rule as both other paths.
    If aiFatherId != 0 && aiFatherId == mumId
        aiFatherId = 0
        asFather = ""
    EndIf

    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".name", placeholder)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".mother", mumName)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".motherId", mumId)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".father", asFather)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".fatherId", aiFatherId)
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".gender", word)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".sex", sex)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".source", SRC_FMR())
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".birthGroup", grp)
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".born", Utility.GetCurrentGameTime())
    ; OWNED means we claimed this birth and are responsible for its body. Every
    ; record that predates this feature lacks the key, which is exactly right:
    ; nothing already on the roster should suddenly grow an actor.
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".owned", 1)
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".needsName", 1)
    If mumId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(mumId), idx, False)
    EndIf
    If aiFatherId != 0
        JsonUtil.IntListAdd(StoreFile(), ParentPath(aiFatherId), idx, False)
    EndIf
    JsonUtil.Save(StoreFile())
    RefreshParentCount(mumId)
    RefreshParentCount(aiFatherId)
    RefreshChildTotal()

    Diag(LOG_WARN(), "Claimed the birth of " + mumName + "'s " + word + \
        " (birth group " + grp + "). This mod is running this childhood; " + \
        "Fertility Mode will not mature the child on its own timer.")

    ; THE TOAST WAITS OUT A SCENE, it is not cancelled by one. A birth notice
    ; arriving mid-scene was reported as alarming rather than informative - the
    ; player could not tell whether it had disrupted anything. Held as a flag on
    ; the record and shown by PromptPendingNames, which already waits for the
    ; same conditions, so the news and the question arrive together.
    If SceneActive()
        JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".birthToast", 1)
        JsonUtil.Save(StoreFile())
    ElseIf Notify()
        Debug.Notification("[Kinship] " + mumName + " has given birth")
    EndIf

    ; ASK NOW IF THE PLAYER IS FREE, rather than waiting for the next sweep.
    ;
    ; The sweep is up to kinPollHours behind, and worse, the delay is invisible:
    ; a claim landing after Sweep had already passed PromptPendingNames left a
    ; record in the panel with a placeholder name and half its fields for a full
    ; game hour. That was reported as a bug twice, and it was not one - the
    ; queue was working exactly as designed and looked broken both times.
    ;
    ; EVERY GUARD STILL APPLIES. This runs on the labour event, wherever the
    ; mother happens to be, so PromptPendingNames' own checks - menu, combat,
    ; OStim scene, and the naming lock - are what make calling it from here
    ; safe. When any of them refuses, the sweep picks the child up later exactly
    ; as it did before.
    PromptPendingNames()
    ; A birth taken over on install (AdoptInFlightBirths) is not news.
    If StorageUtil.GetIntValue(None, "SNKin_QuietBirths", 0) != 1
        SignalBirth(idx)
    EndIf
EndFunction

Int Function OwnedBirthFor(Int aiMotherId) Global
    { The claimed child THIS mother is currently carrying for us, or -1.

      KEYED ON THE MOTHER, not merely on time. An earlier version asked only
      whether any claimed birth was pending, which is a different question with
      the same answer most of the time - and the wrong answer exactly when it
      matters. A player with one claimed birth in flight and one older Fertility
      Mode baby maturing would have had the legitimate child silently dropped,
      because some claim was pending and nothing checked whose.

      The window is FMR's own BabyDuration plus slack, read live rather than
      assumed: three days and thirty are both configurable and only FMR knows
      which is set. }
    If aiMotherId == 0
        Return -1
    EndIf
    Float window = BabyDurationDays()
    If window <= 0.0
        window = 14.0
    EndIf
    window += 2.0
    Float now = Utility.GetCurrentGameTime()
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".owned", 0) == 1 \
                && JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0) == aiMotherId
            Float born = JsonUtil.GetFloatValue(StoreFile(), "child." + i + ".born", 0.0)
            If born > 0.0 && (now - born) >= 0.0 && (now - born) <= window
                Return i
            EndIf
        EndIf
        i += 1
    EndWhile
    Return -1
EndFunction

Function AdoptInFlightBirths()
    { Claims babies that were already on the way when the feature was switched
      on.

      THE CASE THIS EXISTS FOR: a mother who delivered before confiscation was
      enabled is carrying a baby item right now. Her labour event fired when
      nothing was listening for it, so there is no claimed record; and with no
      record, nothing ever visits her to take the item. Left alone she would
      quietly complete under Fertility Mode's rules ten days later - which is
      not what turning the setting on says it does.

      So the in-flight window is swept once and those births are claimed
      retroactively. THE FATHER IS STILL READABLE at this point and will not be
      later: CheckBabyGrowth does not clear LastFather until it creates the
      child record, which is the very thing being pre-empted.

      Also makes the duplicate guard nearly unreachable, since after this pass
      every baby in flight is one we own. }
    If !OwnsFmrBirth()
        Return
    EndIf
    _JSW_BB_Storage store = ResolveStorage()
    If store == None
        Return
    EndIf
    Float[] added = store.BabyAdded
    Form[] tracked = store.TrackedActors
    If !added || !tracked
        Return
    EndIf
    Float window = BabyDurationDays()
    If window <= 0.0
        window = 14.0
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Int i = 0
    While i < tracked.Length
        Actor mum = tracked[i] as Actor
        If mum != None && i < added.Length && added[i] > 0.0
            Float age = now - added[i]
            ; Inside the window only. Past it Fertility Mode has either already
            ; matured the child or is about to on its own next poll, and racing
            ; that is how one child ends up recorded twice.
            If age >= 0.0 && age < window && OwnedBirthFor(mum.GetFormID()) < 0 \
                    && StorageUtil.GetIntValue(mum, "SNKin_ByPlayer", 0) == 1
                String dadName = FatherNameAt(i)
                Int dadId = 0
                Actor player = Game.GetPlayer()
                If dadName == player.GetDisplayName()
                    dadId = player.GetFormID()
                ElseIf dadName != ""
                    dadId = PersonIdByName(dadName)
                EndIf
                ; THE FLAG ABOVE ALREADY SETTLED THIS. Reaching here at all
                ; required SNKin_ByPlayer, which is only ever set for a birth
                ; the player fathered - so if Fertility Mode's father arrays
                ; have gone empty in the days since, the answer is still known.
                ;
                ; Not hypothetical: both mothers adopted on the live save came
                ; through with no father at all, because FatherNameAt returned
                ; nothing - most likely the LastFather read that could not work
                ; until 1.9.6 (see FatherNameAt), though a father Fertility Mode
                ; really has cleared lands here too. Two of the player's children were recorded
                ; fatherless with the answer sitting in a flag we had checked
                ; one line earlier.
                ;
                ; Guarded on the mother NOT being the player, because on a
                ; female playthrough the player is the one giving birth and the
                ; father is somebody else entirely.
                If dadId == 0 && mum != player
                    dadId = player.GetFormID()
                    dadName = player.GetDisplayName()
                    Diag(LOG_INFO(), "Fertility Mode no longer remembers the father for " + \
                        mum.GetDisplayName() + "; recording the player, who is who the " + \
                        "delivery was flagged to in the first place.")
                EndIf
                Diag(LOG_WARN(), "Adopting a birth already in progress: " + \
                    mum.GetDisplayName() + " has carried a baby for " + age + \
                    " days. This mod is taking over that childhood.")
                StorageUtil.SetIntValue(None, "SNKin_QuietBirths", 1)
                ClaimFmrBirth(mum, dadName, dadId)
                StorageUtil.UnsetIntValue(None, "SNKin_QuietBirths")
            EndIf
        EndIf
        i += 1
    EndWhile
EndFunction

Bool Function RenameChildStatic(String asOldName, String asNewName) Global
    { Renames a child from the panel.

      THE ONE FIELD THAT HAD NO EDITOR. Mother, father and stage were all
      correctable and the name was not - so a child the naming prompt missed
      was stuck as "(unnamed 11)" with nowhere to fix it. That is exactly the
      record most in need of an edit.

      REFUSES A DUPLICATE rather than taking it. The roster is keyed by name:
      a second Maya would be unfindable by ChildIndex, and every later lookup
      would silently resolve to the first one. }
    If asNewName == "" || asOldName == asNewName
        Return False
    EndIf
    Int idx = ChildIndex(asOldName)
    If idx < 0
        Diag(LOG_ERROR(), "Rename: no child named '" + asOldName + "'.")
        Return False
    EndIf
    If JsonUtil.StringListFind(StoreFile(), "roster", asNewName) >= 0
        Diag(LOG_WARN(), "Rename refused: there is already a " + asNewName + \
            " on the family roster.")
        Return False
    EndIf
    RenameChildRecord(idx, asNewName)
    Diag(LOG_INFO(), "Renamed " + asOldName + " to " + asNewName + ".")
    Return True
EndFunction

Bool Function SetChildStageStatic(String asChildName, Int aiStage) Global
    { Corrects a child's life stage by hand. The panel's write path.

      A GLOBAL TWIN for the same reason ClearParentStatic is one:
      DispatchStaticCall cannot reach an instance method, and resolving the
      quest from the DLL would mean hardcoding our own plugin filename.

      PLANTS RATHER THAN SETS, which is the whole correctness of it. Writing
      child.N.stage alone would last exactly until the next sweep, when the
      clock recomputed the old value from the birth stamp and overwrote it.
      PlantStage moves the FLOOR as well, so the arithmetic and the correction
      agree from now on and the child ages onward from where it was put rather
      than being frozen there. }
    If aiStage < 0 || aiStage > STAGE_ADULT()
        Return False
    EndIf
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SetChildStage: no child named '" + asChildName + "'.")
        Return False
    EndIf
    PlantStage(idx, aiStage)
    ; A HUMAN DECISION OUTRANKS AN INFERENCE, permanently.
    ;
    ; Without this the correction did not stick for any child who was not
    ; beside the player: the body could not answer, so the next refresh fell
    ; through to SNKin_Bound, read "summoned adult", and planted them back at
    ; adult in the same instant the panel wrote the change. Ten edits, five of
    ; which silently undid themselves depending on which cell the child was in.
    ;
    ; The BODY may still override this - it is direct evidence, and a visibly
    ; grown actor is grown whatever the record says. Only proxies defer.
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".manualStage", 1)
    ; The stamp the clock ages from has to move too, or the child is instantly
    ; as old as its record claims and jumps straight back out of the stage it
    ; was just put in.
    JsonUtil.SetFloatValue(StoreFile(), "child." + idx + ".stageBase", \
        Utility.GetCurrentGameTime())
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), asChildName + " set to " + StageName(aiStage) + " by hand.")

    ; Republish immediately where there is an actor, so the correction is
    ; visible in the next bio rather than after the next sweep.
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".refId", 0)
    If rid != 0
        Actor a = Game.GetFormEx(rid) as Actor
        If a != None
            RefreshChildStage(idx, a)
        EndIf
    EndIf
    Return True
EndFunction

Function RenameChildRecord(Int aiIdx, String asNewName) Global
    { Renames a record, roster key included.

      The roster is the index, so both halves must move together or the entry
      becomes unfindable by name - which is how a child stops being resolvable
      to its own bio. }
    If aiIdx < 0 || asNewName == ""
        Return
    EndIf
    JsonUtil.StringListSet(StoreFile(), "roster", aiIdx, asNewName)
    JsonUtil.SetStringValue(StoreFile(), "child." + aiIdx + ".name", asNewName)
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".needsName", 0)
    JsonUtil.Save(StoreFile())
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0)
    If rid != 0
        Actor a = Game.GetFormEx(rid) as Actor
        If a != None
            ; true = force. The base is shared between children of one
            ; archetype, so SetName would rename every sibling using it.
            a.SetDisplayName(asNewName, True)
        EndIf
    EndIf
EndFunction

String Function NamesFile() Global
    { Our own name pools. NOT Fertility Mode's file.

      FMR keeps its list at StorageUtilData/FertilityModeNames.json and reads it
      through JContainers, as two flat arrays - "Male" and "Female" - with a
      comment in its own source noting it dropped race-specific keys for
      simplicity. Two reasons not to read it directly: it would add JContainers
      as a dependency this mod does not otherwise need, and its top-level arrays
      are not in PapyrusUtil's typed-bucket layout, so JsonUtil cannot see them.

      So the pools are ours, seeded FROM FMR's 301 names as the fallback and
      extended with the race-specific lists it does not have. Anyone can add
      more by editing the file; nothing here is compiled in.

      NO LEADING "../". JsonUtil resolves every path against the
      StorageUtilData folder, which is where this file ships and where
      StoreFile() already points without a prefix. This read "../SNKin_Names"
      from 1.5.0 until the first birth that actually used it: that resolves one
      directory up, finds nothing, and every pool comes back empty - which the
      caller
      correctly treats as "offer a text field instead". The feature looked
      switched off for two months because its failure mode is the behaviour of
      being switched off. }
    Return "SNKin_Names"
EndFunction

String Function RaceKey(Actor akWho) Global
    { A race name folded into a lookup key: "Dark Elf" -> "darkelf".

      Returns "" when there is nothing to fold, and the caller then falls back
      to the flat pool - which is the same behaviour as a race that simply has
      no list of its own. }
    If akWho == None
        Return ""
    EndIf
    Race r = akWho.GetRace()
    If r == None
        Return ""
    EndIf
    String n = r.GetName()
    If n == ""
        Return ""
    EndIf
    ; Lowercase and drop spaces. StringUtil has no replace, so this walks the
    ; string once - it runs at most once per naming prompt, not per frame.
    String out = ""
    Int i = 0
    While i < StringUtil.GetLength(n)
        String c = StringUtil.GetNthChar(n, i)
        If c != " " && c != "-"
            out += c
        EndIf
        i += 1
    EndWhile
    Return ToLower(out)
EndFunction

String Function TitleCase(String asText) Global
    { Capitalises the first letter of each word. "proudspire manor" becomes
      "Proudspire Manor".

      NOT a general-purpose title caser - it does not know that "of" and "the"
      stay lowercase in "Temple of Kynareth". That is deliberate: this exists
      only to hand a second candidate to a lookup that has already failed once,
      so a slightly wrong capitalisation costs nothing and a missing one costs
      a child their home. }
    String upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    String lower = "abcdefghijklmnopqrstuvwxyz"
    String out = ""
    Bool atStart = True
    Int i = 0
    While i < StringUtil.GetLength(asText)
        String c = StringUtil.GetNthChar(asText, i)
        If atStart
            Int at = StringUtil.Find(lower, c)
            If at >= 0
                c = StringUtil.GetNthChar(upper, at)
            EndIf
        EndIf
        atStart = (c == " ")
        out += c
        i += 1
    EndWhile
    Return out
EndFunction

String Function ToLower(String asText) Global
    { Papyrus has no case conversion. Walks the string against a pair of
      alphabets, which is ugly and completely adequate for a race name. }
    String upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    String lower = "abcdefghijklmnopqrstuvwxyz"
    String out = ""
    Int i = 0
    While i < StringUtil.GetLength(asText)
        String c = StringUtil.GetNthChar(asText, i)
        Int at = StringUtil.Find(upper, c)
        If at >= 0
            out += StringUtil.GetNthChar(lower, at)
        Else
            out += c
        EndIf
        i += 1
    EndWhile
    Return out
EndFunction

String Function PoolScratch() Global
    { Where the assembled name list is built.

      A SEPARATE FILE, AND NEVER SAVED. JsonUtil keeps a document in memory and
      writes it only on Save(), which nothing here calls for this one - so the
      scratch never reaches disk. Kept out of the parentage store anyway, so
      that a stray Save somewhere else could not drop three hundred names into
      the file the roster lives in. }
    Return "SNKin_NamePool"
EndFunction

Int Function AddPoolInto(String asKey) Global
    { Copies one of the names file's lists into the scratch, skipping names the
      family already uses. Returns the scratch's size afterwards.

      allowDuplicate = False IS THE DEDUPE. JsonUtil refuses a repeat, so the
      eleven names that genuinely appear in both a race list and the general
      pool land once, in whichever position they reached first - which is what
      makes the priority ordering hold. }
    Int n = JsonUtil.StringListCount(NamesFile(), asKey)
    Int i = 0
    While i < n
        String nm = JsonUtil.StringListGet(NamesFile(), asKey, i)
        If nm != "" && JsonUtil.StringListFind(StoreFile(), "roster", nm) < 0
            JsonUtil.StringListAdd(PoolScratch(), "pool", nm, False)
        EndIf
        i += 1
    EndWhile
    Return JsonUtil.StringListCount(PoolScratch(), "pool")
EndFunction

Int Function BuildNamePool(String asMotherRace, String asFatherRace, Int aiSex) Global
    { EVERY name, with the parents' races at the top.

      RETURNS A COUNT AND FILLS THE SCRATCH, rather than returning the array.
      That shape exists because of a Papyrus rule this code broke twice:

          PAPYRUS HAS NO None ARRAY.

      `Return None` from a String[] function, and `If someArray == None`, both
      raise "Cannot cast from None to String[]" at RUNTIME and leave a value
      that is not an array. It compiles silently - the compiler accepts both -
      and the only trace is Papyrus.0.log, which this mod does not read. The
      1.7.2 pool used None as "no list here" and every downstream merge then
      operated on garbage; 305 names arrived as nothing. The 1.7.3 guards
      tested `== None`, which is the same error, so they could never have
      helped.

      So no array is ever built, compared or returned here. JsonUtil assembles
      the list in its own document and the caller asks for the array only once
      it knows the count is above zero - at which point the array is real.

      THE RACE LISTS FILTERED THE MENU AND THAT WAS WRONG. Offering only
      "woodelf.female" meant sixteen choices out of three hundred and five, and
      no way from inside the game to reach the rest - the player's child, the
      player's decision, and a list that had already made it for them. A race
      is a sensible DEFAULT to put first; it is not a rule about what a parent
      may call their own child.

      THE RACE LISTS FILTERED THE MENU AND THAT WAS WRONG. Offering only
      "woodelf.female" meant sixteen choices out of three hundred and five, and
      no way from inside the game to reach the rest - the player's child, the
      player's decision, and a list that had already made it for them. A race
      is a sensible DEFAULT to put first; it is not a rule about what a parent
      may call their own child.

      ORDER, NOT EXCLUSION: the mother's race, then the father's when it
      differs, then the general pool, then every other race list. The first
      sixteen entries are the ones most likely to be wanted and the remaining
      two hundred and ninety are a scroll away.

      DEDUPED, BECAUSE THE POOLS GENUINELY OVERLAP - measured, not assumed:
      eleven names appear in both a race list and the general pool (Servius,
      Tiberius, Frida, Junia and the rest). A list that repeats itself looks
      broken.

      NAMES ALREADY IN THE FAMILY NEVER ENTER. The roster is keyed by name, so
      a repeat cannot be stored - and the picker used to discover that only
      after the player had chosen, returning "" at a point where the caller
      could not tell a duplicate pick from a declined box. The player got
      "Haelga's son" for answering the question.

      The tail keeps FILE ORDER rather than being alphabetised. Someone
      scrolling this is browsing for a name they like, not looking up one they
      already know, and the file groups names by culture - which is the more
      useful grouping for browsing. Alphabetising would shuffle Nord, Imperial
      and Breton names into each other for no gain. }
    String sex = "male"
    If aiSex == 1
        sex = "female"
    EndIf

    JsonUtil.StringListClear(PoolScratch(), "pool")

    Int size = AddPoolInto(asMotherRace + "." + sex)
    Diag(LOG_DEBUG(), "NamePool: '" + asMotherRace + "." + sex + "' -> " + size)
    If asFatherRace != "" && asFatherRace != asMotherRace
        size = AddPoolInto(asFatherRace + "." + sex)
        Diag(LOG_DEBUG(), "NamePool: +'" + asFatherRace + "." + sex + "' -> " + size)
    EndIf
    ; How many names came from the parents' own races: the naming box draws
    ; its suggestions from these first.
    JsonUtil.SetIntValue(PoolScratch(), "featured", size)
    size = AddPoolInto(sex)
    Diag(LOG_DEBUG(), "NamePool: +'" + sex + "' -> " + size)

    ; EVERY remaining race list, so nothing in the file is unreachable. A list
    ; added by a player - the file is explicitly theirs to extend - shows up
    ; here without this function having to learn its name, as long as it is
    ; keyed "<race>.<sex>" like the shipped ones.
    String[] races = RaceKeys()
    Int i = 0
    While i < races.Length
        If races[i] != asMotherRace && races[i] != asFatherRace
            size = AddPoolInto(races[i] + "." + sex)
        EndIf
        i += 1
    EndWhile
    Diag(LOG_DEBUG(), "NamePool: +every other race -> " + size)

    If size <= 0
        ; SAID OUT LOUD, because the fallback is invisible. An empty pool sends
        ; the caller to a text field, which is correct and is also exactly what
        ; the player sees when the setting is off - so nothing in the game
        ; separates "no names file" from "you did not ask for a list". The log
        ; line is the only place that distinction can live.
        Diag(LOG_WARN(), "No name pool in " + NamesFile() + " for '" + sex + \
            "' or any race list - asking for a typed name instead. The file " + \
            "belongs in StorageUtilData.")
    EndIf
    Return size
EndFunction

String[] Function NamePoolArray() Global
    { The assembled list. ONLY call this when BuildNamePool returned above zero
      - on an empty list JsonUtil has no array to hand back, and "no array" is
      the exact thing Papyrus cannot represent. }
    Return JsonUtil.StringListToArray(PoolScratch(), "pool")
EndFunction

String[] Function RaceKeys() Global
    { The race keys the names file ships lists for.

      A LITERAL LIST, and deliberately so: JsonUtil can count and read a list
      it is handed a key for, but it cannot enumerate the keys in a file. The
      alternative is a "races" index list inside the JSON, which is one more
      thing that can disagree with the lists it names. Ten entries that change
      about once never is the cheaper wrong-thing-to-maintain. }
    String[] out = new String[10]
    out[0] = "nord"
    out[1] = "imperial"
    out[2] = "redguard"
    out[3] = "breton"
    out[4] = "darkelf"
    out[5] = "highelf"
    out[6] = "woodelf"
    out[7] = "orc"
    out[8] = "argonian"
    out[9] = "khajiit"
    Return out
EndFunction

Int Function NamePoolFeatured() Global
    { How many names at the top of the last BuildNamePool came from the
      parents' races. }
    Return JsonUtil.GetIntValue(PoolScratch(), "featured", 0)
EndFunction

Bool Function NameFromList() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinNameFromList", False)
EndFunction

Bool Function HasOStim() Global
    { OStim present, in either plugin form. OStim NG ships OStim.esp
      ESL-FLAGGED, so GetModByName alone does not find it - measured on this
      install, where the header carries 0x200. The same both-forms check
      HasSeverActions uses, for the same reason. }
    Return Game.GetModByName("OStim.esp") != 255 || \
           Game.GetLightModByName("OStim.esp") != 255
EndFunction

Bool Function SceneActive() Global
    { True while OStim is running any scene.

      OThread.GetThreadCount() rather than a per-actor check: the question is
      "is the player watching something they should not be interrupted during",
      and that is true of a scene the player is merely near as much as one they
      are in. Its own documentation says the count includes the player thread.

      SOFT, LIKE EVERY OTHER OUTSIDE DEPENDENCY HERE. The plugin check runs
      first and returns before OThread is named at all, so on an install with
      no OStim this function never reaches a script that is not there. }
    If !HasOStim()
        Return False
    EndIf
    Return OThread.GetThreadCount() > 0
EndFunction

Bool Function CanAskNow() Global
    { Whether the player is in a position to answer a modal box.

      THREE WAYS TO BE BUSY, and the third was reported from a live session:
      a birth toast arrived mid-scene and the player could not tell whether it
      had disrupted anything. It had not - but a naming box there would have,
      and either way the interruption is the problem. }
    Return !Utility.IsInMenuMode() && !Game.GetPlayer().IsInCombat() && !SceneActive()
EndFunction

Bool Function TakeNameLock() Global
    { One naming prompt at a time, across every caller.

      NEEDED THE MOMENT THE CLAIM STARTED PROMPTING. PromptPendingNames used to
      run only from Sweep, which already holds SNKin_SweepLock, so the sweep
      lock was the naming lock by accident. ClaimFmrBirth calls it from the
      LABOUR EVENT, which takes no such lock - so a birth landing while a sweep
      was inside the prompt could put two modal boxes on screen at once, and
      UILIB does not survive that.

      TEN MINUTES of staleness escape, not the thirty seconds the sweep lock
      uses. A held naming lock usually means a box is open and the player has
      not answered yet, which is not a fault and may legitimately last a while;
      thirty seconds would let a second box through on any thoughtful pause.
      Papyrus has no try/finally, so the escape is the only thing that recovers
      a holder that died mid-prompt - it just has to be longer than a person
      takes to pick a name. }
    Float now = Utility.GetCurrentRealTime()
    Float held = StorageUtil.GetFloatValue(None, "SNKin_NameLock", 0.0)
    ; held > now means the value came from a previous session: real time counts
    ; from launch and resets, the same trap the sweep lock documents.
    If held > 0.0 && held <= now && (now - held) < 600.0
        Return False
    EndIf
    StorageUtil.SetFloatValue(None, "SNKin_NameLock", now)
    Return True
EndFunction

Function ReleaseNameLock() Global
    StorageUtil.SetFloatValue(None, "SNKin_NameLock", 0.0)
EndFunction

Function PromptPendingNames() Global
    { Asks for a name for every claimed child that is waiting for one.

      ALL OF THEM, ONE AFTER ANOTHER, matching what Fertility Mode does - it
      pops however many boxes it needs and cycles through them. An earlier
      version asked about one child per sweep on the theory that consecutive
      modal boxes were worse than waiting. In practice the wait is worse: two
      mothers adopted in the same sweep left one child named and one sitting as
      "(unnamed 11)" with no visible reason, and before the poll was fixed the
      queue only advanced on a game load.

      CALLED FROM TWO PLACES NOW: the sweep, and the end of ClaimFmrBirth. The
      second exists because the first is up to kinPollHours late - a birth
      claimed just after the sweep passed this point left a half-built record
      visible in the panel for a game hour, which reads as a failure rather
      than as a queue. Hence the lock. }
    If !OwnsFmrBirth()
        Return
    EndIf
    If !CanAskNow()
        Return
    EndIf
    If !TakeNameLock()
        Return
    EndIf
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".needsName", 0) == 1
            String word = JsonUtil.GetStringValue(StoreFile(), "child." + i + ".gender", "child")
            String mum = JsonUtil.GetStringValue(StoreFile(), "child." + i + ".mother", "")
            ; THE BIRTH IS ANNOUNCED HERE WHEN IT COULD NOT BE ANNOUNCED THEN.
            ; ClaimFmrBirth holds the toast back during a scene rather than
            ; dropping it, because a suppressed notification the player never
            ; receives is worse than a late one.
            If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".birthToast", 0) == 1
                If Notify()
                    Debug.Notification("[Kinship] " + mum + " has given birth")
                EndIf
                JsonUtil.SetIntValue(StoreFile(), "child." + i + ".birthToast", 0)
            EndIf
            String given = ""
            ; THE COUNT DECIDES, NOT THE ARRAY. Asking for the array first and
            ; testing it for emptiness is what put a None array into circulation
            ; twice - see BuildNamePool. Nothing reads NamePoolArray() until the
            ; count says there is something in it.
            Int poolN = 0
            ; BOTH PARENTS' RACES, to order the list - it is no longer
            ; filtered by either. Neither actor need be loaded; a race that
            ; cannot be read just means that block does not come first.
            Actor mother = Game.GetFormEx( \
                JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0)) as Actor
            Actor father = Game.GetFormEx( \
                JsonUtil.GetIntValue(StoreFile(), "child." + i + ".fatherId", 0)) as Actor
            ; KINSHIP'S OWN BOX FIRST (1.13), on its Magelight page: typing in
            ; any language, VR, and no dependence on a fertility mod's UI. It
            ; offers both at once - a field to type in, a few suggestions from
            ; the parents' races, and every name in the file to browse - so
            ; kinNameFromList only decides what the fallback box below shows.
            ; It answers later, through ChildNamedStatic, so the lock stays
            ; held and this returns; the answer asks for the next child.
            If SKSE.GetPluginVersion("SkyrimNetKinship") >= 0
                poolN = BuildNamePool(RaceKey(mother), RaceKey(father), ChildSex(i))
                String[] offer = new String[1]
                If poolN > 0
                    offer = NamePoolArray()
                EndIf
                SNKin_Native.SetUiTheme(UiTheme())
                If SNKin_Native.AskChildNameUI(i, word, mum, offer, NamePoolFeatured())
                    Return
                EndIf
            EndIf
            If NameFromList()
                If poolN <= 0
                    poolN = BuildNamePool(RaceKey(mother), RaceKey(father), ChildSex(i))
                EndIf
            Else
                poolN = 0
            EndIf
            If poolN > 0
                given = SNKin_Picker.AskChildNameFromList(word, mum, NamePoolArray())
            Else
                given = SNKin_Picker.AskChildName(word, mum)
            EndIf
            If given != ""
                RenameChildRecord(i, given)
                Diag(LOG_INFO(), "Named " + mum + "'s " + word + " " + given + ".")
            Else
                ; DECLINED IS AN ANSWER, and asking again every sweep would be
                ; harassment. A generated name keeps the record usable and the
                ; panel can still change it.
                RenameChildRecord(i, GeneratedChildName(i, word))
            EndIf
        EndIf
        i += 1
    EndWhile
    ReleaseNameLock()
EndFunction

Function ChildNamedStatic(Int aiIdx, String asName, Int aiOutcome) Global
    { The naming box's answer, from Kinship's Magelight page.

      aiOutcome 1: named asName. 2: the player asked for a generated name, the
      same as declining Fertility Mode's box. 0: the box closed without an
      answer (Escape, a load): the child keeps waiting and is asked again on
      the next sweep, rather than taking a name the player never chose. }
    ReleaseNameLock()
    If aiIdx < 0 || JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".needsName", 0) != 1
        Return
    EndIf
    String word = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".gender", "child")
    String mum = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".mother", "")
    If aiOutcome == 0
        Diag(LOG_INFO(), "The naming box for " + mum + "'s " + word + " closed without a name; asking again later.")
        Return
    EndIf
    If aiOutcome == 1 && asName != ""
        ; The roster is keyed by name, so a repeat would be unfindable.
        If JsonUtil.StringListFind(StoreFile(), "roster", asName) >= 0
            SNKin_Picker.Say("There is already a " + asName + " on the family roster - try another name.")
            PromptPendingNames()
            Return
        EndIf
        RenameChildRecord(aiIdx, asName)
        Diag(LOG_INFO(), "Named " + mum + "'s " + word + " " + asName + ".")
    Else
        RenameChildRecord(aiIdx, GeneratedChildName(aiIdx, word))
    EndIf
    ; The next child waiting, if any.
    PromptPendingNames()
EndFunction

String Function GeneratedChildName(Int aiIdx, String asWord) Global
    { A last-resort name. Deliberately obvious rather than pseudo-Nordic - a
      placeholder that looks like a real name is one nobody notices to fix. }
    String mum = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".mother", "")
    If mum != ""
        Return mum + "'s " + asWord
    EndIf
    Return "Unnamed " + asWord
EndFunction

Int Function ChildSex(Int aiIdx) Global
    { 0 male, 1 female, for indexing Fertility Mode's paired base arrays.

      FALLS BACK TO THE GENDER WORD, because `sex` only exists on records this
      mod created itself. Every child that came through Fertility Mode's own
      registration has "son" or "daughter" and no number, and defaulting those
      to 0 would have made every one of them a boy. }
    Int sex = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".sex", -1)
    If sex >= 0
        Return sex
    EndIf
    If JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".gender", "") == "daughter"
        Return 1
    EndIf
    Return 0
EndFunction

Bool Function HasSeverActions() Global
    { SeverActions present, in either plugin form. }
    Return Game.GetModByName("severactions.esp") != 255 || \
           Game.GetLightModByName("severactions.esp") != 255
EndFunction

Function InheritHome(Actor akChild, Actor akMother) Global
    { Gives a newly embodied child its mother's home.

      SEVERACTIONS OWNS WHERE PEOPLE LIVE in this setup, and it keeps a home
      per actor in the SKSE co-save rather than in StorageUtil - its own
      comment calls that "unreliable string persistence", which matches what
      this mod learned the hard way about StorageUtil strings not surviving a
      reload.

      SOFT, LIKE EVERY OTHER OUTSIDE DEPENDENCY HERE. Absent SeverActions this
      returns immediately and the child simply has no home, which is the same
      position Fertility Mode's own spawned children are in. Nothing about
      parentage or stages depends on it. }
    If akChild == None || akMother == None
        Return
    EndIf
    If !HasSeverActions()
        Return
    EndIf
    String where = SeverActionsNative.Native_GetHome(akMother)
    If where == ""
        ; FALL BACK TO WHERE SHE ACTUALLY LIVES.
        ;
        ; Native_GetHome is the home SeverActions has ASSIGNED, and a mother it
        ; has never relocated has none at all - which is most of Skyrim.
        ; GetActorHomeCellName answers the other question, "which cell does this
        ; actor's base belong to", and for exactly those mothers it is right:
        ; Gerdur has no assigned home and lives, unambiguously, in Hod and
        ; Gerdur's House.
        ;
        ; THE ORDER MATTERS AND ONLY THIS ORDER IS SAFE. The ownership answer is
        ; WRONG for twenty-nine of thirty-one mothers on the live save, because
        ; SeverActions has moved them to player homes and ownership still points
        ; at Dragonsreach or the Silver-Blood Inn. But every one of those has an
        ; assigned home to prefer, so this branch never sees them. It is reached
        ; only when there is nothing to conflict with.
        where = SeverActionsNative.GetActorHomeCellName(akMother)
        If where != ""
            Diag(LOG_DEBUG(), akMother.GetDisplayName() + " has no assigned home; " + \
                "using where she actually lives: " + where + ".")
        EndIf
    EndIf
    If where == ""
        ; Nothing on either route. Inventing one would put the child somewhere
        ; its mother is not.
        Diag(LOG_DEBUG(), akMother.GetDisplayName() + " has no home recorded, so " + \
            akChild.GetDisplayName() + " inherits none.")
        Return
    EndIf
    SeverActionsNative.Native_SetHome(akChild, where)
    Diag(LOG_INFO(), akChild.GetDisplayName() + " now lives where " + \
        akMother.GetDisplayName() + " does: " + where + ".")
EndFunction

ObjectReference Function HomeMarkerFor(Actor akWho, String asHome) Global
    { Somewhere inside asHome that an actor can stand, or None.

      THE CHAIN, IN THE ORDER MEASURED RATHER THAN ASSUMED. A home is stored by
      SeverActions as a NAME - "Breezehome" - and a name is not a place. Two
      calls turn it into one:

        ResolveDestination(actor, name)   -> usually the exterior DOOR
        FindInteriorMarkerForDoor(door)   -> a marker on the inside

      Measured across thirty-four mothers on the live save: every time the
      second call answered, it answered with the ASSIGNED home - Hendraheim for
      Hendraheim, Breezehome for Breezehome - including one where SeverActions
      had "Winstad Manor" misspelt and the resolver corrected it to Windstad.
      It is the right house when it works.

      It answered about half the time, and the failures were not about the
      door: the SAME door resolved for one actor and not another. The actor is
      used as a filter, and for a mother it is the WRONG filter, because
      twenty-nine of thirty-one do not actually live where they are assigned.
      So the actor-free form is tried FIRST and the actor-flavoured one only as
      a fallback.

      NOT the ownership-based lookups. FindHomeInteriorMarker has the best hit
      rate of anything here - thirty-one of thirty-seven - and it is the wrong
      house for twenty-nine of thirty-one, because it answers "where does this
      actor's base live" rather than "where do they live now". It would put
      children in Dragonsreach, Castle Dour Dungeon and Goldenrock Mine. }
    If asHome == "" || !HasSeverActions()
        Return None
    EndIf
    ObjectReference dest = SeverActionsNative.ResolveDestination(akWho, asHome)
    If dest == None
        ; TRY IT TITLE-CASED, because the name may have been flattened on the
        ; way in and we do not know whether the lookup cares.
        ;
        ; We write "Proudspire Manor" and Native_GetHome hands back "proudspire
        ; manor" - SeverActions normalises whatever arrives through its API, so
        ; every home Kinship has ever set comes back lowercase while the ones a
        ; player set through its own dialogue keep their capitals. Measured on
        ; the live save: written at game time 200.67, read back flattened at
        ; 214.76.
        ;
        ; Whether ResolveDestination is case-sensitive is unknown and not worth
        ; another test cycle to find out - trying both forms costs one extra
        ; call on a path that has already failed, and removes the question.
        String titled = TitleCase(asHome)
        If titled != asHome
            dest = SeverActionsNative.ResolveDestination(akWho, titled)
            If dest != None
                Diag(LOG_DEBUG(), "'" + asHome + "' did not resolve but '" + \
                    titled + "' did - the home name had been flattened to " + \
                    "lower case.")
            EndIf
        EndIf
    EndIf
    If dest == None
        Return None
    EndIf
    ObjectReference inner = SeverActionsNative.FindInteriorMarkerForDoor(dest)
    If inner != None
        Return inner
    EndIf
    inner = SeverActionsNative.FindInteriorMarkerForDoor(dest, akWho)
    If inner != None
        Return inner
    EndIf
    ; THE DOORSTEP IS A REAL ANSWER, not a failure. It is outside rather than
    ; inside, but it is outside the right house - which beats the middle of
    ; Whiterun, and beats refusing to move them at all.
    Return dest
EndFunction

Keyword Function AnchorKeyword() Global
    { LinkCustom02, the keyword DefaultSandboxLinkCustom02512 resolves against. }
    Return Game.GetFormFromFile(0x0005D5E7, "Skyrim.esm") as Keyword
EndFunction

Package Function AnchoredStayPackage() Global
    { Sandbox at my linked reference, radius 512. Vanilla, and UNCAPPED.

      THIS IS THE WHOLE DESIGN, and it is better than the one it replaces.
      SeverActions solves the same problem with twenty quest aliases, each
      holding its own sandbox package that hard-references its own XMarker -
      which is exactly why it stops at twenty children. One package per marker
      means one alias per child.

      A LINKED-REFERENCE package inverts that. The package says "sandbox at
      whatever I am linked to", so a single shared package serves any number of
      children, each pointing at a marker of their own. No alias table, no slot
      ceiling, no plugin record.

      The reason nobody does it this way is that Papyrus has GetLinkedRef and no
      setter, so the link cannot be written from a script. That is the entire
      content of our DLL native. }
    Return Game.GetFormFromFile(0x000DD837, "Skyrim.esm") as Package
EndFunction

; ---------------------------------------------------------------------------
; UNDOING THE WIDER-SANDBOX EXPERIMENT
;
; A test build let one child at a time be switched from the shipped package to
; Dawnguard's DLC1DefaultSandbox_1024, anchored to DLC1LinkSandbox. It answered
; its question and the answer was no:
;
;   DefaultSandboxLinkCustom02512  LinkCustom02     radius  512   (shipped)
;   DLC1DefaultSandbox_1024        DLC1LinkSandbox  radius 1024   (the test)
;
; With a working anchor, children on the SHIPPED 512 package sandbox perfectly
; well - measured at 1220 units (Knut, Lakeview Manor) and 741 (Freya,
; Breezehome), both well beyond the radius, because a sandbox radius is a
; preference and not a leash. The standing-still was never the radius. It was
; that the link had not survived the last save, so the package had no centre
; to sandbox around at all.
;
; THESE TWO LOOKUPS SURVIVE THE EXPERIMENT ONLY TO UNDO IT. A package override
; persists across saves, so six children on a live save are still carrying
; DLC1DefaultSandbox_1024 right now. Deleting the code without reverting them
; would leave those six on a package this mod no longer knows about, holding a
; link nothing re-issues - which is exactly the failure the re-anchor exists to
; prevent, inflicted deliberately.
;
; ReanchorAll reverts any child still flagged, on every load, so a save that
; missed one pass is caught by the next. Once no save can plausibly still carry
; the flag, all three of these can go.
; ---------------------------------------------------------------------------

Keyword Function WideAnchorKeyword() Global
    { DLC1LinkSandbox, so the experiment's link can be cleared. }
    Return Game.GetFormFromFile(0x000033C0, "Dawnguard.esm") as Keyword
EndFunction

Package Function WideSandboxPackage() Global
    { DLC1DefaultSandbox_1024, so the experiment's override can be removed. }
    Return Game.GetFormFromFile(0x00003455, "Dawnguard.esm") as Package
EndFunction

Function ReanchorAll() Global
    { Re-issues every child's linked reference, once per game load.

      A LINKED REFERENCE DOES NOT SURVIVE A SAVE. Measured, on a hard save
      reloaded by name: the markers persist, the package overrides persist, and
      the links are gone - 0 of 42. Everything that looked like a different bug
      was downstream of that one fact.

        - Children "stayed home" because a sandbox package with no linked
          reference has no centre, so the actor stands where it is. That read
          as the anchor holding. It was the anchor being absent.
        - Children "would not sandbox" for the same reason, which is why a
          wider radius appeared to fix it: toggling re-issued the link.
        - Children walked to Whiterun where the package override was missing
          too, leaving Fertility Mode's travel package to win by default.

      WHY THIS RATHER THAN FIXING THE WRITE. SNKin_Native.SetLinkedRef puts the
      pair into ExtraLinkedRef, which is where the engine keeps them and where
      GetLinkedRef reads them - the read-back in AnchorAtHome proves it lands.
      What it evidently does not do is get serialised. Making the DLL's write
      survive is open-ended work inside CommonLibSSE with no guarantee; this
      needs the markers to persist, and they demonstrably do.

      NO CELL NEEDS TO BE LOADED. That is the whole reason this can run for
      every child at once: writing extra data is not PlaceAtMe, and the marker
      already exists. A child in an unloaded interior on the far side of
      Skyrim is re-linked exactly like one standing in front of the player.

      A DEAD anchorId IS LEFT ALONE, deliberately. Twenty-six of them were
      dead on the save this was written against - markers from older builds
      that the engine reclaimed - and re-placing one needs a loaded cell, so
      it cannot happen here. AnchorAtHome already replaces a dead marker the
      next time the child is sent home, and logs when it cannot. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    Int done = 0
    Int dead = 0
    ; NOT "none". None is a Papyrus literal and cannot be a local name - the
    ; same family as Race, Key, Parent and Light, which this file already
    ; documents. The compiler's message points at the NEXT line and says
    ; "no viable alternative at input 'Int'", which names neither the word nor
    ; the reason.
    Int unset = 0
    Int reverted = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            Actor kid = Game.GetFormEx(JsonUtil.GetIntValue(StoreFile(), \
                "child." + i + ".refId", 0)) as Actor
            If kid != None
                ; UNDO THE EXPERIMENT FIRST, so the re-link below writes the
                ; shipped keyword rather than restoring the test's. A package
                ; override survives a save, so a child switched during testing
                ; is still carrying DLC1DefaultSandbox_1024 - taking the code
                ; away without taking the override off would strand them.
                If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".wideSandbox", 0) == 1
                    Package wp = WideSandboxPackage()
                    Keyword wk = WideAnchorKeyword()
                    If wp != None
                        ActorUtil.RemovePackageOverride(kid, wp)
                    EndIf
                    If wk != None
                        SNKin_Native.SetLinkedRef(kid, None, wk)
                    EndIf
                    Package shipped = AnchoredStayPackage()
                    If shipped != None
                        ActorUtil.RemovePackageOverride(kid, shipped)
                        ActorUtil.AddPackageOverride(kid, shipped, 100, 1)
                    EndIf
                    JsonUtil.SetIntValue(StoreFile(), "child." + i + ".wideSandbox", 0)
                    reverted += 1
                EndIf
                Int mid = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".anchorId", 0)
                If mid == 0
                    unset += 1
                Else
                    ObjectReference marker = Game.GetFormEx(mid) as ObjectReference
                    If marker == None
                        dead += 1
                    Else
                        Keyword kw = AnchorKeyword()
                        If kw != None
                            SNKin_Native.SetLinkedRef(kid, marker, kw)
                            If kid.GetLinkedRef(kw) == marker
                                done += 1
                            EndIf
                        EndIf
                    EndIf
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    If reverted > 0
        Diag(LOG_WARN(), "Reverted " + reverted + " child(ren) from the " + \
            "wider-sandbox test build back to the shipped package. That test " + \
            "is over: with a working anchor the shipped package sandboxes fine.")
    EndIf
    If done > 0 || dead > 0 || unset > 0
        Diag(LOG_INFO(), "Re-anchored " + done + " child(ren) after the load. " + \
            dead + " had a marker that no longer resolves, " + unset + \
            " have none recorded; both are re-placed the next time they are sent home.")
    EndIf
EndFunction

Function DumpOverridesStatic() Global
    { The half of the diagnostic the DLL cannot see.

      PACKAGE OVERRIDES LIVE IN PAPYRUSUTIL'S OWN CO-SAVE, not on the actor, so
      the panel's C++ side can report which package is RUNNING but not how many
      overrides are competing to supply it. Those are different questions with
      different fixes: no override at all means ours was never applied or has
      been cleared, while an override that is present and still losing means
      something outranks us.

      Paired with the C++ dump rather than replacing it - each side logs what it
      can actually read, into its own file. }
    Diag(LOG_WARN(), "=== override / anchor dump ===")
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    Int seen = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1
            Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".refId", 0)
            Actor kid = Game.GetFormEx(rid) as Actor
            If kid != None
                seen += 1
                Int stored = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".anchorId", 0)
                String anchorState = "none recorded"
                If stored != 0
                    ObjectReference m = Game.GetFormEx(stored) as ObjectReference
                    If m == None
                        anchorState = "recorded " + stored + " but it NO LONGER RESOLVES"
                    Else
                        anchorState = "recorded " + stored + " in '" + CellNameOf(m) + "'"
                    EndIf
                EndIf
                String wide = ""
                If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".wideSandbox", 0) == 1
                    wide = "  [wide sandbox]"
                EndIf
                Diag(LOG_WARN(), "  " + JsonUtil.GetStringValue(StoreFile(), \
                    "child." + i + ".name", "?") + ": " + \
                    ActorUtil.CountPackageOverride(kid) + " override(s), anchor " + \
                    anchorState + wide)
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_WARN(), "=== " + seen + " embodied child(ren) ===")
EndFunction


ObjectReference Function HomeAnchorFor(Int aiIdx, Actor akKid) Global
    { The child's own marker, placed at their home the first time and reused
      forever after.

      PLACED AT THE CHILD, NOT THE PLAYER, and only ever while the child is
      standing where it belongs. PlaceAtMe needs a loaded cell, which is the
      same constraint that makes SeverActions ask you to be inside a building
      before it will record a relax spot - not a design choice on either side,
      just what the engine allows.

      PERSISTENT, via the third argument. Without it the marker is a temporary
      reference whose form id stops resolving after a reload, and the package
      would quietly lose its anchor days later. }
    String f = StoreFile()
    Int mid = JsonUtil.GetIntValue(f, "child." + aiIdx + ".anchorId", 0)
    If mid != 0
        ObjectReference had = Game.GetFormEx(mid) as ObjectReference
        If had != None
            Return had
        EndIf
        ; Recorded but gone - fall through and place a fresh one rather than
        ; leaving the child anchorless forever.
    EndIf
    Static xm = Game.GetFormFromFile(0x0000003B, "Skyrim.esm") as Static
    If xm == None || akKid == None
        Return None
    EndIf
    ObjectReference marker = akKid.PlaceAtMe(xm, 1, True)
    If marker == None
        Return None
    EndIf
    JsonUtil.SetIntValue(f, "child." + aiIdx + ".anchorId", marker.GetFormID())
    JsonUtil.Save(f)
    Return marker
EndFunction

Bool Function AnchorAtHome(Int aiIdx, Actor akKid, ObjectReference akAt = None) Global
    { Pins a child to a marker at their current position. True if it took.

      VERIFIES RATHER THAN ASSUMES, and that is what keeps the DLL optional.
      SetLinkedRef is ours; GetLinkedRef is vanilla. Writing the link and then
      reading it back tells us whether the plugin is actually present without
      any availability flag, any version check, or any risk of calling into
      something that is not there twice. }
    If akKid == None
        Return False
    EndIf
    Keyword kw = AnchorKeyword()
    Package pkg = AnchoredStayPackage()
    If kw == None || pkg == None
        Diag(LOG_ERROR(), "AnchorAtHome: LinkCustom02 or " + \
            "DefaultSandboxLinkCustom02512 did not resolve from Skyrim.esm.")
        Return False
    EndIf
    ; PREFER A MARKER THAT ALREADY EXISTS IN THE HOME.
    ;
    ; The first version always placed one with PlaceAtMe, and PlaceAtMe needs
    ; the target cell LOADED. Moving a child into an unloaded interior does not
    ; load it, so on a thirty-child sweep only the three whose homes happened to
    ; be in Whiterun - where the player was standing - got an anchor at all.
    ; Everyone else silently fell through to the unanchored pin and walked back.
    ;
    ; The caller has already resolved a real, persistent marker inside the house
    ; in order to move the child there. Linking to that one needs no placement,
    ; no loaded cell and no player presence, and it is the same reference every
    ; time so the anchor cannot drift.
    ObjectReference marker = akAt
    If marker == None
        marker = HomeAnchorFor(aiIdx, akKid)
        If marker == None
            ; SAID OUT LOUD. This was the one exit of three that returned
            ; silently, and it is the one thirty-one children were taking: the
            ; caller then reported them "sent home, indoors" - true - while the
            ; anchor the whole design rests on had never been written. The other
            ; two exits log, which is exactly why they were never the mystery.
            ;
            ; BOTH HALVES, because they fail for different reasons and need
            ; different fixes: no marker from the caller means SeverActions did
            ; not resolve one, and no marker from HomeAnchorFor means PlaceAtMe
            ; refused - usually an unloaded cell, sometimes a stored anchorId
            ; that no longer resolves.
            Int storedId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".anchorId", 0)
            Diag(LOG_WARN(), "AnchorAtHome: no marker for " + akKid.GetDisplayName() + \
                " - caller supplied none, and HomeAnchorFor could not provide one " + \
                "(stored anchorId " + storedId + ", child in '" + CellNameOf(akKid) + \
                "'). They are home but NOT anchored, so the sandbox package has " + \
                "nothing to resolve and they will stand still.")
            Return False
        EndIf
        ; Ours to position: put it where the child is now, which is the house.
        marker.MoveTo(akKid)
    EndIf

    SNKin_Native.SetLinkedRef(akKid, marker, kw)
    If akKid.GetLinkedRef(kw) != marker
        Diag(LOG_WARN(), "AnchorAtHome: the linked reference did not take for " + \
            akKid.GetDisplayName() + ". SkyrimNetKinship.dll is probably not " + \
            "loaded; falling back to an unanchored pin.")
        Return False
    EndIf

    ; PRIORITY 100, FLAGS 1 - copied from SeverActions rather than guessed.
    ; Its own home sandbox uses exactly these when it has to beat a stubborn
    ; package stack, and ours was sitting at 99 with flags 0 for no reason
    ; better than that being the first thing tried.
    ActorUtil.RemovePackageOverride(akKid, pkg)
    ActorUtil.AddPackageOverride(akKid, pkg, 100, 1)
    akKid.EvaluatePackage()
    ; SAY SO, PER CHILD. Yrsa was sent home on her own, with a correct anchor,
    ; and came back running Fertility Mode's travel package - and there was no
    ; way to tell whether the override had been applied and lost, or never
    ; applied at all. Those need different fixes, so the log now distinguishes
    ; them rather than leaving it to be inferred from where she ended up.
    Diag(LOG_DEBUG(), "Anchored " + akKid.GetDisplayName() + " to " + \
        CellNameOf(marker) + " (" + ActorUtil.CountPackageOverride(akKid) + \
        " override(s), priority 100).")
    Return True
EndFunction

Package Function StayPackage() Global
    { The sandbox package that holds a child where we put them.

      VANILLA, NOT OURS. DefaultSandboxCurrentLocation1024 is Bethesda's own
      generic package - sandbox at the actor's current location, radius 1024 -
      and it is exactly the record this mod was about to add to its plugin.
      Using it means no new form, no Creation Kit, no xEdit, and no chance of
      the plugin and the scripts disagreeing about a form id.

      "Current location" rather than "editor location" is the whole reason it
      fits. These children are runtime PlaceActorAtMe references and have no
      editor location at all, which is the root of the problem: with no home,
      no owner and no editor location, the base's own package falls through to
      a single default marker shared by every child from that base. Anchoring
      to where they ARE works precisely because we position them first and
      apply the package second.

      Verified present in Skyrim.esm at 0x0BFB6B by reading the record headers
      out of the master rather than trusting a wiki. }
    Return Game.GetFormFromFile(0x0BFB6B, "Skyrim.esm") as Package
EndFunction

Function PinAtHome(Actor akKid) Global
    { Makes a child stay where we just put them.

      THE POSITION WAS NEVER THE PROBLEM. These actors are built on Fertility
      Mode's child bases, which carry the vanilla child AI, and that AI has a
      package whose location resolves - for an actor with no home and no owner
      - to a single default marker shared by every child from the same base.
      Measured: three children landed on byte-identical coordinates after one
      four-hour sleep, having been sent to Solitude and Falkreath. Moving them
      changes where they ARE; the package decides where they BELONG, and it
      wins at every re-evaluation.

      Variable07 was the cheap fix and it is not enough: the vanilla child AI
      understands eight Hearthfire houses and nothing else, so it cannot say
      the Blue Palace, Irgnir's House, Hendraheim or Myrwatch.

      So we out-rank it. A sandbox package anchored to the actor's own position
      at the moment it starts, applied as a PapyrusUtil package override at a
      priority above the base's - which is what TT_MARAS does for spouses, and
      it works there.

      PRIORITY 60. Overrides run highest-first and vanilla sandbox packages sit
      well below this; leaving room above means a future higher-priority need
      does not have to renumber anything.

      SILENT NO-OP UNTIL THE PLUGIN CARRIES THE RECORD. Shipping this before
      the package exists costs one failed form lookup and changes nothing, so
      the script and the plugin can be updated independently. }
    If akKid == None
        Return
    EndIf
    Package stay = StayPackage()
    If stay == None
        ; SAY SO. This was a silent return once, and a silent return is
        ; indistinguishable from a package that applied and did not work -
        ; which cost a whole test cycle. The form id is verified present in
        ; Skyrim.esm, so reaching here means something is wrong with the
        ; lookup itself rather than with the plan.
        Diag(LOG_ERROR(), "PinAtHome: DefaultSandboxCurrentLocation1024 " + \
            "(Skyrim.esm 0x0BFB6B) did not resolve. Nobody can be pinned.")
        Return
    EndIf
    ; Removed first so re-sending a child re-anchors them here rather than
    ; stacking a second override that still points at the old spot.
    ActorUtil.RemovePackageOverride(akKid, stay)
    ; 99, NOT 60, AND THE NUMBER IS THE EXPERIMENT.
    ;
    ; The engine told us what we are fighting. A package diagnostic run against
    ; all thirty-two embodied children found fourteen of them running
    ; _JSW_BB_TravelToWhiterun, a TRAVEL package out of Fertility Mode.esm, and
    ; eleven more running BYOHUrchin_LuciaSandboxDay8x12 - the vanilla urchin
    ; sandbox, which parks a child at the Gildergreen because that is where
    ; Lucia stands. Two packages, one destination, which is why it read as a
    ; single mechanism for weeks.
    ;
    ; The two children who were actually home were adopted through Hearthfire,
    ; which puts them in a quest ALIAS, and an alias package outranks an actor's
    ; base packages. That is the mechanism that works.
    ;
    ; Whether a PapyrusUtil override can reach that far up the stack is the one
    ; thing nobody has measured. Its own documentation says priority runs 0-100
    ; and the highest wins, so 60 was leaving forty points on the table for no
    ; reason. If 99 still loses, the answer is not a bigger number - it is a
    ; quest alias of our own, and we will know that rather than suspect it.
    ActorUtil.AddPackageOverride(akKid, stay, 99, 0)
    akKid.EvaluatePackage()
    Diag(LOG_DEBUG(), "Pinned " + akKid.GetDisplayName() + " at " + \
        CellNameOf(akKid) + " (priority 99, " + \
        ActorUtil.CountPackageOverride(akKid) + " override(s) on them now).")
EndFunction

Function UnpinFromHome(Actor akKid) Global
    { Releases a child from whichever stay package is on them.

      BOTH OF THEM, because which one a child carries depends on whether the
      DLL was loaded when they were last sent home, and summoning has to work
      either way. Removing an override that was never added is a no-op. }
    If akKid == None
        Return
    EndIf
    Package anchored = AnchoredStayPackage()
    If anchored != None
        ActorUtil.RemovePackageOverride(akKid, anchored)
    EndIf
    Package stay = StayPackage()
    If stay != None
        ActorUtil.RemovePackageOverride(akKid, stay)
    EndIf
    ; THE LINK STAYS. Summoning is temporary and the marker is still sitting in
    ; the child's home; clearing it would mean placing a new one on the next
    ; send-home for no reason. Only the package comes off.
    akKid.EvaluatePackage()
EndFunction

String Function CellNameOf(ObjectReference akRef) Global
    { The reference's cell name, or "" when it cannot be read. }
    If akRef == None
        Return ""
    EndIf
    Cell c = akRef.GetParentCell()
    If c == None
        Return ""
    EndIf
    Return c.GetName()
EndFunction

Function NoteHome(Int aiIdx, Actor akKid) Global
    { Publishes where a child lives into the store, so the panel can show it.

      THE HOME IS NOT OURS AND CANNOT BE READ WHERE IT IS NEEDED. SeverActions
      keeps it in the SKSE co-save, reachable only through a Papyrus native,
      while the panel is C++ reading this mod's JSON. So the value is copied
      across on the way past.

      WRITES ONLY ON CHANGE. This runs for every embodied child on every sweep,
      and JsonUtil.Save is a file write - doing it unconditionally would mean
      rewriting the whole store several times a minute to record nothing.

      An empty answer is stored only when this record has nothing either - "no
      home" is the case the player most needs to see. When the record DOES hold
      one, SeverActions losing it is the problem, and the record restores it
      (see below). }
    If akKid == None || aiIdx < 0 || !HasSeverActions()
        Return
    EndIf
    ; A HOME SET BY HAND IS NOT OVERWRITTEN. The player walked into a room to
    ; say "here"; SeverActions inferring something else later does not get to
    ; win that argument.
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".homeManual", 0) == 1
        Return
    EndIf
    String now = SeverActionsNative.Native_GetHome(akKid)
    String had = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".home", "")
    ; OUR COPY IS THE BACKUP, NOT A MIRROR OF A BLANK.
    ;
    ; SeverActions 4.0.0 came up with no homes at all - 88 homed NPCs on the
    ; last 3.9 save, zero from the first 4.0 load - and this function, copying
    ; faithfully, blanked fifty children in one sweep. A home this record still
    ; holds is put back instead of being erased. The cost is that clearing a
    ; child's home in SeverActions does not stick; changing it still does,
    ; because a non-empty answer is copied as before.
    ; AN ADULT'S HOME IS THEIRS AND THE PLAYER'S. A grown child cleared out of
    ; their mother's house in SeverActions was put straight back every sweep;
    ; from adulthood SeverActions is copied as it is, blank included.
    If now == "" && had != "" && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) != 1
        SeverActionsNative.Native_SetHome(akKid, had)
        Diag(LOG_INFO(), akKid.GetDisplayName() + " had no home in SeverActions; restored '" + \
            had + "' from this mod's record.")
        Return
    EndIf
    If now != had
        JsonUtil.SetStringValue(StoreFile(), "child." + aiIdx + ".home", now)
        JsonUtil.Save(StoreFile())
        ; Our anchor still holds an adult at the house they had. Once the home
        ; is moved or cleared in SeverActions it is SeverActions' to keep;
        ; "Send home" anchors them again at the new one.
        If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) == 1
            ReleaseForFollowing(akKid, "no longer living at '" + had + "'")
        EndIf
    EndIf
EndFunction

Function ReleaseHolds(Actor akKid, String asName) Global
    ; LET GO OF THE PLAYER FIRST, OR THE MOVE DOES NOT STICK.
    ;
    ; Moving an actor changes where it IS, not what it WANTS. A child running a
    ; follow package walks straight back, and on the live save that is exactly
    ; what happened - one child re-followed the player persistently and another
    ; reappeared after being sent home.
    ;
    ; Three separate things can hold a child to the player and all three are
    ; cleared, because whichever one is missed is the one that wins:
    ;
    ;   SkyrimNet packages - its actions apply real AI packages, and a follow
    ;     applied hours ago is still applied. CancelPendingPackageTasks first,
    ;     or a scheduled re-apply reinstates what ClearAllPackages just removed.
    ;   Teammate status - a teammate follows without any package at all, so
    ;     clearing packages alone leaves it following.
    ;   SeverActions' follower flag - its home verifier treats followers
    ;     differently, and a stale flag makes it manage an actor that is not one.
    ;
    ; ALL SOFT. SkyrimNet is a hard dependency of this mod so its calls are
    ; safe; the SeverActions call is behind the same guard as everything else.
    SkyrimNetApi.CancelPendingPackageTasks(akKid)
    SkyrimNetApi.ClearAllPackages(akKid)
    If akKid.IsPlayerTeammate()
        akKid.SetPlayerTeammate(False, False)
        Diag(LOG_DEBUG(), asName + " was a player teammate and would have followed you " + \
            "home again; that has been cleared.")
    EndIf

EndFunction

Int Function SendChildHome(Int aiIdx) Global
    { Moves one child to the home it is already recorded as living in.

      1 moved inside, 2 moved to the doorstep, 0 could not. }
    ; ADOPTED CHILDREN GO HOME LIKE EVERYONE ELSE. 1.9.0 refused them here, on
    ; the reasoning that their adoption holds them in a quest ALIAS whose
    ; packages outrank ours - which is true, and was the wrong conclusion.
    ;
    ; Outranking is not the same as conflicting. A player who gives an adopted
    ; child a home in SeverActions has said where they want that child to live,
    ; and refusing meant the panel showed "their adoption" over a home that was
    ; really recorded and would not move them to it. If the alias wins, the
    ; child stays where the adoption puts them and nothing is worse than before;
    ; if it does not, the player gets what they asked for. Declining on their
    ; behalf only guaranteed the first outcome.
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0)
    If rid == 0
        Return 0
    EndIf
    Actor kid = Game.GetFormEx(rid) as Actor
    If kid == None || kid.IsDead()
        Return 0
    EndIf
    String nm = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?")

    ; A HOME THE PLAYER SET BY HAND WINS, AND NEEDS NOTHING ELSE INSTALLED.
    ;
    ; This function used to refuse outright without SeverActions, which meant a
    ; player without it had no homes at all and none of this feature existed for
    ; them. A marker placed by "Set home here" is a complete answer on its own -
    ; it is a real reference in a real cell, which is all the anchor ever needed.
    Int ownAnchor = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".anchorId", 0)
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".homeManual", 0) == 1 && ownAnchor != 0
        ObjectReference mine = Game.GetFormEx(ownAnchor) as ObjectReference
        If mine != None
            String manualWhere = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".home", "")
            ReleaseHolds(kid, nm)
            kid.MoveTo(mine)
            kid.QueueNiNodeUpdate()
            kid.EvaluatePackage()
            If !AnchorAtHome(aiIdx, kid, mine)
                PinAtHome(kid)
            EndIf
            Diag(LOG_INFO(), nm + " has gone home to " + manualWhere + ".")
            Return 1
        EndIf
    EndIf

    If !HasSeverActions()
        Diag(LOG_WARN(), nm + " has no home. Without SeverActions a home has to " + \
            "be set by hand: stand where they should live and press 'Set home here'.")
        Return 0
    EndIf
    String where = SeverActionsNative.Native_GetHome(kid)
    ; Not for an adult: a grown child with no home has had it taken away on
    ; purpose, and moving back in with their mother is not this mod's call.
    If where == "" && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) != 1
        ; NEVER GIVEN ONE, or given one before the mother had a home herself.
        ; Inheriting now is the same rule spawning uses, just late.
        Int mumId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".motherId", 0)
        Actor mum = Game.GetFormEx(mumId) as Actor
        If mum != None
            InheritHome(kid, mum)
            where = SeverActionsNative.Native_GetHome(kid)
        EndIf
    EndIf
    If where == ""
        Diag(LOG_WARN(), nm + " has no home recorded and neither does their " + \
            "mother, so there is nowhere to send them.")
        Return 0
    EndIf
    ObjectReference marker = HomeMarkerFor(kid, where)
    If marker == None
        ; THE MOTHER'S OWN HOUSE, ASKED FOR DIRECTLY.
        ;
        ; HomeMarkerFor resolves a NAME through the location database, and that
        ; database is built for travel destinations - it knows "Breezehome" and
        ; "Hendraheim" but need not know every private cell by name. When the
        ; home came from ownership rather than assignment, the ownership lookup
        ; can hand back the marker without the name ever being parsed.
        ;
        ; Same safety as above: only reachable when the name route failed, so it
        ; cannot override an assigned home that resolved.
        Int mumId2 = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".motherId", 0)
        Actor mum2 = Game.GetFormEx(mumId2) as Actor
        If mum2 != None
            marker = SeverActionsNative.FindHomeInteriorMarker(mum2)
            If marker != None
                Diag(LOG_DEBUG(), "'" + where + "' did not resolve by name; using " + \
                    mum2.GetDisplayName() + "'s own home marker instead.")
            EndIf
        EndIf
    EndIf
    If marker == None
        Diag(LOG_WARN(), "Could not work out where '" + where + "' is, so " + \
            nm + " has not been moved.")
        Return 0
    EndIf
    ReleaseHolds(kid, nm)

    kid.MoveTo(marker)
    ; Rebuild the 3D at the new position, or a child moved into an unloaded
    ; cell arrives as an invisible reference.
    kid.QueueNiNodeUpdate()
    ; RE-PICK AT THE NEW PLACE. Without this the actor keeps running whatever
    ; it decided on before it was moved, which for one standing in Whiterun is
    ; a package evaluated for Whiterun.
    kid.EvaluatePackage()
    Int how = 2
    If marker.GetWorldSpace() == None
        how = 1
    EndIf
    NoteHome(aiIdx, kid)
    ; A DISMISSED FOLLOWER WITH A HOME. That exact state is the whole fix.
    ;
    ; SeverActions runs two different sandbox packages and only one of them
    ; goes home. The engine named them for us:
    ;
    ;   active follower      -> SeverActions_LeisureSandbox   idles where it is
    ;   dismissed + homed    -> SeverActions_HomeSandbox_V2   goes home
    ;
    ; Freya proved it. She was made an active companion for a moment to inspect
    ; a setting, and she is running LeisureSandbox at the Gildergreen with her
    ; home correctly recorded as Breezehome. Brennen, who is not an active
    ; follower, runs HomeSandbox_V2 and is standing in the Temple of Kynareth.
    ; Same mod, same home data, different follow state, opposite outcome.
    ;
    ; Marking every child a follower was right - it is what lets the home
    ; verifier see them at all, and that verifier exists precisely to rescue
    ; dynamic FE/FF references stuck on a fallback package. Leaving them ACTIVE
    ; was the error, and it put all of them in the leisure half.
    ;
    ; Dismiss first, then re-assert: ClearFollowerData preserves home and combat
    ; style for re-recruit but says nothing about the roster flag, so the flag
    ; goes back on afterwards rather than being assumed to survive.
    ; OUR OWN ANCHOR, AND NOTHING ELSE'S.
    ;
    ; Every previous attempt handed some part of this to another mod and every
    ; one of them capped or failed: Variable07 speaks only eight Hearthfire
    ; houses, SeverActions' home sandbox is twenty quest aliases wide, and a
    ; current-location package pins a child wherever it happens to be standing -
    ; which the diagnostic caught doing exactly that, at the Gildergreen.
    ;
    ; A marker the child owns, a vanilla package that follows it, and a
    ; PapyrusUtil override above everything else. No cap, no plugin record, and
    ; nothing here needs SeverActions to be installed.
    If !AnchorAtHome(aiIdx, kid, marker)
        ; The DLL is absent or the forms did not resolve. An unanchored pin is
        ; strictly worse - it holds them wherever they are rather than where
        ; they live - but it is better than leaving Fertility Mode's travel
        ; package unopposed, and it is what a Papyrus-only install gets.
        PinAtHome(kid)
    EndIf
    ; SeverActions, if present, is now only asked for the things it is
    ; genuinely the authority on: where the child lives, and a bed to sleep in.
    ; Its follower roster and home verifier are deliberately NOT used - a child
    ; is not a follower, and pretending otherwise put every one of them into a
    ; leisure sandbox at the Gildergreen.
    If HasSeverActions()
        SeverActionsNative.Native_SetHome(kid, where)
        SeverActionsNative.Native_BedAssignment_Claim(kid)
        ; UN-ENROL THEM, AND THIS UNDOES A MESS OF MY OWN MAKING.
        ;
        ; An earlier build set this flag TRUE to get SeverActions' home verifier
        ; to notice these children. A later build stopped calling it - but the
        ; flag lives in the SKSE co-save, so it was never actually cleared, and
        ; thirty-one children stayed enrolled as followers. SeverActions then
        ; kept re-applying its leisure sandbox on its own heartbeat and quietly
        ; took back children that were already home: Freya and Inga were inside
        ; Breezehome on our package one run and out in the open on
        ; SeverActions_LeisureSandbox the next, with the anchor unchanged.
        ;
        ; A child is not a follower. Now that the anchored package works on its
        ; own, SeverActions has no business managing them at all - it keeps only
        ; the two jobs it is genuinely the authority on, the home name and a bed.
        SeverActionsNative.Native_SetIsFollower(kid, False)
        SeverActionsNative.Native_ClearFollowerData(kid)
    EndIf
    If how == 1
        Diag(LOG_INFO(), nm + " has gone home to " + where + ".")
    Else
        Diag(LOG_INFO(), nm + " has been left at the door of " + where + \
            " - no interior marker could be found for it.")
    EndIf
    Return how
EndFunction

Bool Function SetHomeHereStatic(String asChildName) Global
    { Records where the player is standing as this child's home.

      THE ONLY WAY A HOME EXISTS WITHOUT SEVERACTIONS. Everything else in this
      mod reads the home out of SeverActions' co-save, which means a player
      without it has no home for any child, and every other part of the home
      system - sending them there, anchoring them, the panel column - has
      nothing to work with. This is the way in.

      MUST BE STANDING IN THE ROOM, and that is not a design choice. A home is
      ultimately a reference, and PlaceAtMe cannot make one in a cell that is
      not loaded. SeverActions asks the same of you for the same reason.

      OURS OUTRANKS THEIRS afterwards. A home set here is marked manual and the
      sweep stops overwriting it from SeverActions, because a player who walked
      into a room to say "here" has been clearer than any inference. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SetHomeHere: no child named '" + asChildName + "'.")
        Return False
    EndIf
    Actor player = Game.GetPlayer()
    Static xm = Game.GetFormFromFile(0x0000003B, "Skyrim.esm") as Static
    If xm == None
        Return False
    EndIf
    String f = StoreFile()
    ; REUSE THE CHILD'S EXISTING MARKER rather than leaving the old one behind.
    ; Every PlaceAtMe with persist=True is a permanent reference in the save,
    ; and a player who changes their mind three times should not leave three.
    ObjectReference marker = None
    Int had = JsonUtil.GetIntValue(f, "child." + idx + ".anchorId", 0)
    If had != 0
        marker = Game.GetFormEx(had) as ObjectReference
    EndIf
    If marker == None
        marker = player.PlaceAtMe(xm, 1, True)
        If marker == None
            Diag(LOG_ERROR(), "SetHomeHere: could not place a marker for " + asChildName + ".")
            Return False
        EndIf
        JsonUtil.SetIntValue(f, "child." + idx + ".anchorId", marker.GetFormID())
    Else
        marker.MoveTo(player)
    EndIf

    String where = CellNameOf(player)
    If where == ""
        where = "here"
    EndIf
    JsonUtil.SetStringValue(f, "child." + idx + ".home", where)
    JsonUtil.SetIntValue(f, "child." + idx + ".homeManual", 1)
    JsonUtil.Save(f)
    ; Tell SeverActions too when it is present, so its own dialogue and ours
    ; agree about where this child lives. Soft, like everything else here.
    Int rid = JsonUtil.GetIntValue(f, "child." + idx + ".refId", 0)
    Actor kid = Game.GetFormEx(rid) as Actor
    If HasSeverActions() && kid != None
        SeverActionsNative.Native_SetHome(kid, where)
    EndIf
    Diag(LOG_INFO(), asChildName + " now lives here: " + where + ".")
    If Notify()
        Debug.Notification("[Kinship] " + asChildName + " lives here now")
    EndIf
    ; If they already have a body, put them in it straight away rather than
    ; making the player press a second button.
    If kid != None
        SendChildHome(idx)
    EndIf
    Return True
EndFunction

Bool Function SendChildHomeStatic(String asChildName) Global
    { The panel's per-child entry point. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SendChildHome: no child named '" + asChildName + "'.")
        Return False
    EndIf
    Return SendChildHome(idx) > 0
EndFunction

Int Function SendAllChildrenHomeStatic() Global
    { Sends every embodied child to its recorded home. Returns how many moved.

      THE CASE THIS EXISTS FOR: children placed before homes were being
      assigned are standing wherever the player happened to be when the button
      was pressed - on this save, a crowd of them in the middle of Whiterun.
      Walking each one to a different hold as a follower is not a realistic
      way to fix twenty-five of them. }
    Int moved = 0
    Int inside = 0
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int i = 0
    While i < n
        ; A grown child travelling with the player is not sent home by a
        ; button meant for children.
        Actor teammate = Game.GetFormEx(JsonUtil.GetIntValue(StoreFile(), "child." + i + ".refId", 0)) as Actor
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".hidden", 0) != 1 && \
                !(JsonUtil.GetIntValue(StoreFile(), "child." + i + ".grownUp", 0) == 1 && \
                  teammate != None && teammate.IsPlayerTeammate())
            Int how = SendChildHome(i)
            If how > 0
                moved += 1
                If how == 1
                    inside += 1
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Sent " + moved + " child(ren) home - " + inside + \
        " indoors, " + (moved - inside) + " to the doorstep.")
    If Notify()
        Debug.Notification("[Kinship] " + moved + " children sent home")
    EndIf
    Return moved
EndFunction

Bool Function SummonChildStatic(String asChildName) Global
    { Brings a child that already has an actor to the player. The panel's
      other entry point.

      THE PROBLEM THIS SOLVES IS FINDING THEM AT ALL. A child this mod placed
      is somewhere definite - beside its mother, or wherever the player stood
      when the button was pressed - and nothing tells you where that was. It is
      not in the SkyrimNet UI to be summoned from either, because SkyrimNet
      registers a spawned child under its BASE actor name (Fertility Mode's
      "Dovahkid") until a character record is authored for it, and authoring
      one needs the actor in your crosshair. Circular.

      MOVETO ON THE STORED REFERENCE, NEVER PlaceAtMe. This is the whole point:
      the console route a player would otherwise reach for spawns a SECOND
      actor from the same base and leaves the original standing wherever it
      was, and there is no way back from that - the roster is keyed by name, so
      two Freyas make every later lookup ambiguous. refId is the reference we
      created and recorded, so moving it is exact.

      DELIBERATELY NOT LIMITED BY STAGE. Unlike SpawnChildBodyStatic there is
      nothing to refuse: if the child has a reference then it is old enough to
      have one, and that question was settled when it was placed. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SummonChild: no child named '" + asChildName + "'.")
        Return False
    EndIf
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".refId", 0)
    If rid == 0
        Diag(LOG_WARN(), asChildName + " has no body to summon. Give them one first.")
        Return False
    EndIf
    Actor kid = Game.GetFormEx(rid) as Actor
    If kid == None
        ; A REFERENCE THAT NO LONGER RESOLVES. Growing up destroys the old one
        ; - Beeing Female deletes it outright - so this is a real state rather
        ; than a corrupt store, and saying so is more use than failing silently.
        Diag(LOG_WARN(), asChildName + "'s recorded reference no longer exists. " + \
            "It was probably replaced when they grew up.")
        Return False
    EndIf
    If kid.IsDead()
        Diag(LOG_WARN(), asChildName + " is dead and will not be summoned.")
        Return False
    EndIf
    kid.MoveTo(Game.GetPlayer())
    ; The 3D has to be rebuilt at the new position or a child moved from an
    ; unloaded cell arrives as an invisible reference you cannot click.
    kid.QueueNiNodeUpdate()
    ; RELEASED, NOT PINNED. Summon is for bringing a child TO you; leaving the
    ; stay package on would have them wander back to the house mid-conversation.
    UnpinFromHome(kid)
    Diag(LOG_INFO(), asChildName + " has been brought to you. Put them in your " + \
        "crosshair and use SkyrimNet's bio hotkey to author their character record.")
    If Notify()
        Debug.Notification("[Kinship] " + asChildName + " is here")
    EndIf
    Return True
EndFunction

Bool Function SpawnChildBodyStatic(String asChildName) Global
    { Gives a recorded child an actor, on demand. The panel's entry point.

      THE CASE THIS EXISTS FOR: a child Fertility Mode named and then did
      nothing with. It was never sent to training and never adopted, so it has
      a record, a mother and a father, and no body anywhere in the world - and
      no way to acquire one, because adoption is capped and training is a
      one-way trip to adulthood. On the save this was written against there
      were thirty-six of them.

      DELIBERATELY ONE AT A TIME. The automatic path is gated on `owned`, which
      only births this mod claimed ever carry, precisely so that switching
      stages on could never spawn a roster's worth of NPCs at once. This opens
      that gate for a single child the player has actually chosen. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SpawnChildBody: no child named '" + asChildName + "'.")
        Return False
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".hidden", 0) == 1
        Return False
    EndIf
    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".refId", 0)
    If rid != 0 && Game.GetFormEx(rid) != None
        Diag(LOG_WARN(), asChildName + " already has a body.")
        Return False
    EndIf
    ; TOO YOUNG FOR ONE. Newborn and infant have no actor in this model - a
    ; newborn is a carried item, not a body - so a request for one is refused
    ; rather than quietly producing a toddler-sized newborn. A stage of -1 means
    ; stages are switched off entirely, and then there is no age to object to.
    If JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".grownReleased", 0) == 1
        Diag(LOG_WARN(), asChildName + " grew up and has died; their body is gone and is not given back.")
        Return False
    EndIf
    Int st = JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".stage", -1)
    If st >= 0 && st < 2
        Diag(LOG_WARN(), asChildName + " is a " + StageName(st) + \
            " and has no body at that age. Wait until toddler, or set the stage by hand.")
        Return False
    EndIf
    ; Clear a stale marker so a previous failure does not block a retry after
    ; the reason for it has been fixed.
    JsonUtil.SetIntValue(StoreFile(), "child." + idx + ".spawnFailed", 0)
    JsonUtil.Save(StoreFile())
    Return SpawnOwnedChild(idx) != None
EndFunction

Function RetryFailedSpawnsOnce() Global
    { Clears spawnFailed once, because the rule that set it has changed.

      spawnFailed exists so a child whose race cannot be resolved is not
      retried every sweep forever. That was right, but it also freezes the
      verdict: Yannick was marked failed when the lookup consulted only his
      mother, and stayed failed after the lookup learned to consult his father
      and the player too. A flag that records "we tried" has to be cleared when
      "we" changes.

      ONCE, guarded by a key in the store, so this is a migration and not a
      standing retry loop. }
    String f = StoreFile()
    If JsonUtil.GetIntValue(f, "raceFallbackRetried", 0) == 1
        Return
    EndIf
    Int cleared = 0
    Int n = JsonUtil.StringListCount(f, "roster")
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(f, "child." + i + ".spawnFailed", 0) == 1
            JsonUtil.SetIntValue(f, "child." + i + ".spawnFailed", 0)
            cleared += 1
        EndIf
        i += 1
    EndWhile
    JsonUtil.SetIntValue(f, "raceFallbackRetried", 1)
    JsonUtil.Save(f)
    If cleared > 0
        Diag(LOG_INFO(), "Cleared " + cleared + " stale spawn failure(s) so they " + \
            "can be retried now that a child's body can be built from either " + \
            "parent's race rather than only the mother's.")
    EndIf
EndFunction

Actor Function SpawnOwnedChild(Int aiIdx) Global
    { Gives a claimed child a body, at the stage where one becomes true.

      NOT AT FERTILITY MODE'S BABY DURATION. Newborn and infant have no body in
      this model at all - a newborn is a carried item, not an actor - so the
      first stage that warrants one is toddler. Spawning at ten days would put
      a walking child on a record that still says infant, which is the exact
      contradiction taking the item was meant to remove.

      Uses Fertility Mode's own child bases, which is the one thing a birth
      event cannot provide and the only remaining hard dependency on it. }
    _JSW_BB_Storage store = ResolveStorage()
    If store == None
        Return None
    EndIf
    Int mumId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".motherId", 0)
    Actor mum = Game.GetFormEx(mumId) as Actor
    ; THE FATHER IS HALF THE ANSWER AND WAS NEVER ASKED. A mother whose race
    ; Fertility Mode does not carry left the child with no body at all, even
    ; when the father's race was one it knows perfectly well.
    Int dadId2 = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".fatherId", 0)
    Actor dad2 = Game.GetFormEx(dadId2) as Actor
    Int raceIdx = FmrRaceIndex(store, mum, dad2)
    If raceIdx < 0
        Diag(LOG_WARN(), "SpawnOwnedChild: " + \
            JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
            " has no supported child race for either parent or the player - " + \
            "no body will appear. The record and its parentage are unaffected.")
        ; Marked so this is not retried every sweep forever.
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".spawnFailed", 1)
        JsonUtil.Save(StoreFile())
        Return None
    EndIf
    ActorBase[] bases = store.Children
    Int sex = ChildSex(aiIdx)
    Int slot = 2 * raceIdx + sex
    If !bases || slot < 0 || slot >= bases.Length || bases[slot] == None
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".spawnFailed", 1)
        JsonUtil.Save(StoreFile())
        Return None
    EndIf

    ; AT THE MOTHER WHEN SHE IS THERE, at the player otherwise. A child that
    ; materialises next to its mother reads as having been brought to you;
    ; one that appears at the player when she is elsewhere at least appears
    ; somewhere the player will notice rather than in an empty cell.
    ObjectReference at = mum as ObjectReference
    If at == None || !mum.Is3DLoaded()
        at = Game.GetPlayer() as ObjectReference
    EndIf
    Actor kid = at.PlaceActorAtMe(bases[slot]) as Actor
    If kid == None
        Diag(LOG_WARN(), "SpawnOwnedChild: PlaceActorAtMe failed.")
        Return None
    EndIf
    kid.QueueNiNodeUpdate()
    String nm = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "")
    If nm != ""
        kid.SetDisplayName(nm, True)
    EndIf
    kid.MakePlayerFriend()
    If mum != None
        kid.SetRelationshipRank(mum, 2)
        mum.SetRelationshipRank(kid, 2)
    EndIf
    Int dadId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".fatherId", 0)
    Actor dad = Game.GetFormEx(dadId) as Actor
    If dad != None
        kid.SetRelationshipRank(dad, 2)
        dad.SetRelationshipRank(kid, 2)
    EndIf

    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".refId", kid.GetFormID())
    JsonUtil.Save(StoreFile())
    ; BEFORE BindChildRef, which sets SNKin_Bound - and SNKin_Bound alone used
    ; to mean "summoned adult". This says who placed the actor, so the stage
    ; rules can tell a child we spawned from an adult Fertility Mode summoned.
    StorageUtil.SetIntValue(kid, "SNKin_OurSpawn", 1)
    ; AND IN THE STORE, because the co-save flag is only readable with the
    ; actor in hand and the stage rules must answer for children nowhere
    ; near the player. This one is durable and index-keyed.
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".ourSpawn", 1)
    BindChildRef(kid, aiIdx)
    MarkChildActor(kid, aiIdx)
    ; A child belongs where its mother lives. Soft - no SeverActions, no home,
    ; and nothing else is affected.
    InheritHome(kid, mum)
    Diag(LOG_INFO(), (nm + " has a body now (" + StageName(StageForChild(aiIdx)) + ")."))
    ; AND STRAIGHT HOME, rather than pinned where they were born.
    ;
    ; This used to call PinAtHome directly, which anchors a child to wherever
    ; they happen to be standing - and a newly spawned child is standing beside
    ; its mother or the player, not in its house. Yannick was pinned in the
    ; Temple of Kynareth with his home recorded as the Blue Palace, which is
    ; exactly the wrong-anchor failure the whole home system was rebuilt to
    ; remove; it simply had a second entrance nobody had closed.
    ;
    ; SendChildHome already knows how to resolve the house, move them there and
    ; anchor them properly, so the spawn path defers to it instead of keeping a
    ; worse copy of the same idea.
    SendChildHome(aiIdx)
    Return kid
EndFunction

Int Function ChildSource(Int aiIdx) Global
    { Which fertility mod this child came from. Absent means Fertility Mode -
      every record written before this existed came from that path. }
    Return JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".source", SRC_FMR())
EndFunction

Function CarryIdentity(Int aiIdx, String asWasUuid, String asNowUuid) Global
    { The one swappable function: a grown child keeps who they were.

      SkyrimNet 1.3.1 added RecordActorSuccessionByUUID, which accepts runtime
      0xFF references - the thing every fertility mod spawns, and the reason
      this was a no-op until now. It unions the two identities, so memories,
      events, diaries and both bios carry to the adult, and it persists in the
      save. RecordSuccession has already moved asWasUuid onto priorUuids and
      captured asNowUuid, so this declares the chain from the ledger.

      On an older SkyrimNet it still says so rather than staying silent, and
      the ledger keeps the pair: DeclareSuccessions on a later load, once
      1.3.1 is there, declares it then. The parentage renders either way - it
      comes from our own store and is reference-independent. }
    If asWasUuid == "" || asNowUuid == "" || asWasUuid == asNowUuid
        Return
    EndIf
    String who = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?")
    If !SuccessionApi()
        Diag(LOG_WARN(), who + " grew up into a new reference. Parentage carries over; " + \
            "SkyrimNet memories from childhood need SkyrimNet 1.3.1 or newer to carry. " + \
            "The pair is recorded and is declared on the first load with it.")
        Return
    EndIf
    If DeclareChain(aiIdx) > 0
        Diag(LOG_INFO(), who + " grew up into a new reference, and SkyrimNet now knows " + \
            "them as the same person: memories, diary and bio from childhood carry over.")
    EndIf
EndFunction

Bool Function SuccessionApi() Global
    { Does the running SkyrimNet have RecordActorSuccessionByUUID? Set once per
      load by ProbeSuccessionApi; never asked per child. }
    Return StorageUtil.GetIntValue(None, "SNKin_SuccessionApi", 0) == 1
EndFunction

Function ProbeSuccessionApi() Global
    { THE PROBE IS A CALL THAT MUST FAIL. Two empty UUIDs are refused with 1
      by a SkyrimNet that has the function. One that does not have it leaves
      the native unbound, and an unbound native returns the default, 0 - which
      is also this API's code for success, so a plain call could never tell
      "declared" from "not there". Asking something that can only fail can.
      An older SkyrimNet logs one unbound-native line to Papyrus.log per load;
      that is the whole cost. Version strings were the alternative, and
      nothing documents their format. }
    Int rc = SkyrimNetApi.RecordActorSuccessionByUUID("", "")
    StorageUtil.SetIntValue(None, "SNKin_SuccessionApi", (rc == 1) as Int)
    If rc == 1
        Diag(LOG_INFO(), "SkyrimNet can carry a grown child's memories (succession API present).")
    Else
        Diag(LOG_INFO(), "SkyrimNet has no succession API (needs 1.3.1+): grown children keep " + \
            "their parentage but not their childhood memories until it is installed.")
    EndIf
EndFunction

Int Function DeclareChain(Int aiIdx) Global
    { Declares every link of this child's ledger SkyrimNet has not been told
      yet, oldest first: priorUuids[0] -> [1] -> ... -> the current uuid.
      Returns how many were newly declared; 0 when nothing was owed.

      child.N.succDeclared counts the priorUuids whose onward link has been
      declared. When the child moves again, the uuid that was current becomes
      the newest prior, and its incoming link was already declared under that
      same uuid, so the count stays true without rewriting anything.

      Stops at the first refusal and keeps the count there, so a refused link
      is retried on the next load rather than skipped. Re-declaring a link is
      harmless: the API answers 0 for one already recorded. }
    String f = StoreFile()
    String chainKey = "child." + aiIdx + ".priorUuids"
    String now = JsonUtil.GetStringValue(f, "child." + aiIdx + ".uuid", "")
    Int k = JsonUtil.StringListCount(f, chainKey)
    If k == 0 || now == ""
        Return 0
    EndIf
    Int done = JsonUtil.GetIntValue(f, "child." + aiIdx + ".succDeclared", 0)
    If done >= k
        Return 0
    EndIf
    Int j = done
    While j < k
        String a = JsonUtil.StringListGet(f, chainKey, j)
        String b = now
        If j + 1 < k
            b = JsonUtil.StringListGet(f, chainKey, j + 1)
        EndIf
        If a != "" && b != "" && a != b
            Int rc = SkyrimNetApi.RecordActorSuccessionByUUID(a, b)
            If rc != 0
                Diag(LOG_WARN(), "SkyrimNet refused the succession " + a + " -> " + b + " for " + \
                    JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "?") + " (rc=" + rc + \
                    "). Kept in the ledger; retried on the next load.")
                JsonUtil.SetIntValue(f, "child." + aiIdx + ".succDeclared", j)
                JsonUtil.Save(f)
                Return j - done
            EndIf
        EndIf
        j += 1
    EndWhile
    JsonUtil.SetIntValue(f, "child." + aiIdx + ".succDeclared", k)
    JsonUtil.Save(f)
    Return k - done
EndFunction

Function DeclareSuccessions() Global
    { THE RETROACTIVE PASS the ledger was kept for. Once per load: any child
      who grew up before SkyrimNet could be told - or whose new uuid was not
      captured at the time - is declared now. Children withdrawn from the
      roster (hidden) are left alone. Cheap: a child with nothing owed costs
      two reads. }
    If !SuccessionApi()
        Return
    EndIf
    String f = StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")
    Int carried = 0
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(f, "child." + i + ".hidden", 0) != 1 && \
                JsonUtil.StringListCount(f, "child." + i + ".priorUuids") > 0
            If JsonUtil.GetStringValue(f, "child." + i + ".uuid", "") == ""
                Actor grown = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + i + ".refId", 0)) as Actor
                If grown != None
                    CaptureUuid(i, grown)
                EndIf
            EndIf
            Int d = DeclareChain(i)
            If d > 0
                carried += 1
                Diag(LOG_INFO(), JsonUtil.GetStringValue(f, "child." + i + ".name", "?") + \
                    ": " + d + " earlier succession(s) declared - their childhood memories now carry over.")
            EndIf
        EndIf
        i += 1
    EndWhile
    If carried > 0 && Notify()
        Debug.Notification("[Kinship] " + carried + " grown child(ren) now remember their childhood")
    EndIf
EndFunction

; ---------------------------------------------------------------------------
; SIZE
;
; Skyrim has a child body and an adult body and nothing between, so toddler,
; child and adolescent all wear the SAME mesh and are visually identical. That
; is the one thing the record layer cannot show, and scale is the only lever
; that needs no new assets.
;
; WHY SCALING A CHILD WORKS WHEN SCALING AN ADULT DOES NOT. A human child is
; not a small adult - head-to-body is roughly 1:4 at birth against 1:7.5 grown -
; so a shrunken ADULT reads as a dwarf. We are shrinking the CHILD mesh, whose
; proportions are already a child's, so this interpolates inside a correct
; proportion set instead of extrapolating out of the wrong one. It reads as a
; younger child, which is exactly what it is.
;
; SetScale, NOT NiOverride, and the reason is where the state lives.
; NiOverride's node transforms are serialised into the CO-SAVE - the same store
; that had to be rebuilt by hand after a deployment corrupted it, and which does
; not follow the roster. SetScale is a property of the reference in the main
; save. FMR reaches for NiOverride/NetImmerse itself, but only on "NPC Belly"
; and the breast nodes under its own key, and it never touches whole-actor
; scale, so there is nothing here to collide with.
;
; THE MIDDLE STAGE IS PINNED AT 1.0 ON PURPOSE. Every artifact of scaling -
; furniture alignment, foot sliding on an authored stride - is proportional to
; how far from 1.0 the actor is. Pinning `child` there means the stage that
; holds most of a childhood has NO artifacts at all, and the two neighbours sit
; close enough that the misalignment stays subtle.
; ---------------------------------------------------------------------------

; ---------------------------------------------------------------------------
; GROWING UP
;
; A child this mod gave a body grows into an adult body at the adult stage,
; automatically, and keeps who they were: SkyrimNet is told the two references
; are one person (RecordSuccession), and the adult LOOKS like the child grown -
; their eyes, hair colour and skin tone, read from the face the engine draws
; for them, on one of the adult race's own character-creation faces.
;
; NO FERTILITY MOD IS INVOLVED. The adult's record is one of Kinship's own slots
; (SNKin_GrownSlot00-255 in SNKin_Integration.esp, no FaceGen file, so the engine
; builds the head from the record), and the look is planned and written by the
; DLL. Skyrim does not save a record's appearance, so the plan is kept in the
; store and written again on every load (ReapplyGrownLooks).
;
; A SLOT IS ONE FACE, so two adults can never share one: every reference placed
; from a record wears that record's look. The pool was 48 until 1.13, and a
; slot was never given back, so 48 children growing up in one save - dead or
; alive - filled it for good. It is 256 now (the plugin is light, so this costs
; no load-order slot), and the slot of an adult who died is freed once their
; body has lain unseen long enough (ReleaseDeadGrownSlots).

Int Function GROWN_SLOTS() Global
    Return 256
EndFunction

Float Function GROWN_RELEASE_DAYS() Global
    { Game days a grown child's body lies dead, unseen, before their slot is
      freed - the game's own cell reset interval, so a body the player left is
      gone about when the game would clear an ordinary one. }
    Return 10.0
EndFunction

ActorBase Function GrownSlotBase(Int aiSlot) Global
    If aiSlot < 0 || aiSlot >= GROWN_SLOTS()
        Return None
    EndIf
    Return Game.GetFormFromFile(0xD63 + aiSlot, "SNKin_Integration.esp") as ActorBase
EndFunction

Int Function FreeGrownSlot() Global
    Int i = 0
    While i < GROWN_SLOTS()
        If JsonUtil.GetIntValue(StoreFile(), "grownSlot." + i, 0) == 0
            Return i
        EndIf
        i += 1
    EndWhile
    Return -1
EndFunction

Int Function FmrTrainingStatus(Int aiIdx) Global
    { Fertility Mode's PlayerChildTrainingStatus for this child: 0 at home,
      1 in training, 2 a trained adult, 3 adopted into a Hearthfire house.
      -1 when it cannot be read. Found by NAME, as everywhere else, because
      FMR shifts its arrays when a child is removed. }
    _JSW_BB_Storage fmr = ResolveStorage()
    If fmr == None
        Return -1
    EndIf
    String[] names = fmr.PlayerChildName
    Int[] status = fmr.PlayerChildTrainingStatus
    If !names || !status
        Return -1
    EndIf
    Int i = names.Find(JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", ""))
    If i < 0 || i >= status.Length
        Return -1
    EndIf
    Return status[i]
EndFunction

Bool Function WeGrowThem(Int aiIdx) Global
    { Whether reaching adult gives this child an adult body from us.

      A child we spawned, always. A child Fertility Mode spawned, only while
      FMR still has them at home (status 0): one in training or trained is
      becoming an adult FMR's own way and gets their adult from it, and one FMR
      gave to a Hearthfire house is held by that house's adoption quest, which
      would be left pointing at a deleted child. Unreadable status is a no -
      a second adult for a child FMR is training is worse than a late one.
      Never one whose fertility mod runs the childhood.

      AN ADOPTED CHILD, YES - as far as this goes. They are persistent NPCs,
      often a quest's, so whether they can be replaced is decided at the
      moment of growing up, not here: see HeldElsewhere. A child Hearthfire
      adopted stays a child for good, because Hearthfire never lets go. }
    If SourceOwnsGrowth(ChildSource(aiIdx))
        Return False
    EndIf
    If IsAdopted(aiIdx)
        Return True
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".ourSpawn", 0) == 1
        Return True
    EndIf
    If ChildSource(aiIdx) != SRC_FMR()
        Return False
    EndIf
    Return FmrTrainingStatus(aiIdx) == 0
EndFunction

Bool Function HeldElsewhere(Int aiIdx, Actor akKid) Global
    { Whether a quest other than ours, SeverActions' or SkyrimNet's has this
      adopted child in one of its aliases right now.

      WHY IT MATTERS: growing up disables the child and puts a new actor in
      their place. A quest holding the child - Hearthfire's family, a base-game
      quest, another mod's - would be left pointing at a disabled body. Those
      three are exempt because they hold children Kinship already grows up
      every day (a companion, a home, a conversation), and treating an adopted
      child differently there would only make them wait for no reason.

      Hearthfire holds the children it adopted for as long as the save lasts,
      so they never pass this and stay children, which is the intent: Hearthfire's
      family life is built around them. A quest that holds a child only for a
      while - a scene, a world interaction - just delays growing up.

      Says who is holding them once each time that changes, not every sweep. }
    String held = SNKin_Native.QuestsHolding(akKid)
    String others = ""
    Int start = 0
    Int len = StringUtil.GetLength(held)
    While start < len
        Int comma = StringUtil.Find(held, ",", start)
        If comma < 0
            comma = len
        EndIf
        String entry = StringUtil.Substring(held, start, comma - start)
        If !TrustedHolder(entry)
            If others != ""
                others += ", "
            EndIf
            others += entry
        EndIf
        start = comma + 1
    EndWhile

    String heldKey = "child." + aiIdx + ".growHeldBy"
    If others != JsonUtil.GetStringValue(StoreFile(), heldKey, "")
        JsonUtil.SetStringValue(StoreFile(), heldKey, others)
        JsonUtil.Save(StoreFile())
        String nm = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?")
        If others == ""
            Diag(LOG_INFO(), nm + " is no longer held by another quest and grows up now.")
        ElseIf StringUtil.Find(others, "|BYOHRelationshipAdoption") >= 0
            Diag(LOG_INFO(), nm + " is Hearthfire's adopted child, so they keep their child's body (" + others + ").")
        Else
            Diag(LOG_INFO(), nm + " waits to grow up: a quest still has them (" + others + ").")
        EndIf
    EndIf
    Return others != ""
EndFunction

Bool Function TrustedHolder(String asEntry) Global
    { "Plugin.esp|EditorID" from QuestsHolding: ours, SeverActions', or
      SkyrimNet's own or one of its integrations. }
    String plugin = asEntry
    Int bar = StringUtil.Find(asEntry, "|")
    If bar >= 0
        plugin = StringUtil.Substring(asEntry, 0, bar)
    EndIf
    Return StringUtil.Find(plugin, "SNKin_Integration") == 0 \
        || StringUtil.Find(plugin, "SeverActions") == 0 \
        || StringUtil.Find(plugin, "SkyrimNet") == 0
EndFunction

Function GrowUpFailed(Int aiIdx, String asWhy) Global
    { Gives up on this child's adult body, says why, and leaves them as they
      are - still an adult in the record, as before growing up existed. }
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 0)
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".growFailed", 1)
    JsonUtil.Save(StoreFile())
    Diag(LOG_WARN(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
        " reached adult but could not be given an adult body: " + asWhy)
EndFunction

Actor Function GrowUp(Int aiIdx, Actor akKid) Global
    { Replaces a grown child's child body with an adult one that looks like
      them, and makes the two the same person. Returns the adult, or None. }
    String f = StoreFile()
    String nm = JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "")
    If akKid == None
        Return None
    EndIf
    Int slotIdx = JsonUtil.GetIntValue(f, "child." + aiIdx + ".grownSlot", -1)
    If slotIdx < 0
        slotIdx = FreeGrownSlot()
    EndIf
    ; A FULL POOL WAITS FOR NOBODY. A body that has not lain the full ten days
    ; gives up its slot now rather than leave a living child without an adult
    ; body - provided it is not in front of the player.
    If slotIdx < 0 && ReleaseDeadGrownSlots(True) > 0
        slotIdx = FreeGrownSlot()
    EndIf
    If slotIdx < 0
        GrowUpFailed(aiIdx, "all " + GROWN_SLOTS() + " adult slots are in use.")
        Return None
    EndIf
    ActorBase slot = GrownSlotBase(slotIdx)
    If slot == None
        GrowUpFailed(aiIdx, "SNKin_Integration.esp has no adult slots - an older plugin is loaded.")
        Return None
    EndIf
    Int sex = ChildSex(aiIdx)
    Actor mum = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + aiIdx + ".motherId", 0)) as Actor
    Actor dad = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + aiIdx + ".fatherId", 0)) as Actor
    Race grownRace = SNKin_Native.GrownRaceFor(akKid.GetRace(), mum, dad, sex)
    If grownRace == None
        GrowUpFailed(aiIdx, "no adult race for " + akKid.GetRace().GetName() + \
            " (or SkyrimNetKinship.dll is missing).")
        Return None
    EndIf
    ; THE SEED IS THE CHILD'S REFERENCE, so a retry picks the same face.
    String plan = SNKin_Native.PlanGrownLook(akKid, grownRace, sex, akKid.GetFormID())
    If plan == ""
        GrowUpFailed(aiIdx, "their looks could not be read - see SkyrimNetKinship.log.")
        Return None
    EndIf
    plan = WithGrownBuild(aiIdx, plan)
    String styled = SNKin_Native.WithHairStyle(slot, plan)
    If styled != ""
        plan = styled
    EndIf
    If !SNKin_Native.ApplyGrownLook(slot, plan)
        GrowUpFailed(aiIdx, "the adult look could not be applied - see SkyrimNetKinship.log.")
        Return None
    EndIf
    Diag(LOG_INFO(), nm + " grows up: " + plan)

    JsonUtil.SetIntValue(f, "grownSlot." + slotIdx, aiIdx + 1)
    JsonUtil.SetIntValue(f, "child." + aiIdx + ".grownSlot", slotIdx)
    JsonUtil.SetStringValue(f, "child." + aiIdx + ".grownLook", plan)
    JsonUtil.Save(f)
    ; The child's UUID must be on record before the child is gone.
    CaptureUuid(aiIdx, akKid)

    ; PLACED DISABLED AT THE PLAYER, THEN MOVED. PlaceAtMe needs a loaded cell
    ; and the child may be anywhere; MoveTo does not.
    Actor adult = Game.GetPlayer().PlaceAtMe(slot, 1, True, True) as Actor
    If adult == None
        JsonUtil.SetIntValue(f, "grownSlot." + slotIdx, 0)
        JsonUtil.SetIntValue(f, "child." + aiIdx + ".grownSlot", -1)
        GrowUpFailed(aiIdx, "PlaceAtMe returned nothing.")
        Return None
    EndIf
    adult.MoveTo(akKid)
    If nm != ""
        adult.SetDisplayName(nm, True)
    EndIf
    adult.Enable()
    adult.MakePlayerFriend()
    If mum != None
        adult.SetRelationshipRank(mum, 2)
        mum.SetRelationshipRank(adult, 2)
    EndIf
    If dad != None
        adult.SetRelationshipRank(dad, 2)
        dad.SetRelationshipRank(adult, 2)
    EndIf
    StorageUtil.SetIntValue(adult, "SNKin_OurSpawn", 1)
    ; The size baseline was the child body's (0.8 for Fertility Mode's), and
    ; would shrink the adult. Measured again from the adult.
    JsonUtil.SetFloatValue(f, "child." + aiIdx + ".baseScale", 0.0)
    JsonUtil.Save(f)

    UnpinFromHome(akKid)
    ; refId, the prior-UUID ledger, binding, marking, SkyrimNet's succession
    ; and the SNKin_ChildGrewUp event.
    RecordSuccession(aiIdx, adult)
    ; A FRESH ACTOR MAY HAVE NO SKYRIMNET UUID YET, and then RecordSuccession
    ; could not declare the pair. One short wait and the per-load catch-up's
    ; own logic, rather than leaving it to the next load.
    If JsonUtil.GetStringValue(f, "child." + aiIdx + ".uuid", "") == ""
        Utility.Wait(2.0)
        DeclareSuccessions()
        If JsonUtil.GetStringValue(f, "child." + aiIdx + ".uuid", "") == ""
            Diag(LOG_WARN(), nm + ": SkyrimNet has no UUID for the adult yet; " + \
                "their childhood is linked on the next load.")
        EndIf
    EndIf
    InheritHome(adult, mum)
    akKid.Disable()
    akKid.Delete()
    SendChildHome(aiIdx)

    JsonUtil.SetIntValue(f, "child." + aiIdx + ".growPending", 0)
    JsonUtil.SetIntValue(f, "child." + aiIdx + ".grownUp", 1)
    JsonUtil.Save(f)
    ; THE COMING OF AGE IS AN EVENT. The bio SkyrimNet wrote during childhood
    ; carries over with the identity and still calls them a child; the bio's
    ; grown-up line corrects that on every render, and this puts the day
    ; itself in their history for memories and SkyrimNet's own bio updates.
    AnnounceGrownUp(aiIdx, adult)
    Diag(LOG_INFO(), nm + " has grown up into an adult body (slot " + slotIdx + ", " + \
        grownRace.GetName() + ").")
    Debug.Notification(nm + " has grown up.")
    Return adult
EndFunction

String Function WithGrownBuild(Int aiIdx, String asPlan) Global
    { A grown child's build is their parents', not the face preset's: the
      average weight of the parents this mod knows, written into the look
      plan once so it never shifts when a parent's does. A plan that already
      has one is returned unchanged. }
    If StringUtil.Find(asPlan, ";weight=") >= 0
        Return asPlan
    EndIf
    String f = StoreFile()
    Float total = 0.0
    Int n = 0
    Actor mum = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + aiIdx + ".motherId", 0)) as Actor
    Actor dad = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + aiIdx + ".fatherId", 0)) as Actor
    If mum != None && mum.GetLeveledActorBase() != None
        total += mum.GetLeveledActorBase().GetWeight()
        n += 1
    EndIf
    If dad != None && dad.GetLeveledActorBase() != None
        total += dad.GetLeveledActorBase().GetWeight()
        n += 1
    EndIf
    Int weight = 50
    If n > 0
        weight = Math.Floor(total / n + 0.5)
    EndIf
    Diag(LOG_INFO(), JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "?") + \
        " takes their parents' build: weight " + weight + " from " + n + " parent(s).")
    Return asPlan + ";weight=" + weight
EndFunction

Function AnnounceGrownUp(Int aiIdx, Actor akAdult) Global
    { Tells SkyrimNet, once per child, that they have grown up: a persistent
      event for their history, then a rewrite of their own bio. The bio
      SkyrimNet wrote during childhood carries over with the identity and its
      summary still calls them a child; the prompt's grown-up line corrects
      the conversation but not that stored text. }
    String f = StoreFile()
    If akAdult == None || JsonUtil.GetIntValue(f, "child." + aiIdx + ".grownAnnounced", 0) == 1
        Return
    EndIf
    String nm = JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "")
    If nm != ""
        SkyrimNetApi.RegisterPersistentEvent(nm + " has grown up and is an adult now, no longer a child.", akAdult)
    EndIf
    JsonUtil.SetIntValue(f, "child." + aiIdx + ".grownAnnounced", 1)
    JsonUtil.Save(f)
    Int h = ModEvent.Create("SNKin_RefreshBio")
    If h
        ModEvent.PushForm(h, akAdult)
        ModEvent.Send(h)
    EndIf
EndFunction

Function TakeSavedStore() Global
    { THE STORE TRAVELS WITH THE SAVE. The DLL keeps a copy of the store in the
      co-save and writes it back over the file while a save loads, so loading
      an earlier save - after a crash, or to look at something - brings the
      records back to that point with the world. JsonUtil caches a file it has
      read, so its copy from the last session is dropped unsaved, and the next
      read takes the restored file. A save made before this existed has no
      copy, and the file is used as it was. }
    String restored = SNKin_Native.SavedStoreName()
    If restored == ""
        Return
    EndIf
    JsonUtil.Unload(restored, False)
    Diag(LOG_INFO(), "Records restored from this save (" + restored + ").")
EndFunction

Function RepairRewoundGrowUps() Global
    { A GROWING UP THIS SAVE NEVER SAW. Saves made before the store travelled
      with them can be older than the store: a reload after a crash brought
      back a world where a child had not grown up yet, while the store still
      said they had. Their adult was never placed in this save, so their record
      pointed at a reference that does not exist - or, once another child grew
      up and the game reused that reference id, at someone else's adult.

      Told apart by the slot: a real grown adult is placed from their own
      slot. When the recorded reference is not, and the child body from before
      is still in this save, the growing up is undone - slot freed, reference
      and SkyrimNet identity handed back to the child - and they grow up again
      on the next sweep. With no child body either, nothing is touched. }
    String f = StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")
    Int undone = 0
    Int i = 0
    While i < n
        Int s = JsonUtil.GetIntValue(f, "child." + i + ".grownSlot", -1)
        If s >= 0 && JsonUtil.GetIntValue(f, "child." + i + ".grownUp", 0) == 1
            ActorBase slot = GrownSlotBase(s)
            Actor adult = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + i + ".refId", 0)) as Actor
            If slot != None && (adult == None || adult.GetActorBase() != slot)
                String nm = JsonUtil.GetStringValue(f, "child." + i + ".name", "?")
                Int k = JsonUtil.IntListCount(f, "child." + i + ".priorRefs")
                Actor kid = None
                If k > 0
                    kid = Game.GetFormEx(JsonUtil.IntListGet(f, "child." + i + ".priorRefs", k - 1)) as Actor
                EndIf
                If kid != None && !kid.IsDeleted() && kid.GetRace() != None && kid.GetRace().IsChildRace()
                    UndoGrowUp(i, s, kid)
                    undone += 1
                Else
                    Diag(LOG_WARN(), nm + " is recorded as grown up (slot " + s + "), but this save has " + \
                        "neither their adult nor their child body. Left as it is.")
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    If undone == 0
        Return
    EndIf
    ; The adults who really are here keep their own reference: one whose id
    ; was bound to an undone child is bound back to them.
    i = 0
    While i < n
        Int s = JsonUtil.GetIntValue(f, "child." + i + ".grownSlot", -1)
        If s >= 0 && JsonUtil.GetIntValue(f, "child." + i + ".grownUp", 0) == 1
            Actor adult = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + i + ".refId", 0)) as Actor
            If adult != None && adult.GetActorBase() == GrownSlotBase(s) && \
                    JsonUtil.GetIntValue(f, "ref." + adult.GetFormID() + ".child", -1) != i
                JsonUtil.UnsetIntValue(f, "ref." + adult.GetFormID() + ".child")
                BindChildRef(adult, i)
                MarkChildActor(adult, i)
                Diag(LOG_INFO(), JsonUtil.GetStringValue(f, "child." + i + ".name", "?") + \
                    "'s adult is bound back to them.")
            EndIf
        EndIf
        i += 1
    EndWhile
    JsonUtil.Save(f)
EndFunction

Function UndoGrowUp(Int aiIdx, Int aiSlot, Actor akKid) Global
    { Hands a child whose growing up this save never saw back their child
      body, so they grow up again. See RepairRewoundGrowUps. }
    String f = StoreFile()
    String c = "child." + aiIdx + "."
    String nm = JsonUtil.GetStringValue(f, c + "name", "?")
    Int wrongRef = JsonUtil.GetIntValue(f, c + "refId", 0)
    If JsonUtil.GetIntValue(f, "grownSlot." + aiSlot, 0) == aiIdx + 1
        JsonUtil.SetIntValue(f, "grownSlot." + aiSlot, 0)
    EndIf
    JsonUtil.SetIntValue(f, c + "grownSlot", -1)
    JsonUtil.SetIntValue(f, c + "grownUp", 0)
    JsonUtil.SetIntValue(f, c + "grownAnnounced", 0)
    JsonUtil.SetIntValue(f, c + "growPending", 0)
    JsonUtil.SetIntValue(f, c + "growFailed", 0)
    JsonUtil.UnsetStringValue(f, c + "grownLook")
    ; Measured again from the child body.
    JsonUtil.SetFloatValue(f, c + "baseScale", 0.0)

    ; The reference and the SkyrimNet identity go back to the child's.
    If JsonUtil.GetIntValue(f, "ref." + wrongRef + ".child", -1) == aiIdx
        JsonUtil.UnsetIntValue(f, "ref." + wrongRef + ".child")
    EndIf
    JsonUtil.IntListRemove(f, c + "priorRefs", akKid.GetFormID(), True)
    JsonUtil.SetIntValue(f, c + "refId", akKid.GetFormID())
    Int u = JsonUtil.StringListCount(f, c + "priorUuids")
    If u > 0
        JsonUtil.SetStringValue(f, c + "uuid", JsonUtil.StringListGet(f, c + "priorUuids", u - 1))
        JsonUtil.StringListRemoveAt(f, c + "priorUuids", u - 1)
        If JsonUtil.GetIntValue(f, c + "succDeclared", 0) > u - 1
            JsonUtil.SetIntValue(f, c + "succDeclared", u - 1)
        EndIf
    EndIf
    JsonUtil.SetIntValue(f, "ref." + akKid.GetFormID() + ".child", aiIdx)
    JsonUtil.Save(f)
    MarkChildActor(akKid, aiIdx)
    Diag(LOG_WARN(), nm + " grew up after the point this save was made, and this save still has " + \
        "their child body: the growing up is undone (slot " + aiSlot + " freed) and happens again shortly.")
EndFunction

Int Function ReleaseDeadGrownSlots(Bool abAnyAge) Global
    { FREES THE SLOT OF A GROWN CHILD WHO DIED, so the pool refills. Returns how
      many were freed.

      The body goes with the slot, and has to: it was placed from the slot's
      record, so it would wear the face of whoever is given the slot next. A
      body is therefore only removed where the player cannot see it happen, and
      only after it has lain dead for GROWN_RELEASE_DAYS - long enough to have
      been mourned and looted. abAnyAge skips the wait, for a full pool.

      The day of death is the day a sweep first finds them dead, and a child
      found alive again (a resurrection) has it cleared. Only the adult placed
      from the slot counts: a record whose reference is not theirs is
      RepairRewoundGrowUps' to put right, not this. }
    String f = StoreFile()
    Float now = Utility.GetCurrentGameTime()
    Int freed = 0
    Bool dirty = False
    Int s = 0
    While s < GROWN_SLOTS()
        Int owner = JsonUtil.GetIntValue(f, "grownSlot." + s, 0)
        If owner > 0
            String c = "child." + (owner - 1) + "."
            Actor adult = Game.GetFormEx(JsonUtil.GetIntValue(f, c + "refId", 0)) as Actor
            ActorBase slot = GrownSlotBase(s)
            Float diedAt = JsonUtil.GetFloatValue(f, c + "grownDiedAt", 0.0)
            If adult != None && slot != None && adult.GetActorBase() == slot
                If adult.IsDead()
                    If diedAt <= 0.0
                        diedAt = now
                        JsonUtil.SetFloatValue(f, c + "grownDiedAt", now)
                        dirty = True
                    EndIf
                    If !adult.Is3DLoaded() && (abAnyAge || now - diedAt >= GROWN_RELEASE_DAYS())
                        ReleaseGrownSlot(owner - 1, s, adult)
                        freed += 1
                    EndIf
                ElseIf diedAt > 0.0
                    JsonUtil.UnsetFloatValue(f, c + "grownDiedAt")
                    dirty = True
                EndIf
            EndIf
        EndIf
        s += 1
    EndWhile
    If dirty
        JsonUtil.Save(f)
    EndIf
    Return freed
EndFunction

Function ReleaseGrownSlot(Int aiIdx, Int aiSlot, Actor akAdult) Global
    { Removes a dead grown child's body and gives their slot back. Their record
      stays - they are still the player's child, and SkyrimNet keeps what it
      remembers of them. See ReleaseDeadGrownSlots. }
    String f = StoreFile()
    String c = "child." + aiIdx + "."
    Int rid = akAdult.GetFormID()
    akAdult.Disable()
    akAdult.Delete()
    SNKin_Native.ForgetGrownLook(GrownSlotBase(aiSlot))
    JsonUtil.SetIntValue(f, "grownSlot." + aiSlot, 0)
    JsonUtil.SetIntValue(f, c + "grownSlot", -1)
    JsonUtil.UnsetStringValue(f, c + "grownLook")
    JsonUtil.UnsetFloatValue(f, c + "grownDiedAt")
    JsonUtil.SetIntValue(f, c + "grownReleased", 1)
    ; THE GAME HANDS A DELETED REFERENCE'S ID TO THE NEXT THING IT PLACES, and
    ; whatever that was would be taken for this child. So the binding goes, and
    ; the record points at -1: never a reference, and not the 0 that means "no
    ; body yet", which would have a child body spawned for them.
    If JsonUtil.GetIntValue(f, "ref." + rid + ".child", -1) == aiIdx
        JsonUtil.UnsetIntValue(f, "ref." + rid + ".child")
    EndIf
    JsonUtil.SetIntValue(f, c + "refId", -1)
    JsonUtil.Save(f)
    Diag(LOG_INFO(), JsonUtil.GetStringValue(f, c + "name", "?") + " died and their body is gone: " + \
        "adult slot " + aiSlot + " is free again.")
EndFunction

Function ReapplyGrownLooks() Global
    { Writes every grown child's look back onto their slot after a load, and
      brings the adult in line with it. Also announces any grown child from
      before AnnounceGrownUp existed. }
    String f = StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")
    Int done = 0
    Int i = 0
    While i < n
        Int s = JsonUtil.GetIntValue(f, "child." + i + ".grownSlot", -1)
        String plan = JsonUtil.GetStringValue(f, "child." + i + ".grownLook", "")
        If s >= 0 && plan != ""
            ActorBase slot = GrownSlotBase(s)
            String built = WithGrownBuild(i, plan)
            ; Adults grown before hair styles came from hair mods get one now.
            String styled = SNKin_Native.WithHairStyle(slot, built)
            If styled != ""
                built = styled
            EndIf
            If built != plan
                plan = built
                JsonUtil.SetStringValue(f, "child." + i + ".grownLook", plan)
                JsonUtil.Save(f)
            EndIf
            If slot != None && SNKin_Native.ApplyGrownLook(slot, plan)
                Actor a = Game.GetFormEx(JsonUtil.GetIntValue(f, "child." + i + ".refId", 0)) as Actor
                If a != None
                    SNKin_Native.RefreshGrownBody(a)
                    If JsonUtil.GetIntValue(f, "child." + i + ".grownUp", 0) == 1
                        AnnounceGrownUp(i, a)
                    EndIf
                EndIf
                done += 1
            Else
                Diag(LOG_WARN(), "Could not re-apply the grown look of " + \
                    JsonUtil.GetStringValue(f, "child." + i + ".name", "?") + " (slot " + s + ").")
            EndIf
        EndIf
        i += 1
    EndWhile
    If done > 0
        Diag(LOG_INFO(), "Re-applied the grown look of " + done + " adult(s).")
    EndIf
EndFunction

Bool Function StageScalingEnabled() Global
    ; SEPARATE FROM kinStagesEnabled, deliberately. The record layer is exact
    ; and the visual trick is a compromise; someone who finds a child clipping
    ; into a chair intolerable should be able to drop the size and keep the
    ; stages, without giving up the parentage the stages feed.
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinStageScaling", False)
EndFunction

Float Function ScaleForStage(Int aiStage) Global
    ; ONLY THE THREE STAGES THAT SHARE A BODY ARE SCALED.
    ;
    ; Newborn and infant return 1.0 because there is no actor to scale - FMR
    ; carries a baby ITEM, not a reference - and faking one at 0.3 would be a
    ; doll with broken collision, worse than the honest absence.
    ;
    ; Adult returns 1.0 because it is the restore path. A child who grows up
    ; must come back to full size, and FMR's SummonAdultChild can re-use the
    ; same reference - a 0.82 left behind would be a permanently stunted adult.
    If aiStage == 2
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinScaleToddler", 0.82)
    ElseIf aiStage == 3
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinScaleChild", 1.0)
    ElseIf aiStage == 4
        Return SkyrimNetApi.GetConfigFloat(CFG(), "kinScaleAdolescent", 1.25)
    EndIf
    Return 1.0
EndFunction

Float Function HeightVariance(Int aiIdx) Global
    { This child's personal height multiplier. 1.0 until something sets it.

      NOTHING WRITES THIS YET, and it is here anyway because of what it costs
      later if it is not. Real children of one age are not one height, and the
      obvious next step is a small per-child multiplier so a roster does not
      look like a rank of clones.

      Reserved now because the shape of the final scale is the whole question.
      Multiplicative rather than additive means a tall toddler is still tall as
      an adolescent AND as an adult - stage 5's base is 1.0, so an adult's size
      becomes exactly their variance and adult height variation falls out of
      this for free. Retrofitting that later would mean revisiting every scale
      already written; reading a default now costs one lookup. }
    Float v = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".scaleVar", 1.0)
    If v <= 0.0
        Return 1.0
    EndIf
    Return v
EndFunction

Function ApplyStageScale(Int aiIdx, Actor akKid, Int aiStage) Global
    { Sizes a child's actor to its stage, and puts it back when switched off. }
    If akKid == None
        Return
    EndIf
    ; HANDS OFF A CHILD SOMEBODY ELSE IS GROWING. Beeing Female grows children
    ; by scale on a clock of its own - the same technique, running already - so
    ; writing our own scale here would be two systems fighting over one value
    ; every sweep, and whichever wrote last would win. Its stages are better
    ; served by leaving them alone than by being reproduced.
    If SourceOwnsGrowth(ChildSource(aiIdx))
        Return
    EndIf
    String f = StoreFile()

    ; THE BASELINE IS WRITE-ONCE, and that is what stops it compounding. Read
    ; the actor's own scale before we have ever touched it and keep it; every
    ; later size is computed from that stored value rather than from whatever
    ; we left behind last sweep. 0.0 means "never scaled this child", which is
    ; also the flag the restore path below tests.
    Float base = JsonUtil.GetFloatValue(f, "child." + aiIdx + ".baseScale", 0.0)

    If !StagesEnabled() || !StageScalingEnabled()
        ; SWITCHED OFF MEANS PUT IT BACK. Leaving a shrunken actor behind after
        ; the feature is disabled would be a permanent change made by a setting
        ; that is no longer on - the user would have no way to connect the two.
        If base > 0.0
            If Math.Abs(akKid.GetScale() - base) > 0.01
                akKid.SetScale(base)
            EndIf
            ; THE BASELINE IS KEPT, NOT CLEARED. Clearing it meant the next
            ; enable had to re-measure - and re-measuring races the SetScale
            ; just issued above, so a baseline could be captured while a stage
            ; scale was still applied and then compound. Measured: Titus's
            ; baseline drifted 0.80 -> 0.64 across one off/on cycle.
            ;
            ; A baseline that is already known is always better than one
            ; measured again, because it was taken before anything touched the
            ; actor.
        EndIf
        Return
    EndIf

    If base <= 0.0
        base = akKid.GetScale()
        If base <= 0.0
            base = 1.0
        EndIf
        JsonUtil.SetFloatValue(f, "child." + aiIdx + ".baseScale", base)
        JsonUtil.Save(f)
    EndIf

    Float want = base * ScaleForStage(aiStage) * HeightVariance(aiIdx)

    ; A FLOOR AND A CEILING, because these are user-editable numbers and the
    ; failure is not symmetrical with the mistake. A typo of 0.082 for 0.82
    ; produces an actor that cannot path, cannot use furniture and may not be
    ; clickable - unrecoverable without editing the store by hand.
    If want < 0.5
        want = 0.5
    ElseIf want > 1.5
        want = 1.5
    EndIf

    ; IDEMPOTENT, which matters because this runs on every child every sweep.
    ; Comparing floats with an epsilon rather than for equality: GetScale
    ; returns what the engine stored, not the bits we sent it.
    If Math.Abs(akKid.GetScale() - want) > 0.01
        akKid.SetScale(want)
        ; SHOWS THE ARITHMETIC, NOT JUST THE ANSWER, and at INFO rather than
        ; DEBUG so it is visible by default.
        ;
        ; THE SETTING IS A RATIO, NOT A SIZE, and nothing said so until a child
        ; visibly shrank further than the number implied. Fertility Mode's child
        ; actors are natively 0.8 - that is the base object's own scale - so a
        ; toddler factor of 0.82 lands at 0.66, a third smaller than normal
        ; rather than the fifth the number reads like.
        ;
        ; The ratio is deliberate: it is what lets this work with any mod that
        ; sizes children differently, and "child" pinned at 1.00 means untouched
        ; whatever untouched happens to be. But an effective value nobody can
        ; see is a setting nobody can tune, so it is spelled out here.
        Diag(LOG_INFO(), JsonUtil.GetStringValue(f, "child." + aiIdx + ".name", "?") + \
            " scaled to " + want + " as " + StageName(aiStage) + \
            " (normal size " + base + " x " + ScaleForStage(aiStage) + ").")
    EndIf
EndFunction

; ---------------------------------------------------------------------------
; THE BABY ITEM
;
; Fertility Mode hands the mother a baby ARMOR at birth and spawns a child NPC
; when it has been worn for BabyDuration - ten game days by default. That is
; FMR's whole childhood: item, wait, child.
;
; Life stages are a DIFFERENT childhood, and the two cannot both be true. Left
; alone, FMR matures the child on day ten while this mod still has it recorded
; as an infant, and the player is then looking at a walking child whose own bio
; calls it a newborn.
;
; So opting into stages takes the item. Verified against FMR's source rather
; than assumed - _JSW_BB_HandlerQuestAliasScript.CheckBabyGrowth gates the
; entire spawn on
;
;     if (baby && ((now - Storage.BabyAdded[i]) as int) >= BabyDuration...)
;
; where `baby` is whichever BirthBabyRace armor was found IN THE INVENTORY. No
; item, no spawn. The EventLock it takes on entry is released unconditionally
; at the end of the function, so an early exit down that path cannot wedge FMR.
;
; THIS CANNOT BE UNDONE, and that is the whole reason it is a separate opt-in
; rather than something kinStagesEnabled implies. Turning stages back off later
; does not hand the baby back: the item is gone and FMR's clock is cleared.
; The setting is worded to say so.
; ---------------------------------------------------------------------------

Bool Function ConfiscateEnabled() Global
    Return SkyrimNetApi.GetConfigBool(CFG(), "kinStageConfiscate", False)
EndFunction

Int Function TakeItems(Actor akMother, Form[] akKinds) Global
    { Removes every item of these kinds from the mother, silently. The count. }
    Int taken = 0
    Int n = akKinds.Length
    While n > 0
        n -= 1
        If akKinds[n] != None
            Int held = akMother.GetItemCount(akKinds[n])
            If held > 0
                akMother.RemoveItem(akKinds[n], held, True)
                taken += held
            EndIf
        EndIf
    EndWhile
    Return taken
EndFunction

Int Function TakeBabyItem(Int aiIdx) Global
    { Removes FMR's baby armor from this child's mother and stops its clock.

      1 - TAKEN. We cleared FMR's clock, so FMR will never spawn this child.
          That is a debt: whoever stops the other mod's childhood owes the
          child a body. RefreshChildStage reads this as ownership for exactly
          that reason.
      2 - there was never anything to take, stop asking. FMR is not tracking
          the mother, or her clock was already zero - either way we did not
          stop anything and are not on the hook for a body.
      0 - not knowable yet; ask again next sweep.

      THE SUCCESS PATH USED TO RETURN 2, which made "we took it" and "there was
      nothing to take" the same answer and lost the distinction this contract
      was written to record. Nothing read the value beyond `!= 0` at the time,
      so it went unnoticed until the spawn gate needed to tell them apart. }
    _JSW_BB_Storage store = ResolveStorage()
    If store == None
        Return 2
    EndIf

    Int motherId = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".motherId", 0)
    If motherId == 0
        ; NOT "nothing to take" - a tied birth records its mother later, and
        ; answering 2 here would close the question before it was asked.
        Return 0
    EndIf
    Actor mother = Game.GetFormEx(motherId) as Actor
    If mother == None
        Return 0
    EndIf

    ; ONE ARRAY, ONE CONVENTION. Every FMR call site indexes BabyAdded by
    ; TrackedActors.Find - the player included - so the +1 on BabyAdded's
    ; length is slack rather than a second convention to guess at. Getting this
    ; wrong would zero a DIFFERENT mother's clock, which is why it was read out
    ; of FMR's source instead of inferred from the array sizes.
    Int mi = store.TrackedActors.Find(mother)
    If mi < 0
        ; FMR is not tracking her at all, so there is no timer to stop.
        Return 2
    EndIf
    Float[] added = store.BabyAdded
    If mi >= added.Length || added[mi] <= 0.0
        ; NOT YET IS NOT THE SAME AS NEVER.
        ;
        ; The labour event fires as labour BEGINS - _JSW_BB_BirthEffect
        ; dispatches it - while GiveBirth hands over the item afterwards. A
        ; claimed birth therefore reaches this within the same sweep as the
        ; event, before BabyAdded has been stamped, and answering "nothing to
        ; take" there would close the question permanently one moment before
        ; the answer arrived.
        ;
        ; A day of grace covers that gap with room to spare. Past it, a zero
        ; genuinely means no item: Fertility Mode only stamps BabyAdded in its
        ; baby-item birth mode, and on the soul-gem and do-nothing settings
        ; there is no item in play for any birth at all.
        Float born = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".born", 0.0)
        If born > 0.0 && (Utility.GetCurrentGameTime() - born) < 1.0
            Return 0
        EndIf
        Return 2
    EndIf

    ; THE ITEM HAS TO PLAUSIBLY BE THIS CHILD'S.
    ;
    ; BabyAdded is indexed by MOTHER, not by child, so it holds whatever she is
    ; carrying NOW - which is not necessarily the pregnancy this record came
    ; from. A tied birth answers 0 above while its mother is unknown and keeps
    ; asking every sweep; resolve that mother by hand while a LATER pregnancy
    ; is in flight and, without this, we would take the new baby's item and
    ; stamp the outcome on the older child. That ends a childhood which was
    ; never this record's to end, and the later birth - claimed properly at its
    ; own labour - would get a body of its own regardless. Two bodies, one
    ; item.
    ;
    ; THE STAMP IS THE TEST. Fertility Mode writes BabyAdded as it hands the
    ; item over, so for a birth we claimed at labour it lands within moments of
    ; `born`. Only a LATER stamp is suspicious:
    ;
    ;   claimed at labour     added - born  ~= 0        take it
    ;   adopted in flight     added - born  <  0        take it; born is when
    ;                                                   we adopted, the item is
    ;                                                   days older
    ;   a different pregnancy added - born  >> 0        leave it alone
    ;
    ; Two days rather than one. A later pregnancy is weeks away by definition -
    ; there is no value between one day and a fortnight that separates these
    ; cases differently - so the wider window costs nothing and absorbs any
    ; game-time jump between labour and the handover.
    Float ownBorn = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".born", 0.0)
    If ownBorn > 0.0 && (added[mi] - ownBorn) > 2.0
        Diag(LOG_WARN(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
            " was not confiscated for: " + mother.GetDisplayName() + " is carrying a baby " + \
            "item stamped " + (added[mi] - ownBorn) + " days AFTER that child was recorded, " + \
            "so it belongs to a later pregnancy. Leaving it for the birth that owns it.")
        Return 2
    EndIf

    ; Papyrus arrays are references, so this writes through to FMR's storage
    ; exactly as its own `Storage.BabyAdded[index] = 0.0` does.
    Int taken = 0
    If FmPlus()
        ; FM+ DECLARES THE LIST AS Form[], where FMR has Armor[]. Read as FMR's
        ; type, the list can fail to arrive at all, and then no baby item is
        ; taken and FM+ raises a second child of its own.
        taken = TakeItems(mother, SNKin_Native.FmForms("BirthBabyRace"))
    Else
        Armor[] kinds = store.BirthBabyRace
        Int n = kinds.Length
        While n > 0
            n -= 1
            If kinds[n] != None
                Int held = mother.GetItemCount(kinds[n])
                If held > 0
                    ; Silent. A birth is not a pickpocketing, and the corner
                    ; message would fire for a mother on the far side of Skyrim.
                    mother.RemoveItem(kinds[n], held, True)
                    taken += held
                EndIf
            EndIf
        EndWhile
    EndIf

    String nm = JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?")
    Float babyWindow = BabyDurationDays()
    If babyWindow <= 0.0
        babyWindow = 14.0
    EndIf

    ; `taken` WAS COUNTED AND NEVER READ, AND THAT COST A BIRTH.
    ;
    ; Removing nothing still zeroed the clock, still logged "Took Fertility
    ; Mode's baby item", still returned 1 - and CheckBabyItem then wrote
    ; babyTaken and never asked again. Measured: Lisette delivered at game time
    ; 234.2651, this ran at 234.2859 and reported success, and Fertility Mode
    ; matured the baby itself at 244.3550 - 10.09 days, its BabyDuration to the
    ; hour, counted from the birth. The player got FMR's naming prompt for a
    ; child this mod had already named.
    ;
    ; The item cannot have been in her inventory when we looked: FMR gates the
    ; whole spawn on finding one, so reaching its prompt proves it was there at
    ; day ten. Fertility Mode stamps BabyAdded as labour BEGINS and hands the
    ; armor over in GiveBirth afterwards, so a claim that lands between the two
    ; sees a stamped clock and an empty inventory - zeroes a clock FMR then
    ; re-stamps, and takes nothing.
    If taken == 0
        If ownBorn > 0.0 && (Utility.GetCurrentGameTime() - ownBorn) < babyWindow
            ; ASK AGAIN NEXT SWEEP RATHER THAN CLAIMING THE FIELD. And do NOT
            ; zero the clock on the way out: while the item is still to come,
            ; that clock is the only thing that tells us the birth is real, and
            ; zeroing it is what made the failure invisible.
            Diag(LOG_DEBUG(), nm + ": " + mother.GetDisplayName() + " is not carrying " + \
                "the baby item yet - Fertility Mode stamps its clock at labour and " + \
                "hands the item over afterwards. Asking again next sweep.")
            Return 0
        EndIf
        ; PAST FMR'S OWN WINDOW, so the item is not coming. Clear the clock -
        ; see below for why - and say plainly that nothing was confiscated,
        ; rather than reporting a take that did not happen.
        added[mi] = 0.0
        Diag(LOG_WARN(), nm + ": nothing was confiscated - " + mother.GetDisplayName() + \
            " is carrying no baby item, and " + babyWindow + " days have passed. " + \
            "Fertility Mode is probably not in baby-item birth mode. Its clock has " + \
            "been cleared so it stops polling her, but this mod did not end that " + \
            "childhood and does not owe the child a body.")
        Return 2
    EndIf

    ; CLEAR THE CLOCK. Without this, the BabyAdded > 0 gate keeps
    ; CheckBabyGrowth running every poll for this mother forever - a full
    ; inventory scan plus a Debug.Trace on every pass, and an FMR_BabyStatus
    ; event every game day advertising a baby that will never grow. Clearing it
    ; is what FMR itself does once a baby resolves, and CheckInactiveConditions
    ; only guards the mother while the baby is younger than BabyDuration, so
    ; this changes nothing that day ten would not.
    added[mi] = 0.0

    ; READ IT BACK. This write rests on Papyrus arrays being references, so
    ; that `added[mi] = 0.0` reaches FMR's own storage exactly as its
    ; `Storage.BabyAdded[index] = 0.0` does. That is believed rather than
    ; proven, and it is the OTHER thing that could have produced the failure
    ; above - a take that removed the item while the clock kept running. One
    ; property read settles which, the next time it happens.
    Float[] after = store.BabyAdded
    If mi < after.Length && after[mi] > 0.0
        Diag(LOG_ERROR(), nm + ": the baby item was removed from " + \
            mother.GetDisplayName() + " but Fertility Mode's clock did NOT clear - " + \
            "it still reads " + after[mi] + ". The array write did not reach its " + \
            "storage. Expect FMR to keep polling her; the spawn itself cannot " + \
            "happen, because the item is gone.")
    EndIf

    Diag(LOG_WARN(), "Took " + taken + " Fertility Mode baby item(s) from " + \
        mother.GetDisplayName() + " for " + nm + \
        ". This mod owns that childhood now, and FMR will not spawn the child " + \
        "on its own timer. THIS CANNOT BE UNDONE.")
    ; 1, NOT 2 - see the contract above. This is the branch that cleared FMR's
    ; clock, and the spawn gate needs to be able to tell it from the branches
    ; that found nothing to clear.
    Return 1
EndFunction

Function CheckBabyItem(Int aiIdx, Int aiStage) Global
    { Confiscates once per child, while the child is still small enough for
      FMR's clock to matter. }
    If !StagesEnabled() || !ConfiscateEnabled()
        Return
    EndIf
    ; Nothing to take from a source that has no baby item, and nothing to
    ; pre-empt in one that runs its own childhood correctly.
    If SourceOwnsGrowth(ChildSource(aiIdx))
        Return
    EndIf
    ; THERE WAS NEVER A PREGNANCY. An adopted child cannot reach here through
    ; any supported route - they are planted at child or later, and the stage
    ; test below stops at infant - but the consequence if one ever did is bad
    ; enough to guard explicitly: the recorded parent of an adopted child is the
    ; PLAYER, so on a female playthrough this would go looking through her own
    ; inventory for a baby to confiscate.
    If IsAdopted(aiIdx)
        Return
    EndIf
    ; ONLY WHILE FERTILITY MODE'S CLOCK COULD STILL FIRE, and that is the
    ; window - not our stage, and not whether we have already tried once.
    ;
    ; CONFISCATION USED TO BE ONE SHOT PER CHILD: any non-zero answer wrote
    ; babyTaken and this returned for good. A successful take is not permanent,
    ; because FMR stamps its clock at labour and hands the item over in
    ; GiveBirth afterwards - so a claim landing between the two can take an item
    ; that is then re-issued, and nothing looked again. That is how Lisette's
    ; son reached FMR's day-ten naming prompt with babyTaken=1 on his record.
    ;
    ; So a claimed child is re-checked every sweep until it is past
    ; BabyDuration, which is the only interval in which FMR can act. One
    ; TrackedActors.Find and one array read per claimed child per sweep, for
    ; about ten game days each.
    Float babyWindow = BabyDurationDays()
    If babyWindow <= 0.0
        babyWindow = 14.0
    EndIf
    Float babyBorn = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".born", 0.0)
    Bool canStillFire = babyBorn > 0.0 && \
        (Utility.GetCurrentGameTime() - babyBorn) < babyWindow
    Int had = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".babyTaken", 0)
    ; 2 IS FINAL. It means there was never an item in play - FMR is on the
    ; soul-gem or do-nothing setting, or it is not tracking her - and that does
    ; not change during one childhood.
    If had == 2
        Return
    EndIf
    If !canStillFire && (had == 1 || aiStage > 1)
        Return
    EndIf
    Int outcome = TakeBabyItem(aiIdx)
    If outcome == 0
        Return
    EndIf
    ; NEVER DOWNGRADE 1 TO 2. Re-checking a child whose item we already took
    ; finds a cleared clock, which TakeBabyItem correctly reports as "nothing
    ; to take" - and writing that over the 1 would forget that WE ended this
    ; childhood, which is the flag the spawn gate reads to decide the child is
    ; owed a body.
    If had == 1 && outcome != 1
        Return
    EndIf
    If had == 1 && outcome == 1
        Diag(LOG_WARN(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
            ": Fertility Mode issued another baby item after the first was taken. " + \
            "Taken again - this is the race that let one of these through before.")
    EndIf
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".babyTaken", outcome)
    JsonUtil.Save(StoreFile())
EndFunction

Int Function StageForChild(Int aiIdx) Global
    ; The stage this child SHOULD be at, from its birth stamp.
    ;
    ; A manual lock wins outright. Every other record in this store is
    ; correctable by hand and this is no different - a seeded child's "born" is
    ; when it was first RECORDED, not when it was born, so the computed stage
    ; for anyone predating the mod is a guess and needs an override available.
    Int lock = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stageLock", -1)
    If lock >= 0
        Return lock
    EndIf
    Int s = StageByClock(aiIdx)
    ; THE CAP HOLDS A CHILD WHERE THEY ARE, IT NEVER SENDS THEM BACK. A child
    ; already past it when it is set - an adolescent under "Child", or anyone
    ; the record already calls adult - stays at the stage they have, because
    ; walking them back would have their bio suddenly call them younger. Their
    ; stored stage is what they have; a stage set by hand in the panel is
    ; stored the same way, so it is respected too.
    Int cap = StageCap()
    If s > cap
        Int have = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stage", -1)
        If have > cap
            cap = have
        EndIf
        If s > cap
            Return cap
        EndIf
    EndIf
    Return s
EndFunction

Int Function StageByClock(Int aiIdx) Global
    ; The stage the clock alone gives, before StageForChild's cap.
    ;
    ; AGING RUNS FROM stageBase AT stageFloor, NOT FROM born AT NEWBORN.
    ;
    ; born is when the record was CREATED, which for every child that predates
    ; this mod is the moment it was first seen. Measured on the development
    ; save: all thirty-three children computed as newborn or infant, including
    ; one who is a grown adult and has followed the player. The birth stamp was
    ; not missing, it was confidently wrong, so no default could catch it.
    ;
    ; So a child can be planted at a stage and age onward from there. Seeded
    ; children get planted once, at a stage the player chooses; children born
    ; while this mod is watching fall through to born at newborn, which is
    ; genuinely true for them.
    Float base = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".stageBase", 0.0)
    Int floorStage = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stageFloor", 0)
    If base <= 0.0
        base = JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".born", 0.0)
        floorStage = 0
    EndIf
    If base <= 0.0
        ; No usable stamp at all. Adult, not newborn - failing the other way
        ; hands a grown child an infant's persona on a missing float, and that
        ; renders in their own bio as fact.
        Return STAGE_ADULT()
    EndIf
    Float age = Utility.GetCurrentGameTime() - base
    If age < 0.0
        ; Dated after the current save point - a rewind. The timeline check owns
        ; that decision; here it just means no time has passed yet.
        Return floorStage
    EndIf
    Float elapsed = 0.0
    Int s = floorStage
    While s < STAGE_ADULT()
        elapsed += StageDurationDays(s)
        If age < elapsed
            Return s
        EndIf
        s += 1
    EndWhile
    Return STAGE_ADULT()
EndFunction

Function PlantStage(Int aiIdx, Int aiStage) Global
    ; Places a child at a stage NOW and lets it age on from there. This is what
    ; a seeded child needs and what the panel will call to correct one by hand:
    ; not a lock, because a locked child never grows up, which is the wrong
    ; answer in a mod about children growing up.
    If aiIdx < 0 || aiStage < 0 || aiStage > STAGE_ADULT()
        Return
    EndIf
    JsonUtil.SetFloatValue(StoreFile(), "child." + aiIdx + ".stageBase", \
        Utility.GetCurrentGameTime())
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".stageFloor", aiStage)
    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".stage", aiStage)
    JsonUtil.Save(StoreFile())
EndFunction

Function RefreshChildStage(Int aiIdx, Actor akKid) Global
    ; Advances the stored stage if it has moved on, and publishes both keys.
    ; akKid may be None - a child with no actor still ages in the record.
    If !StagesEnabled()
        ; STILL VISIT THE SIZE. Turning stages off must undo the size they
        ; applied, and this early return is the path that runs when it happens -
        ; skip it and every scaled child stays shrunk forever, changed by a
        ; setting that is no longer on. ApplyStageScale reads one value and
        ; returns immediately for a child it never touched.
        ApplyStageScale(aiIdx, akKid, STAGE_ADULT())
        Return
    EndIf
    Int have = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stage", -1)

    ; FIRST CONTACT WITH A CHILD THAT PREDATES THE FEATURE: plant it, do not
    ; compute it. Its birth stamp is when the record was made, so computing
    ; would declare a grown child a newborn - the exact failure the development
    ; save produced across the whole roster.
    ;
    ; A child born while stages were already running has a real birth stamp and
    ; a stageBase is unnecessary; it falls through to born at newborn, which is
    ; true. So the test is whether the record predates the moment stages were
    ; switched on, not whether it predates the mod.
    If have < 0 && JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".stageBase", 0.0) <= 0.0
        Float since = JsonUtil.GetFloatValue(StoreFile(), "stagesEnabledAt", 0.0)
        If since <= 0.0
            since = Utility.GetCurrentGameTime()
            JsonUtil.SetFloatValue(StoreFile(), "stagesEnabledAt", since)
            JsonUtil.Save(StoreFile())
        EndIf
        ; PLANT ONLY WHAT THE SEEDING PASS INVENTED. A child recorded from a
        ; real birth has a real birth stamp and should be computed from it -
        ; measured on the development save, twenty-three children share one
        ; timestamp to the hundredth of a day while every later record has its
        ; own, so the seeding batch is exactly separable. Planting the lot would
        ; declare a child born an hour ago a school-age child.
        ;
        ; seedAt is only written from this version on. An older store has none,
        ; and then the fallback is the previous rule: anything predating the
        ; moment stages were switched on gets planted.
        Float seededAt = JsonUtil.GetFloatValue(StoreFile(), "seedAt", 0.0)
        Float cutoff = since
        If seededAt > 0.0
            ; A WINDOW, NOT AN INSTANT, and both halves of that matter.
            ;
            ; SeedPass runs EARLIER IN THE SWEEP than NoteNewChildren, so seedAt
            ; is stamped before the children it seeds are recorded - a bare
            ; `born <= seedAt` would catch none of them. And the batch itself is
            ; not instantaneous: on the development save twenty-three records
            ; span 163.1332 to 163.1340, written across successive frames.
            ;
            ; 0.05 game days is about seventy game minutes. Comfortably wider
            ; than a sweep, and far narrower than the gap to the first real
            ; birth after it, which was 1.39 days. A genuine birth inside that
            ; window would be planted rather than computed - correctable, and
            ; rarer than the failure it prevents.
            cutoff = seededAt + 0.05
        EndIf
        If JsonUtil.GetFloatValue(StoreFile(), "child." + aiIdx + ".born", 0.0) <= cutoff
            ; ENROL FROM EVIDENCE WHERE THERE IS ANY. Actor.IsChild is native
            ; and settles the only question the engine can actually answer:
            ; Skyrim has one child body and one adult body, so a spawned child
            ; is visibly a child and a grown one is visibly not. That is enough
            ; to stop a summoned, grown, once-following child being enrolled as
            ; a toddler, which is the mistake that would actually be noticed.
            ;
            ; It cannot separate toddler from adolescent - nothing can, there is
            ; no body for either - so a child-bodied actor falls to the
            ; configured stage and the panel corrects the rest. Children with no
            ; actor at all get the same default: unknowable, and it matters
            ; least, because nothing renders a persona for them.
            Int planted = SkyrimNetApi.GetConfigInt(CFG(), "kinStageBackfill", 3)
            ; THE BODY FIRST WHEN IT CAN ANSWER, then the binding. Same order
            ; and the same reasoning as the grown check further down - direct
            ; evidence outranks a proxy, and a proxy that contradicts what the
            ; player can see is simply wrong.
            ;
            ; The binding still matters, because IsChild reads the race off the
            ; actor's 3D and an unloaded actor answers False - indistinguishable
            ; from grown. So when there is no body to read:
            ;
            ; SpawnedChildActorRefs is declared "1:1 with AdultChildren indices"
            ; and written in exactly one place, SummonAdultChild, which takes
            ; its base from Storage.AdultChildren. An actor in that array is a
            ; child who went away for training and came back grown - so
            ; SNKin_Bound meant precisely "summoned adult", until this mod began
            ; spawning children of its own. SNKin_OurSpawn separates the two.
            If akKid != None && akKid.Is3DLoaded()
                If !akKid.IsChild()
                    planted = STAGE_ADULT()
                EndIf
            ElseIf akKid != None && StorageUtil.GetIntValue(akKid, "SNKin_Bound", 0) == 1 \
                    && StorageUtil.GetIntValue(akKid, "SNKin_OurSpawn", 0) != 1 \
                    && !IsAdopted(aiIdx) \
                    && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".ourSpawn", 0) != 1
                planted = STAGE_ADULT()
            EndIf
            PlantStage(aiIdx, planted)
            Diag(LOG_WARN(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
                " predates life stages - planted as " + StageName(planted) + \
                ". Correct it in the panel if that is wrong; their recorded birth " + \
                "date is when this mod first saw them, not when they were born.")
        EndIf
    EndIf

    Int want = StageForChild(aiIdx)
    ; HELD BY THE CAP: STOP THE CLOCK TOO, not just the stage. Planting them at
    ; the stage they are held at restarts their clock there, so setting the cap
    ; back to Adult carries them on from where they stopped instead of jumping a
    ; child held for a year straight to adult. One store write each time a
    ; held stage's length runs out again, not one per sweep.
    If StageCap() < STAGE_ADULT() \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stageLock", -1) < 0
        Int byClock = StageByClock(aiIdx)
        If byClock > want
            ; TEST LOGGING (1.13): the cap holding a child.
            Diag(LOG_INFO(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
                " would be " + StageName(byClock) + " by the clock; held at " + StageName(want) + \
                " (Children Stop Aging At: " + StageName(StageCap()) + ").")
            PlantStage(aiIdx, want)
        EndIf
    EndIf

    ; NEVER CLAIM A STAGE THE VISIBLE BODY CONTRADICTS.
    ;
    ; Fertility Mode spawns a child-bodied actor at its own BabyDuration, which
    ; is ten game days by default - shorter than newborn plus infant here. So a
    ; child who is visibly walking around would be recorded as an infant for a
    ; further week, and that renders in their own bio as fact while the player
    ; is looking straight at them.
    ;
    ; A newborn is a carried item, not a body. So the moment there IS a
    ; child-bodied actor the child is at least a toddler, and an adult-bodied
    ; one is an adult whatever the arithmetic says. The clock governs the stages
    ; the engine cannot show; the body wins wherever it can.
    ; EVIDENCE BEATS THE CLOCK, in the order it can be trusted.
    Bool grown = False
    ; THE OWNING MOD'S VERDICT OUTRANKS EVERY OTHER SIGNAL. Beeing Female
    ; stamps FW.Child.GrownUp when it swaps a child for an adult, and it is the
    ; authority on a childhood it is running - our arithmetic is a guess about
    ; a clock we do not control.
    If akKid != None && SourceOwnsGrowth(ChildSource(aiIdx)) && \
            StorageUtil.GetIntValue(akKid, "FW.Child.GrownUp", 0) == 1
        grown = True
    ; OUR OWN VERDICT IS AS FINAL. A child this mod grew up has an adult body,
    ; whatever the clock says after a stage length is changed - without this an
    ; unloaded grown child would be aged back to adolescent and grown up again.
    ElseIf JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) == 1
        grown = True
    ; THE BODY FIRST, WHENEVER IT CAN ANSWER. It is direct evidence; every flag
    ; below it is a proxy, and a proxy that contradicts what the player is
    ; looking at is simply wrong.
    ;
    ; This used to be the other way round, and the reordering is the fix for a
    ; real failure: a manual stage correction would not stick. Setting a child
    ; back from Adult in the panel wrote the record correctly, then the very
    ; next sweep read SNKin_Bound, concluded "summoned adult", and planted them
    ; at adult again - so the panel appeared to revert its own edit.
    ElseIf akKid != None && akKid.Is3DLoaded()
        If !akKid.IsChild()
            grown = True
        ElseIf want < 2
            ; A newborn is a carried item, not a body. Once there is a
            ; child-bodied actor the child is at least a toddler.
            want = 2
        EndIf
    ; ONLY WHEN THERE IS NO BODY TO READ. IsChild answers False for an unloaded
    ; actor, which is indistinguishable from grown, so this is the fallback that
    ; stops a child being aged permanently for standing in another cell.
    ;
    ; SNKin_Bound MEANT "summoned adult" ONLY WHILE FERTILITY MODE WAS THE ONLY
    ; THING THAT COULD BIND ONE. That stopped being true the moment this mod
    ; started spawning children itself - SpawnOwnedChild calls BindChildRef - so
    ; SNKin_OurSpawn marks the ones WE placed. Bound and grown are no longer the
    ; same question.
    ; AN ADOPTED CHILD IS EXCLUDED OUTRIGHT, and this is the trap the whole
    ; feature would otherwise have walked into. Adopting binds the reference,
    ; and binding sets SNKin_Bound - so an adopted child who walked into an
    ; unloaded cell would read as "summoned adult" on the very next sweep and
    ; be planted at adult, hours after being recorded as a nine-year-old. The
    ; flag never meant "grown"; it meant "Fertility Mode summoned this one",
    ; and there are now three ways to be bound that are not that.
    ElseIf akKid != None && StorageUtil.GetIntValue(akKid, "SNKin_Bound", 0) == 1 \
            && StorageUtil.GetIntValue(akKid, "SNKin_OurSpawn", 0) != 1 \
            && !IsAdopted(aiIdx) \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".ourSpawn", 0) != 1 \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".manualStage", 0) != 1
        grown = True
    EndIf
    If grown
        want = STAGE_ADULT()
        ; MAKE IT STICK. Without this the clock keeps computing a younger stage
        ; from the birth stamp, the evidence keeps overriding it, and the store
        ; is rewritten every single sweep. Planting moves the floor so the two
        ; agree from now on.
        If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".stageFloor", 0) != STAGE_ADULT()
            PlantStage(aiIdx, STAGE_ADULT())
        EndIf
    EndIf
    ; A BODY AT THE FIRST STAGE THAT WARRANTS ONE.
    ;
    ; Only for a birth this mod is RESPONSIBLE for - `owned` is absent on every
    ; record that predates the feature, so nothing already on the roster
    ; suddenly sprouts an actor. And only once: refId is set on success,
    ; spawnFailed on an unsupported race, and either stops this retrying every
    ; sweep.
    ;
    ; TAKING THE ITEM IS THE OTHER WAY TO BECOME RESPONSIBLE, and the two gates
    ; disagreed. CheckBabyItem has no `owned` check - it confiscates from any
    ; roster child still small enough for FMR's clock to matter - while this
    ; spawned only for `owned`. A child could therefore have FMR's clock
    ; cleared without the birth being claimed, and then neither mod would ever
    ; give it a body: FMR because we stopped its timer, us because we never
    ; claimed it. Whoever ends the other mod's childhood owes the child a body.
    ;
    ; babyTaken == 1 means WE CLEARED THE CLOCK. It does not mean 2, which is
    ; "there was nothing to take" and carries no such debt - most of the
    ; roster holds a 2 for exactly that reason, and none of them should grow an
    ; actor from it.
    If want >= 2 && akKid == None \
            && (JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".owned", 0) == 1 \
                || JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".babyTaken", 0) == 1) \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0) == 0 \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".spawnFailed", 0) == 0 \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".needsName", 0) == 0
        akKid = SpawnOwnedChild(aiIdx)
    EndIf

    ; GROWING UP: a child reaching adult gets an adult body when WeGrowThem -
    ; ours, or Fertility Mode's while FMR has them at home rather than in
    ; training. Only on the crossing itself - have was below adult and is a
    ; real stage, not the -1 of a first backfill. Pending until it succeeds or
    ; fails for good, so a sweep that cannot do it yet does not lose it.
    If want == STAGE_ADULT() && have >= 0 && have < STAGE_ADULT() \
            && WeGrowThem(aiIdx)
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 1)
        JsonUtil.Save(StoreFile())
    ; CAUGHT UP: A CHILD WHO CROSSED BEFORE GROWING UP EXISTED. Life stages
    ; shipped before adult bodies did, so a child of ours could reach adult in
    ; the record and keep the child body they had, waiting for a way to carry
    ; their history across. The crossing above has already happened for them
    ; and will never happen again. The race is the test, not the record: it is
    ; read without 3D, and an actor on an adult race is an adult whatever their
    ; history, so everyone genuinely grown is still left exactly as they are.
    ; ONE PER SWEEP-ISH, by game time, so a save holding ten of them does not
    ; spawn ten adults and ten notices in a single pass.
    ; WeGrowThem LAST: it reads Fertility Mode's arrays, and the cheap tests
    ; before it settle most of the roster first.
    ; NOT UNDER A CAP (1.13): the record calling them adult is exactly what
    ; StageForChild holds in place, and a player who asked for children who
    ; never grow up means these too.
    ElseIf want == STAGE_ADULT() && have == STAGE_ADULT() && akKid != None \
            && StageCap() >= STAGE_ADULT() \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) != 1 \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 0) != 1 \
            && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".growFailed", 0) != 1 \
            && akKid.GetRace() != None && akKid.GetRace().IsChildRace() \
            && Utility.GetCurrentGameTime() - StorageUtil.GetFloatValue(None, "SNKin_GrowCatchupAt", 0.0) >= 0.02 \
            && WeGrowThem(aiIdx)
        StorageUtil.SetFloatValue(None, "SNKin_GrowCatchupAt", Utility.GetCurrentGameTime())
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 1)
        JsonUtil.Save(StoreFile())
        Diag(LOG_INFO(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
            " reached adult before growing up existed and still has a child's body - growing them up now.")
    EndIf
    If akKid != None && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 0) == 1
        ; THE RACE TOO, not only the loaded body: it answers unloaded, and an
        ; actor on an adult race - a trained adult FMR summoned - is grown.
        If JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grownUp", 0) == 1 \
                || (akKid.Is3DLoaded() && !akKid.IsChild()) \
                || (akKid.GetRace() != None && !akKid.GetRace().IsChildRace())
            ; Already an adult body - nothing to grow.
            JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".growPending", 0)
            JsonUtil.Save(StoreFile())
        ElseIf StageCap() < STAGE_ADULT()
            ; Pending from before the cap was set: kept, not cancelled, so
            ; setting the cap back to Adult lets them grow up where they left off.
        ElseIf IsAdopted(aiIdx) && HeldElsewhere(aiIdx, akKid)
            ; Still pending: checked again next sweep, and grown the moment
            ; whatever holds them lets go.
        Else
            Actor grownUp = GrowUp(aiIdx, akKid)
            If grownUp != None
                akKid = grownUp
            EndIf
        EndIf
    EndIf

    If want != have
        JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".stage", want)
        JsonUtil.SetFloatValue(StoreFile(), "child." + aiIdx + ".stageAt", \
            Utility.GetCurrentGameTime())
        JsonUtil.Save(StoreFile())
        ; Only announce a genuine advance. have == -1 is the first sweep after
        ; the feature is switched on, when every child gets a stage at once -
        ; that is a backfill, not thirty-three children growing up tonight.
        If have >= 0
            Diag(LOG_INFO(), JsonUtil.GetStringValue(StoreFile(), "child." + aiIdx + ".name", "?") + \
                " is now " + StageName(want) + " (was " + StageName(have) + ").")
            If want > have
                SignalChild("SNKin_StageReached", aiIdx, ",\"stage\":" + want + ",\"was\":" + have, akKid)
                ; GROWN UP WITHOUT A NEW BODY. Another mod grew this child in
                ; place, or the body was already an adult's, so RecordSuccession
                ; never ran. A listener still needs to hear it, once; the body
                ; did not change, so wasRefId is the same reference.
                If want == STAGE_ADULT() && JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".grewUpSent", 0) != 1
                    JsonUtil.SetIntValue(StoreFile(), "child." + aiIdx + ".grewUpSent", 1)
                    Int rid = JsonUtil.GetIntValue(StoreFile(), "child." + aiIdx + ".refId", 0)
                    If rid == -1
                        rid = 0
                    EndIf
                    SignalChild("SNKin_GrewUp", aiIdx, ",\"wasRefId\":" + SNKin_Native.UnsignedId(rid), akKid)
                EndIf
            EndIf
        EndIf
    EndIf
    ; NOT INSIDE THE akKid GUARD BELOW. The actor that matters here is the
    ; MOTHER's, not the child's - a newborn has no actor by definition, so
    ; gating this on one would mean never confiscating anything.
    CheckBabyItem(aiIdx, want)

    If akKid != None
        StorageUtil.SetIntValue(akKid, "SNKin_ChildStage", want)
        StorageUtil.SetIntValue(akKid, "SNKin_ChildPlasticity", PlasticityFor(want))
        ; AFTER the evidence has settled, never before. `want` at this point has
        ; already been overridden by a bound adult or a loaded body, so a child
        ; FMR summoned grown is sized as an adult rather than as whatever the
        ; birth-stamp arithmetic would have claimed.
        ;
        ; The archetype collision that makes SpawnedChildActorRefs unreliable -
        ; two children of one class, race and gender sharing ONE actor - cannot
        ; bite here, because that array holds summoned ADULTS and every adult
        ; resolves to 1.0. Two children sharing a reference would agree.
        ApplyStageScale(aiIdx, akKid, want)
        ; Keep the panel's Home column current. Costs one native read per
        ; embodied child per sweep and writes only when the answer changes.
        NoteHome(aiIdx, akKid)
        ; Anyone already travelling with the player before this build, or
        ; recruited by a mod that sends no event, is let go here.
        If akKid.IsPlayerTeammate()
            ReleaseForFollowing(akKid, "travelling with you")
        EndIf
    EndIf
EndFunction

Int Function PersonIdByName(String asName) Global
    { The single remembered person with this display name, or 0.

      RETURNS 0 FOR AMBIGUITY AS WELL AS FOR ABSENCE, deliberately. Two people
      sharing a display name cannot be told apart by it, and guessing would
      write a permanent parent link off a coin flip - the same rule that makes
      a tied birth record a shortlist instead of a mother. }
    Int n = JsonUtil.IntListCount(StoreFile(), "people.ids")
    Int hit = 0
    Int found = 0
    Int i = 0
    While i < n
        Int id = JsonUtil.IntListGet(StoreFile(), "people.ids", i)
        ; Papyrus string comparison is case-insensitive, which is what we want
        ; for a display name.
        If JsonUtil.GetStringValue(StoreFile(), "person." + id + ".name", "") == asName
            found += 1
            hit = id
        EndIf
        i += 1
    EndWhile
    If found == 1
        Return hit
    EndIf
    Return 0
EndFunction

Function RepairParentIds()
    { Fills in a parent's FormID wherever only their NAME was ever recorded.

      RUNS AUTOMATICALLY, every sweep, rather than waiting to be invoked. A
      repair that needs someone to notice the problem and call a function is not
      a repair - and this one was invisible: 33 of 33 children named a father
      and exactly 1 was linked to him. The name renders fine in the child's own
      bio, so nothing looked wrong, while the reverse index that lets a PARENT
      speak about their children was almost entirely empty.

      Self-limiting: it only touches slots where the id is 0 and a name exists,
      so once a record is whole this does nothing to it ever again.

      Resolution is by name against our own roster, and FAILS CLOSED on
      ambiguity - see PersonIdByName. A father recorded as a name we cannot
      resolve to exactly one person is left alone for the editor to settle. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int repaired = 0
    Int i = 0
    While i < n
        repaired += RepairSlot(i, 0)
        repaired += RepairSlot(i, 1)
        i += 1
    EndWhile
    If repaired > 0
        JsonUtil.Save(StoreFile())
        Diag(LOG_INFO(), "Linked " + repaired + " parent(s) that were recorded by name only.")
    EndIf
EndFunction

Int Function RepairSlot(Int aiIdx, Int aiIsFather) Global
    { One parent slot of one child. Returns 1 if it was linked, 0 otherwise. }
    String idField = "child." + aiIdx + ".motherId"
    String nameField = "child." + aiIdx + ".mother"
    If aiIsFather == 1
        idField = "child." + aiIdx + ".fatherId"
        nameField = "child." + aiIdx + ".father"
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), idField, 0) != 0
        Return 0
    EndIf
    String nm = JsonUtil.GetStringValue(StoreFile(), nameField, "")
    If nm == ""
        Return 0
    EndIf
    Int id = PersonIdByName(nm)
    If id == 0
        Return 0
    EndIf
    JsonUtil.SetIntValue(StoreFile(), idField, id)
    JsonUtil.IntListAdd(StoreFile(), ParentPath(id), aiIdx, False)
    Return 1
EndFunction

Int Function RepairFatherIds()
    { Backfills fatherId on records that already have a father NAME but no ID,
      and builds the reverse index that was missing with it.

      Every child recorded before this fix has fatherId 0, so the father can be
      named in the child's bio and can never be asked about his own children.
      Returns how many were repaired.

      ONLY acts where the stored name is the PLAYER'S. That is not a guess -
      it writes the FormID of the person already recorded by name, nothing
      more. An NPC father named in the store cannot be repaired this way,
      because a display name does not identify a reference; those need the
      in-game picker, which resolves an actual actor. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Actor player = Game.GetPlayer()
    String playerName = player.GetDisplayName()
    Int playerId = player.GetFormID()
    Int fixed = 0
    Int skipped = 0
    Int i = 0
    While i < n
        If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".fatherId", 0) == 0
            String f = JsonUtil.GetStringValue(StoreFile(), "child." + i + ".father", "")
            If f != "" && f == playerName
                ; Never claim the player fathered a child he is recorded as
                ; having BORNE - the female-player case.
                If JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0) != playerId
                    JsonUtil.SetIntValue(StoreFile(), "child." + i + ".fatherId", playerId)
                    JsonUtil.IntListAdd(StoreFile(), ParentPath(playerId), i, False)
                    fixed += 1
                EndIf
            ElseIf f != ""
                skipped += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "RepairFatherIds: filled " + fixed + " father ID(s); " + skipped + \
        " named an NPC and need the in-game picker to resolve a reference.")
    Return fixed
EndFunction

Function DumpMothers()
    { Logs every tracked actor with the two timestamps that decide parentage,
      so a mis-assignment can be reasoned about from real numbers.

      Exists because RecoverMotherByRecentBirth got Marcia wrong. It matched
      LastBirth against NOW, but a child NAMED now was BORN BabyDuration days
      ago - FMR gives the mother a baby item at labor and only creates the named
      child record once it matures. Matching "who gave birth recently" to "who
      was just named" compares opposite ends of a ten-day pipeline.

      LastBirth is the labor stamp and survives maturation. BabyAdded is the
      time the baby item was granted and is zeroed when the child is named. So
      a mother still carrying shows BabyAdded > 0, and the mother of a
      just-named child shows BabyAdded == 0 with LastBirth roughly
      BabyDuration days back. That is the comparison to make. }
    If _store == None
        Diag(LOG_ERROR(), "DumpMothers: FMR storage unavailable.")
        Return
    EndIf
    Form[] tracked = _store.TrackedActors
    Float[] births = _store.LastBirth
    Float[] babies = _store.BabyAdded
    Float[] conception = _store.LastConception
    If !tracked || !births || !babies
        Return
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Float dur = BabyDurationDays()
    String durText = "UNKNOWN (could not read the global)"
    If dur > 0.0
        durText = dur + " days"
    EndIf
    Diag(LOG_INFO(), "--- tracked actors at game time " + now + \
        " | BabyDuration " + durText + " | FMR poll " + FmrPollHours() + "h" + \
        " | our poll " + PollHours() + "h ---")
    Int shown = 0
    Int i = 0
    While i < tracked.Length
        Actor a = tracked[i] as Actor
        If a != None && i < births.Length && i < babies.Length
            Float lb = births[i]
            Float ba = babies[i]
            Float lc = 0.0
            If conception && i < conception.Length
                lc = conception[i]
            EndIf
            ; Only the ones with any reproductive history - a full 256-row dump
            ; is unreadable and most rows are empty.
            If lb > 0.0 || ba > 0.0 || lc > 0.0
                ; When a carried baby is due to be named, so an upcoming
                ; collision between two mothers can be SEEN rather than
                ; discovered after the fact.
                String due = ""
                If ba > 0.0 && dur > 0.0
                    due = " | matures in " + ((ba + dur) - now) + "d"
                ElseIf ba > 0.0
                    due = " | carrying, maturity unknown"
                EndIf
                Diag(LOG_INFO(), "  " + a.GetDisplayName() + \
                    " | lastBirth=" + lb + " (" + (now - lb) + "d ago)" + \
                    " | babyAdded=" + ba + \
                    " | conceived=" + lc + \
                    " | father=" + FatherNameAt(i) + due)
                shown += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "--- " + shown + " with history; babyAdded>0 means still carrying ---")
EndFunction

Bool Function ClearParent(String asChildName, Int aiIsFather)
    { Instance entry point for the web API. The work is in ClearParentStatic. }
    Return ClearParentStatic(asChildName, aiIsFather)
EndFunction

Bool Function ClearParentStatic(String asChildName, Int aiIsFather) Global
    { Undoes a parent link, including its reverse index.

      Needed because a WRONG parent is worse than a blank one and there was no
      way to take one back.

      GLOBAL for the same reason SetParentStatic is: neither SNKin_Picker nor
      the SKSE Menu Framework panel holds a quest reference, and
      DispatchStaticCall - the only way a C++ plugin can reach Papyrus without
      hardcoding our own plugin filename - can invoke Globals and nothing else. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "ClearParent: no child named '" + asChildName + "'.")
        Return False
    EndIf
    String idField = "child." + idx + ".motherId"
    String nameField = "child." + idx + ".mother"
    If aiIsFather == 1
        idField = "child." + idx + ".fatherId"
        nameField = "child." + idx + ".father"
    EndIf
    Int oldId = JsonUtil.GetIntValue(StoreFile(), idField, 0)
    If oldId != 0
        JsonUtil.IntListRemove(StoreFile(), ParentPath(oldId), idx, True)
    EndIf
    JsonUtil.SetStringValue(StoreFile(), nameField, "")
    JsonUtil.SetIntValue(StoreFile(), idField, 0)
    JsonUtil.Save(StoreFile())
    ; The sweep walks the roster and so never visits a parent who has just lost
    ; their last child. This is the only point that still knows who they were.
    RefreshParentCount(oldId)
    Diag(LOG_INFO(), "ClearParent: " + asChildName + " no longer has a recorded " + \
        "mother/father (role " + aiIsFather + ").")
    Return True
EndFunction

Bool Function ReopenCandidates(String asChildName, Float afTolerance)
    { Instance entry point. See ReopenCandidatesStatic. }
    Return ReopenCandidatesStatic(asChildName, afTolerance)
EndFunction

Bool Function ReopenCandidatesStatic(String asChildName, Float afTolerance) Global
    { Rebuilds a child's shortlist EVEN IF a mother is already recorded.

      For "I picked the wrong one". ResolveByBirthSignature deliberately
      refuses when a mother exists, because its job is to fill a gap rather
      than overrule a decision - but that leaves no way back from a misclick
      once the shortlist has been consumed, which is exactly what happened to
      Yrsa.

      Does NOT change the recorded mother. It only restores the choices, so the
      panel can offer them again. The correction itself is still a deliberate
      act by the player.

      Time-limited in the same way as everything else here: it reads FMR's live
      arrays, and once a mother is pruned from tracking or conceives again there
      is nothing left to rebuild from. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "ReopenCandidates: no child named '" + asChildName + "'.")
        Return False
    EndIf
    _JSW_BB_Storage store = ResolveStorage()
    If store == None
        Return False
    EndIf

    Form[] matured = MothersMaturedStatic(store, afTolerance)
    If matured.Length == 0
        Diag(LOG_WARN(), "ReopenCandidates: nobody still matches the maturation window " + \
            "for " + asChildName + " - the evidence has aged out.")
        Return False
    EndIf

    JsonUtil.IntListClear(StoreFile(), "child." + idx + ".candidates")
    JsonUtil.StringListClear(StoreFile(), "child." + idx + ".candidateNames")
    Int i = 0
    While i < matured.Length
        Actor c = matured[i] as Actor
        If c != None
            JsonUtil.IntListAdd(StoreFile(), "child." + idx + ".candidates", c.GetFormID(), True)
            JsonUtil.StringListAdd(StoreFile(), "child." + idx + ".candidateNames", c.GetDisplayName(), True)
        EndIf
        i += 1
    EndWhile
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "ReopenCandidates: " + asChildName + " again offers " + \
        matured.Length + " candidate mother(s).")
    Return True
EndFunction

Form[] Function MothersMaturedStatic(_JSW_BB_Storage akStore, Float afTolerance) Global
    { Global twin of MothersMaturedRecently, so the Global correction paths can
      use the same test as the live one rather than a second copy of it. }
    Form[] hits = new Form[8]
    Int n = 0
    Float dur = BabyDurationDays()
    If akStore == None || dur <= 0.0
        Return Utility.ResizeFormArray(hits, 0)
    EndIf
    Form[] tracked = akStore.TrackedActors
    Float[] births = akStore.LastBirth
    Float[] babies = akStore.BabyAdded
    If !tracked || !births || !babies
        Return Utility.ResizeFormArray(hits, 0)
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Int i = 0
    While i < tracked.Length && n < 8
        Actor a = tracked[i] as Actor
        If a != None && i < births.Length && i < babies.Length
            If babies[i] == 0.0 && births[i] > 0.0
                Float ago = now - births[i]
                If ago >= (dur - afTolerance) && ago <= (dur + afTolerance)
                    hits[n] = a
                    n += 1
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Return Utility.ResizeFormArray(hits, n)
EndFunction

Bool Function ResolveByBirthSignature(String asChildName, Float afTolerance)
    { Retro-fits the maturation signature onto a child ALREADY recorded without
      a mother.

      Same test RecordChild now applies, applied after the fact: one match is
      assigned, several are written as a candidate list to be settled in game,
      none means the evidence has aged out.

      Time-limited by nature. It reads FMR's live arrays, and a mother who
      conceives again has lastBirth reset to 0 - so the window closes quietly
      and without warning. Runa and Marcia were already past it. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "ResolveByBirthSignature: no child named '" + asChildName + "'.")
        Return False
    EndIf
    If JsonUtil.GetIntValue(StoreFile(), "child." + idx + ".motherId", 0) != 0
        Diag(LOG_WARN(), "ResolveByBirthSignature: " + asChildName + " already has a mother.")
        Return False
    EndIf

    Form[] matured = MothersMaturedRecently(afTolerance)
    If matured.Length == 0
        Diag(LOG_WARN(), "ResolveByBirthSignature: nobody matured within " + afTolerance + \
            " days of the expected term - the evidence has aged out.")
        Return False
    EndIf
    If matured.Length == 1
        Actor only = matured[0] as Actor
        Diag(LOG_INFO(), "ResolveByBirthSignature: " + only.GetDisplayName() + \
            " is the only match for " + asChildName + ".")
        Return SetParentStatic(asChildName, only, 0)
    EndIf

    ; Several: write the shortlist rather than guess, exactly as the live path
    ; would have done had it been watching.
    JsonUtil.IntListClear(StoreFile(), "child." + idx + ".candidates")
    JsonUtil.StringListClear(StoreFile(), "child." + idx + ".candidateNames")
    Int i = 0
    While i < matured.Length
        Actor c = matured[i] as Actor
        If c != None
            JsonUtil.IntListAdd(StoreFile(), "child." + idx + ".candidates", c.GetFormID(), True)
            JsonUtil.StringListAdd(StoreFile(), "child." + idx + ".candidateNames", c.GetDisplayName(), True)
        EndIf
        i += 1
    EndWhile
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "ResolveByBirthSignature: " + asChildName + " now has " + \
        matured.Length + " candidate mothers - settle it from the in-game menu.")
    Return True
EndFunction

Bool Function RecoverMother(String asChildName, Float afTolerance)
    { Recovery that works WITHOUT the caller knowing anything about the
      installed configuration.

      Reads BabyDuration live and searches the window that far back, because a
      child named now went into a baby item exactly that long ago. This is the
      one recovery entry point a released mod should expose - the others make
      the caller supply a number they have no way to know, and getting it wrong
      produces a confident wrong answer rather than a failure.

      afTolerance is slack in game days either side; a day is usually right,
      since the only imprecision is the poll interval. }
    Float dur = BabyDurationDays()
    If dur <= 0.0
        Diag(LOG_ERROR(), "RecoverMother: could not read BabyDuration from Fertility Mode, " + \
            "so the birth-to-naming gap is unknown. Use RecoverMotherByBirthAge with an " + \
            "explicit number, or assign her in game.")
        Return False
    EndIf
    Diag(LOG_INFO(), "RecoverMother: BabyDuration is " + dur + " days; searching that far back.")
    Return RecoverMotherByBirthAge(asChildName, dur, afTolerance)
EndFunction

Bool Function RecoverMotherByBirthAge(String asChildName, Float afDaysAgo, Float afTolerance)
    { Recovery that accounts for the ten-day gap between birth and naming.

      USE THIS, NOT RecoverMotherByRecentBirth. That one searches around NOW,
      which is wrong by exactly BabyDuration and produced a confidently wrong
      answer for Marcia: it matched Sapphire, who had gone into labour hours
      earlier, to a child whose own labour was ten days back. Both facts were
      true and the pairing was nonsense.

      afDaysAgo should be BabyDuration - the gap between a mother receiving the
      baby item and the child being named - and afTolerance the slack around
      it. Read the real numbers off DumpMothers first rather than assuming.

      Same fail-closed rule as everywhere else: exactly one candidate in the
      window, or nothing is written. }
    Return RecoverMotherInWindow(asChildName, afDaysAgo - afTolerance, afDaysAgo + afTolerance)
EndFunction

Bool Function RecoverMotherByRecentBirth(String asChildName, Float afWithinDays)
    { DEPRECATED - compares the wrong end of the pipeline. Kept only so older
      callers do not silently vanish; it now warns and delegates.

      A child NAMED now was BORN BabyDuration days ago, so "who gave birth
      within the last day" is not the same question as "who bore this child",
      and on this save it gave a wrong answer that looked authoritative. }
    Diag(LOG_WARN(), "RecoverMotherByRecentBirth searches around NOW and ignores the " + \
        "birth-to-naming gap - it can pair a child with a mother who is still carrying. " + \
        "Prefer RecoverMotherByBirthAge. Proceeding anyway.")
    Return RecoverMotherInWindow(asChildName, 0.0, afWithinDays)
EndFunction

Bool Function RecoverMotherInWindow(String asChildName, Float afMinDaysAgo, Float afMaxDaysAgo)
    { Finds the one tracked actor whose labour falls inside a window measured
      backwards from now, and records her as the mother.

      FMR stamps Storage.LastBirth[index] at labour and, unlike LastFather,
      never clears it at maturation - which is what makes any of this
      recoverable at all.

      FAILS CLOSED THE SAME WAY THE LIVE PATH DOES. Only one candidate inside
      the window is accepted; two or more means the evidence does not
      distinguish them and nothing is written. That is the entire reason this
      takes a window rather than just picking the most recent birth - "most
      recent" always returns somebody, and somebody is not evidence.

      Both bounds are in GAME days measured BACKWARDS from now, so a window of
      9 to 11 means "gave birth between nine and eleven days ago". }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "RecoverMother: no child named '" + asChildName + "' on the roster.")
        Return False
    EndIf
    If _store == None
        Return False
    EndIf
    Form[] tracked = _store.TrackedActors
    Float[] births = _store.LastBirth
    If !tracked || !births
        Return False
    EndIf

    Float now = Utility.GetCurrentGameTime()
    Actor best = None
    Int found = 0
    Int i = 0
    While i < tracked.Length
        Actor a = tracked[i] as Actor
        If a != None && i < births.Length && births[i] > 0.0
            Float ago = now - births[i]
            If ago >= afMinDaysAgo && ago <= afMaxDaysAgo
                found += 1
                best = a
            EndIf
        EndIf
        i += 1
    EndWhile

    If found == 0
        Diag(LOG_WARN(), "RecoverMother: nobody tracked gave birth between " + \
            afMinDaysAgo + " and " + afMaxDaysAgo + " days ago - wrong window, " + \
            "or she is no longer tracked. Run DumpMothers to see the real numbers.")
        Return False
    EndIf
    If found > 1
        Diag(LOG_WARN(), "RecoverMother: " + found + " mothers gave birth between " + \
            afMinDaysAgo + " and " + afMaxDaysAgo + " days ago. Nothing distinguishes " + \
            "them, so nothing recorded - narrow the window, or assign her in game.")
        Return False
    EndIf
    Diag(LOG_INFO(), "RecoverMother: " + best.GetDisplayName() + " is the only labour " + \
        "between " + afMinDaysAgo + " and " + afMaxDaysAgo + " days ago.")
    Return SetParentStatic(asChildName, best, 0)
EndFunction

Bool Function SetFatherName(String asChildName, String asFatherName)
    { Corrects a father. Exists because the seed pass assumes the player for
      every pre-existing child, and FMR's LoveInterest path can put a child in
      that list whose father is someone else. }
    Int idx = ChildIndex(asChildName)
    If idx < 0
        Diag(LOG_ERROR(), "SetFatherName: no child named '" + asChildName + "' on the roster.")
        Return False
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "child." + idx + ".father", asFatherName)
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), "SetFatherName: " + asChildName + " -> father " + asFatherName + ".")
    Return True
EndFunction

String Function DumpRoster()
    { Read-back for the web API, so the roster can be inspected without a save
      editor. One "index name mother/father" per line. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    String out = "children=" + n
    Int i = 0
    While i < n
        out += NL() + i + " " + JsonUtil.StringListGet(StoreFile(), "roster", i) + \
            " mother=" + JsonUtil.GetStringValue(StoreFile(), "child." + i + ".mother", "-") + \
            " father=" + JsonUtil.GetStringValue(StoreFile(), "child." + i + ".father", "-")
        i += 1
    EndWhile
    Return out
EndFunction

; ===========================================================================
; Store
;
; JsonUtil is FILE-backed (Data/SKSE/Plugins/StorageUtilData/), not co-save.
; StorageUtil Ints and Floats survive a save reload; STRINGS DO NOT, which cost
; the Romantasy mod its entire disposition history before it was found. Every
; string in this mod lives in JsonUtil; StorageUtil holds only Ints, Floats and
; Forms. The one StorageUtil string here - SNKin_LiveFather - is deliberately
; session-scoped scratch, mirrored to JsonUtil immediately, and never read as
; the source of truth.
; ===========================================================================

String Function StoreFile() Global
    { The store for THIS PLAYTHROUGH.

      JsonUtil writes one file per INSTALL, not per save, and that leaked: a
      second character - or in practice, this character's own old save loaded
      for five minutes to debug something else - wrote its children into the
      roster the main save reads. Nicollette1 arrived exactly that way.

      The save id lives in StorageUtil, which IS per-save (it rides in the
      co-save), so it is the one piece of state that can tell two playthroughs
      apart. Ints survive a reload; strings do not, which is why the FILENAME is
      derived from an Int rather than stored as one.

      Id 0 means "not yet claimed" and reads the legacy file, so nothing breaks
      in the window before EnsureSaveId runs on the first bootstrap. Id 1 is the
      save that owns the legacy file - see EnsureSaveId. }
    Int id = StorageUtil.GetIntValue(None, "SNKin_SaveId", 0)
    If id <= 1
        Return "SNKin_Parentage"
    EndIf
    Return "SNKin_Parentage_" + id
EndFunction

Function EnsureSaveId()
    { Claims a store for this playthrough, once, automatically.

      THE FIRST SAVE TO RUN THIS INHERITS THE EXISTING DATA. That is deliberate
      and was chosen over asking: on an install that has only ever had one
      character - the overwhelming majority - it is silently correct, and the
      alternative is a confusing question on first launch about a situation the
      player has never encountered.

      Every later save gets its own file and starts empty. The claim is recorded
      INSIDE the legacy file rather than in the co-save, because the question
      "has anyone claimed it" has to be answerable from a save that has never
      seen it. }
    If StorageUtil.GetIntValue(None, "SNKin_SaveId", 0) != 0
        Return
    EndIf

    If JsonUtil.GetIntValue("SNKin_Parentage", "claimedBy", 0) == 0
        StorageUtil.SetIntValue(None, "SNKin_SaveId", 1)
        JsonUtil.SetIntValue("SNKin_Parentage", "claimedBy", 1)
        JsonUtil.Save("SNKin_Parentage")
        Diag(LOG_INFO(), "This save now owns the existing kinship store.")
        Return
    EndIf

    ; Somebody else already owns it. Take a fresh file.
    ;
    ; RandomInt rather than a counter: a counter would have to live somewhere
    ; shared, and anything shared is precisely what this is escaping. A
    ; collision needs two saves to draw the same number out of two billion.
    Int id = Utility.RandomInt(2, 2000000000)
    StorageUtil.SetIntValue(None, "SNKin_SaveId", id)
    Diag(LOG_WARN(), "The existing kinship store belongs to another playthrough. " + \
        "This save starts a new one: SNKin_Parentage_" + id + ".json")
EndFunction

Function WriteStorePointer() Global
    { Tells the optional SKSE panel which file is live.

      The panel is a separate process-side reader with no access to StorageUtil,
      so it cannot derive the name itself. A one-key pointer file is the
      smallest thing that answers the question, and it is rewritten every
      bootstrap so it can never go stale.

      The DLL is told directly too, for the copy each save keeps: the pointer
      file lands a moment late, and a save made in that moment after switching
      characters would have kept the other character's records. }
    String store = StoreFile()
    SNKin_Native.SetLiveStore(store)
    JsonUtil.SetStringValue("SNKin_Current", "store", store)
    JsonUtil.Save("SNKin_Current")
EndFunction

Int Function SCHEMA() Global
    { Bumped whenever the on-disk key layout changes. See MigrateStore.

      2 -> 3 made the model PARENT-AGNOSTIC. Before it, a mother had a FormID
      and a reverse index while a father had only a name, so only mothers could
      be asked about their children.

      4 -> 5 folds people-roster duplicates created by load order changes. A
      light plugin's FormID encodes its position in the load order, so adding or
      removing any mod renumbers every ESL-sourced form and the roster filed the
      same follower again - one had four entries, three unselectable. Matched on
      name plus LOCAL id, never the decoded plugin name: the local is arithmetic
      and holds, the plugin name is a lookup a stale index answers wrongly.

      3 -> 4 added life stages. PURELY ADDITIVE, so it needs no migration code:
      stage, stageAt and stageLock are simply absent on an older store, every
      read supplies a default, and the first sweep backfills them from each
      child's birth stamp. MigrateStore falls through both of its branches for
      have == 3 and writes the new number, which is exactly right. }
    ; 5 -> 6 is ADDITIVE and needs no migration, for the same reason 3 -> 4 did
    ; not. source, birthGroup, bfName, uuid, priorRefs and priorUuids are all
    ; simply absent on an older store; every read supplies a default, and
    ; ChildSource in particular defaults to Fertility Mode because every record
    ; written before this existed came from that path.
    Return 6
EndFunction

String Function ParentPath(Int aiFormID) Global
    { Reverse index, one per parent, holding roster indices of their children.

      Replaces the schema 2 "mother.<id>.kids" and is used for BOTH parents.
      Also replaces the SNKin_IsMother StorageUtil flag entirely: the decorator
      now asks whether this list is non-empty instead of reading a flag off the
      actor. That is not a tidy-up - a flag has to be WRITTEN to an actor, and
      an actor who is not loaded cannot be written to, which is the same wall
      that made the web API unable to accept an absent mother. A list keyed by
      FormID in a file on disk has no such requirement. }
    Return "parent." + aiFormID + ".kids"
EndFunction

Int Function ChildIndex(String asName) Global
    { A child's record key is its POSITION IN OUR OWN ROSTER, not anything
      derived from its name. Returns -1 when the name is not on it.

      SCHEMA 1 BUILT THE KEY BY WALKING THE NAME CHARACTER BY CHARACTER -
      uppercase it, then keep only A-Z and 0-9. On the live save that produced
      mangled, lossy keys: Nicollette -> colLETTE, Toryy -> toYY,
      Ragnar -> aa, Rognir -> O, Inga -> A. The letters B, G, I, N, P and R
      were dropped everywhere, position-independently, and the surviving case
      was scrambled.

      The names themselves round-tripped PERFECTLY when passed through
      untouched - child.a.name really was "Inga" - so the corruption was
      entirely in the per-character rebuild. That is consistent with the
      case-insensitive string-table folding this stack is already scarred by,
      but the exact mechanism was never pinned down, and it does not need to
      be: nothing here decomposes a string any more, so there is no longer a
      place for it to happen.

      Indices are stable because we only ever APPEND to our roster. FMR's own
      PlayerChildRemove shifts its arrays, which is exactly why our roster is
      kept separately rather than mirroring its indices. }
    Return JsonUtil.StringListFind(StoreFile(), "roster", asName)
EndFunction

Bool Function HasChild(String asName) Global
    { True if this child is already accounted for - either recorded, or
      deliberately ignored by SeedPass because seeding was off when the mod was
      installed. Both mean "do not record this as a new birth". }
    If ChildIndex(asName) >= 0
        Return True
    EndIf
    Return JsonUtil.StringListFind(StoreFile(), "ignored", asName) >= 0
EndFunction

Function MigrateStore()
    { Brings the store up to the current schema.

      1 -> 2 WIPED, because the schema 1 keys were mangled beyond use and
      everything was regenerable: the child list comes from FMR, fathers are
      re-derived by the seed pass, bindings re-form on the next sweep.

      2 -> 3 MUST NOT WIPE, and the difference matters. By the time this ships,
      mothers have been entered BY HAND - and a hand-entered mother is the one
      thing in this store that cannot be recovered from anywhere. Wiping would
      silently destroy exactly the work the feature exists to make possible.
      So this converts in place. }
    Int have = JsonUtil.GetIntValue(StoreFile(), "schema", 0)
    If have == SCHEMA()
        Return
    EndIf

    ; A LOCK THAT CROSSES SCRIPT INSTANCES, which _sweeping does not.
    ;
    ; _sweeping is a member variable, so it guards one instance against itself
    ; and nothing against anyone else. There is routinely more than one: the
    ; quest OnInit, the alias OnInit and OnPlayerLoadGame all call Bootstrap
    ; with abForce, and orphaned quest instances from an earlier install add
    ; more. Eight concurrent sweeps were observed on the first live run.
    ;
    ; Measured again on the schema 4 -> 5 migration: two passes both read
    ; schema 4 before either wrote 5, and the repair ran twice. That was
    ; harmless only because RepairFormDrift is idempotent by construction - the
    ; migration before it called ClearAll, and two of those interleaving would
    ; have wiped what the other had just rebuilt.
    ;
    ; None-scoped StorageUtil is process-wide, so every instance sees the same
    ; flag. Papyrus has no try/finally, so a holder that dies mid-migration
    ; would deadlock the store forever - hence the staleness escape rather than
    ; a bare boolean.
    Float now = Utility.GetCurrentRealTime()
    Float held = StorageUtil.GetFloatValue(None, "SNKin_MigrateLock", 0.0)
    ; held > now means the value came from a previous session: real time counts
    ; from launch and resets, the same trap the Bootstrap debounce documents.
    If held > 0.0 && held <= now && (now - held) < 30.0
        Return
    EndIf
    StorageUtil.SetFloatValue(None, "SNKin_MigrateLock", now)

    If have < 2
        Diag(LOG_WARN(), "Store schema " + have + " -> " + SCHEMA() + \
            ": keys unusable, rebuilding from Fertility Mode.")
        JsonUtil.ClearAll(StoreFile())
        ClearBindings()
    ElseIf have == 2
        Diag(LOG_WARN(), "Store schema 2 -> 3: converting in place, keeping hand-entered parents.")
        MigrateTwoToThree()
    EndIf

    ; 2, 3 or 4 -> 5: fold roster duplicates a load order change created.
    ;
    ; Runs for any store old enough to have accumulated them, and is safe to run
    ; twice: it only touches entries whose FormID no longer resolves AND that
    ; have a live twin of the same form. Nothing is deleted without somewhere to
    ; point the references.
    If have >= 2 && have < 5
        Diag(LOG_WARN(), "Store schema " + have + " -> 5: checking the people roster for " + \
            "duplicates left by load order changes.")
        RepairFormDrift()
    EndIf

    JsonUtil.SetIntValue(StoreFile(), "schema", SCHEMA())
    JsonUtil.Save(StoreFile())
    ; Released only after the schema is written, so a second instance arriving
    ; now reads the new number and returns on the check above rather than on the
    ; lock. The lock covers the window; the schema covers everything after it.
    StorageUtil.SetFloatValue(None, "SNKin_MigrateLock", 0.0)
EndFunction

Function MigrateTwoToThree()
    { Rebuilds the reverse index under its new, parent-agnostic key.

      Schema 2 held it at "mother.<id>.kids" and only ever for mothers. Every
      child that already has a motherId keeps it - the forward record
      (child.N.mother / .motherId) is unchanged and is read as-is - it just
      gains an entry under ParentPath so the mother can still be asked what she
      bore.

      Fathers are NOT back-filled here. Schema 2 stored no father FormID, so
      there is nothing to convert; they are filled going forward by
      CaptureFatherRef, or by hand. }
    Int n = JsonUtil.StringListCount(StoreFile(), "roster")
    Int moved = 0
    Int i = 0
    While i < n
        Int motherId = JsonUtil.GetIntValue(StoreFile(), "child." + i + ".motherId", 0)
        If motherId != 0
            JsonUtil.IntListAdd(StoreFile(), ParentPath(motherId), i, False)
            ; Drop the old key so a later read cannot find two disagreeing
            ; answers for the same parent.
            JsonUtil.IntListRemove(StoreFile(), "mother." + motherId + ".kids", i, True)
            moved += 1
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Schema 3: carried " + moved + " recorded parent link(s) across.")
EndFunction

Function ClearBindings()
    { Drops SNKin_Bound from every spawned child so BindSpawnedChildren will
      look at them again. }
    If _store == None || FmPlus()
        ; FM+ has no SpawnedChildActorRefs: its summoned children are its own.
        Return
    EndIf
    Actor[] spawned = _store.SpawnedChildActorRefs
    If !spawned
        Return
    EndIf
    Int i = 0
    While i < spawned.Length
        If spawned[i] != None
            StorageUtil.SetIntValue(spawned[i], "SNKin_Bound", 0)
        EndIf
        i += 1
    EndWhile
EndFunction

Function StoreSetText(Actor akActor, String asField, String asValue) Global
    { Writes AND saves. JsonUtil holds the file in memory until Save() is
      called, so skipping it means the value survives exactly until the game
      exits - the same bug in a different disguise. }
    If akActor == None || asValue == ""
        Return
    EndIf
    JsonUtil.SetStringValue(StoreFile(), "actor." + akActor.GetFormID() + "." + asField, asValue)
    JsonUtil.Save(StoreFile())
EndFunction

String Function StoreGetText(Actor akActor, String asField) Global
    If akActor == None
        Return ""
    EndIf
    Return JsonUtil.GetStringValue(StoreFile(), "actor." + akActor.GetFormID() + "." + asField, "")
EndFunction

; ===========================================================================
; Diagnostics
; ===========================================================================

Function Diag(Int aiLevel, String asText) Global
    If aiLevel > LogLevel()
        Return
    EndIf
    MiscUtil.PrintConsole("[SNKin] " + asText)
    MiscUtil.WriteToFile(DiagPath(), "[" + Utility.GetCurrentGameTime() + "] " + asText + NL(), True, False)
EndFunction
