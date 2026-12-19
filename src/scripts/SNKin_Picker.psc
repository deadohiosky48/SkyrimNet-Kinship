Scriptname SNKin_Picker Hidden
{ In-game UI for assigning a parent to a child.

  EVERY DESIGN CHOICE HERE COMES FROM NPC Renamer (_CV_NPCRenamer), which
  solved this exact problem on this exact load order. Its lessons, in the order
  they matter:

  1. DO NOT DEPEND ON AN MCM PAGE RENDERING. SkyUI's mod registry is a Papyrus
     array capped at 128 entries. On a load order sitting at that ceiling a
     menu registers and can never display - and MCM Helper's keybind can then
     never be bound, because binding happens on the page. NPC Renamer works
     around it by registering its key directly in Papyrus, and so do we. The
     MCM page here is a convenience; the hotkey is the product.

  2. UILIB_1 PROVIDES BOTH WIDGETS WE NEED. ShowList gives a scrollable picker
     and ShowTextInput gives a text field, so there is no need for UIExtensions
     headers, MCM_ConfigBase (which lives only inside MCMHelper.bsa), or a
     custom UI. FMR ships UILIB_1.psc, so we compile against a real header
     rather than guessing native signatures.

  3. UILIB_1 MUST BE BORROWED FROM A FORM THAT HAS IT ATTACHED. Casting a Form
     to a script type only succeeds when that script is actually on that form,
     so "(Self as Form) as UILIB_1" is None for us. FMR's handler quest carries
     it - that is how FMR shows its own naming prompt - so we borrow it exactly
     as NPC Renamer does.

  Hidden with Global functions on purpose: nothing here is attached to a form,
  so the whole picker ships as loose scripts and needs no Creation Kit work.
  MCM Helper's keybinds.json can call a Global directly with
  CallGlobalFunction, and SNKin_Bridge forwards its own OnKeyDown here. }

; ===========================================================================
; UI plumbing
; ===========================================================================

UILIB_1 Function Lib() Global
    { The UILIB_1 instance, borrowed from Fertility Mode's handler quest.

      Returns None when FMR is absent, which is also when this whole mod is
      inert, so callers treat None as "say so and stop" rather than as a bug. }
    If Game.GetModByName("Fertility Mode.esm") == 255
        Return None
    EndIf
    UILIB_1 lib = Game.GetFormFromFile(0x0D62, "Fertility Mode.esm") as UILIB_1
    If lib != None
        Return lib
    EndIf
    ; FERTILITY MODE 3 FIXES AND UPDATES (FM+) REPLACES THE HANDLER QUEST'S
    ; SCRIPTS, and its replacement no longer carries UILIB_1 - so on FM+ the
    ; cast above is None, and every newborn was given a generated name without
    ; the box ever opening. FM+ attaches UILIB_1 to its own child-manager quest
    ; instead (_JSW_SUB_ChildManager), which is where its naming box comes from.
    If Game.GetModByName("Fertility Mode 3 Fixes and Updates.esp") != 255
        Return Game.GetFormFromFile(0x084E, "Fertility Mode 3 Fixes and Updates.esp") as UILIB_1
    EndIf
    Return None
EndFunction

Function Say(String asText) Global
    Debug.Notification("[Kinship] " + asText)
EndFunction

Function Diag(String asText) Global
    { A log line from the picker, which had none.

      SAY AND DIAG ARE NOT ALTERNATIVES. A notification is four seconds in the
      corner of a screen the player may not be looking at, and it is gone; the
      log is what is still there tomorrow when someone asks why a menu did
      something unexpected. The menu was the only part of this mod that wrote
      nothing at all, and the first adoption that did not happen is what proved
      that matters. }
    SNKin_Bridge.Diag(SNKin_Bridge.LOG_INFO(), "Picker: " + asText)
EndFunction

Function NoNamingBox(String asMother) Global
    { The naming box cannot open: say so, on screen and in the log.

      THIS WAS SILENT, and on Fertility Mode 3 Fixes and Updates it was every
      birth: no box, no line in the log, and a child named "<mother>'s son"
      that the player only found later in the panel. The birth notification is
      off by default, so nothing at all told the player a child was born. }
    If asMother != ""
        Say(asMother + " has given birth. Name the child in the F1 panel.")
    Else
        Say("A child was born. Name them in the F1 panel.")
    EndIf
    Diag("No UILib provider for the naming box; the child keeps a generated name. " + \
        "Fertility Mode's handler quest and FM+'s child manager both lack it.")
EndFunction

String Function AskChildNameFromList(String asWord, String asMother, String[] asNames) Global
    { Offers a list of names instead of a text field, the way Fertility Mode
      does in its VR path.

      FALLS BACK TO TYPING rather than failing. An empty pool means the names
      file is missing or every name in it is already taken, and being asked to
      type is a far better outcome than a menu with no rows in it.

      THE LIST ARRIVES PRE-FILTERED. NamePool removes names already on the
      roster, so the uniqueness check below should never fire; it is kept as a
      guard rather than as the mechanism, because a name reaching the roster
      between the pool being built and the box being answered is possible in
      principle and unfindable in practice if it lands. }
    ; LENGTH ONLY - NEVER "== None". Papyrus has no None array: comparing one
    ; raises "Cannot cast from None to String[]" at runtime, which compiles
    ; clean and appears nowhere but Papyrus.0.log. The caller now checks a count
    ; before it ever asks for this array, so what arrives here is always real.
    If asNames.Length == 0
        Return AskChildName(asWord, asMother)
    EndIf
    UILIB_1 provider = Lib()
    If provider == None
        NoNamingBox(asMother)
        Return ""
    EndIf
    String title = "Choose a name for your " + asWord
    If asMother != ""
        title = "Choose a name for " + asMother + "'s " + asWord
    EndIf
    Int pick = provider.ShowList(title, asNames, 0, 0)
    If pick < 0 || pick >= asNames.Length
        Return ""
    EndIf
    String chosen = asNames[pick]
    ; SAME UNIQUENESS RULE AS TYPING. The roster is keyed by name, so a repeat
    ; would be unfindable. Unreachable while the pool is filtered upstream -
    ; see the docstring.
    If JsonUtil.StringListFind(SNKin_Bridge.StoreFile(), "roster", chosen) >= 0
        Say("There is already a " + chosen + " in the family - pick another.")
        Return ""
    EndIf
    Return chosen
EndFunction

String Function AskChildName(String asWord, String asMother) Global
    { Asks the player to name a newborn. "" when they decline or UILIB is
      unavailable, which the caller treats as "generate one instead" rather
      than as a reason to keep asking. }
    UILIB_1 provider = Lib()
    If provider == None
        NoNamingBox(asMother)
        Return ""
    EndIf
    String title = "Name your " + asWord
    If asMother != ""
        title = "Name " + asMother + "'s " + asWord
    EndIf
    String given = provider.ShowTextInput(title, "")
    If given == ""
        Return ""
    EndIf
    ; A NAME THAT COLLIDES WITH AN EXISTING RECORD CANNOT BE USED, because the
    ; roster is keyed by name and the second entry would be unfindable. Told
    ; plainly rather than silently altered - the player picked that name and
    ; deserves to know it did not take.
    If JsonUtil.StringListFind(SNKin_Bridge.StoreFile(), "roster", given) >= 0
        Say("There is already a " + given + " on the family roster - try another name.")
        Return ""
    EndIf
    Return given
EndFunction

Int Function Pick(String asTitle, String[] asOptions, Bool abCancelRow = True) Global
    { One list prompt. Returns the chosen index, or -1 if cancelled.

      ShowList takes a start index and a default index; both 0 puts the cursor
      on the first row, which is what every caller here wants.

      EVERY LIST ENDS IN A CANCEL ROW unless it already has its own way out
      (abCancelRow False, for the yes/no confirmations). UILib's list has no
      reliable back key, and a player who opened the wrong flow had no way out
      of it but to answer a question that made no sense - one report ended with
      the game force-closed rather than name a child as its own parent. }
    ; NOT "ui" - UI is a known Papyrus script (UI.OpenCustomMenu and friends)
    ; and a local of that name fails to compile.
    UILIB_1 provider = Lib()
    If provider == None || !asOptions || asOptions.Length == 0
        Return -1
    EndIf
    String[] rows = asOptions
    If abCancelRow
        rows = Utility.CreateStringArray(asOptions.Length + 1, "")
        Int i = 0
        While i < asOptions.Length
            rows[i] = asOptions[i]
            i += 1
        EndWhile
        rows[asOptions.Length] = "Cancel"
    EndIf
    Int chosen = ShowListOnce(provider, asTitle, rows)
    If chosen == -2
        ; Stuck. Unstick it once and ask again; a second failure is reported
        ; rather than looped on.
        UnstickLib(provider)
        chosen = ShowListOnce(provider, asTitle, rows)
        If chosen == -2
            Say("Fertility Mode's menu library is not responding - use the F1 panel instead.")
            SNKin_Bridge.Diag(SNKin_Bridge.LOG_WARN(), "Hotkey menu: UILib still closes every " + \
                "list at once after being reset. The F1 panel does everything this menu does.")
            Return -1
        EndIf
    EndIf
    If chosen >= asOptions.Length
        Return -1
    EndIf
    Return chosen
EndFunction

Int Function ShowListOnce(UILIB_1 akLib, String asTitle, String[] asRows) Global
    { ShowList, telling a refusal apart from a choice. Returns -2 when UILib
      answered without opening a list at all.

      UILIB_1 KEEPS A "MENU OPEN" FLAG IN ITS SAVED STATE, and while it is set
      every ShowList returns -1 at once without showing anything. A menu that
      never reported closing - a force-quit mid-menu, a menu torn down by
      another one - can leave it set, and it rides in the save from then on.
      The flag lives in Fertility Mode's quest, which is why reinstalling
      Kinship never cleared it: the hotkey simply did nothing, with no message,
      on every press.

      No person answers a list in a quarter of a second, so an instant -1 is
      the library refusing, not the player cancelling. }
    Float started = Utility.GetCurrentRealTime()
    Int chosen = akLib.ShowList(asTitle, asRows, 0, 0)
    If chosen < 0 && (Utility.GetCurrentRealTime() - started) < 0.25
        Return -2
    EndIf
    Return chosen
EndFunction

Function UnstickLib(UILIB_1 akLib) Global
    { Clears UILib's stuck "menu open" flag through UILib's own handlers.

      The flag is private, but both close events set it false, and the events
      are ordinary mod events: register the library's own handlers for them,
      send them, and let UILIB_1 reset itself. A list or text prompt still
      waiting on that flag then finishes and unregisters as it normally would;
      the registrations are dropped here too in case none was waiting.

      Safe to send at a keypress: no UILib menu is open then, so no other
      mod's prompt is listening to be closed by mistake. }
    akLib.RegisterForModEvent("UILIB_1_listMenuClose", "OnListMenuClose")
    akLib.RegisterForModEvent("UILIB_1_textInputClose", "OnTextInputClose")
    akLib.SendModEvent("UILIB_1_listMenuClose", "", -1.0)
    akLib.SendModEvent("UILIB_1_textInputClose", "", 1.0)
    Utility.WaitMenuMode(0.5)
    akLib.UnregisterForModEvent("UILIB_1_listMenuClose")
    akLib.UnregisterForModEvent("UILIB_1_textInputClose")
    SNKin_Bridge.Diag(SNKin_Bridge.LOG_WARN(), "Hotkey menu: Fertility Mode's menu library " + \
        "was stuck with a menu marked open and closed every list at once. Reset it.")
EndFunction

; ===========================================================================
; Entry points
;
; These three are what MCM Helper's keybinds.json and SNKin_Bridge call.
; ===========================================================================

Function OpenMenu() Global
    { The hotkey lands here: one key, then choose what to do.

      A single key rather than three separate binds, because a mod that asks
      the player to remember three scan codes for something they will use a
      handful of times has designed for the author, not the player.

      ONE MENU PER PRESS, ENFORCED PROCESS-WIDE, and this is a fix rather than
      a precaution. Every quest instance of this mod registers the hotkey in
      Bootstrap - a live log shows it armed SEVEN times in one game process,
      because orphaned instances from earlier installs bootstrap alongside the
      current one, which the sweep lock already documents. Every one of them
      answers the keypress.

      That was survivable while all instances ran the same code. It stopped
      being survivable the moment a build changed mid-session: the menu you are
      looking at is built by whichever instance won, the row you click is
      handed to ALL of them, and an instance running the previous build maps
      that row number onto its own, different list. Choosing the last entry
      then runs something else entirely - which is exactly what "the popup
      seems broken" looked like.

      Same shape as the sweep lock, including the staleness escape: Papyrus has
      no try/finally, so a holder that died mid-menu must not wedge the hotkey
      forever. Sixty seconds, because a menu is something a person answers. }
    ; NO UI PROVIDER IS NOT A SILENT FAILURE ANY MORE, and this one is on us.
    ;
    ; Lib() borrows UILib from FERTILITY MODE's own handler quest, because that
    ; is where this mod could reliably find an instance of it. So without
    ; Fertility Mode there is no menu AT ALL - which nobody noticed while a
    ; fertility mod was effectively required, and which 1.9.0 turned into a
    ; contradiction the moment it started supporting installs that have none.
    ; The hotkey simply did nothing, with no message and no log line.
    ;
    ; The F1 panel needs none of this and can do the same job, so say so.
    If Lib() == None
        Say("The hotkey menu needs Fertility Mode's UI library - use the F1 panel instead.")
        SNKin_Bridge.Diag(SNKin_Bridge.LOG_WARN(), "Hotkey menu: no UILib provider. It is " + \
            "borrowed from Fertility Mode's handler quest, which is not present. " + \
            "Everything the menu does is also in the SKSE panel (F1), including " + \
            "taking in an adopted child.")
        Return
    EndIf

    Float lockNow = Utility.GetCurrentRealTime()
    Float held = StorageUtil.GetFloatValue(None, "SNKin_MenuLock", 0.0)
    ; held > now means it came from a previous session - real time counts from
    ; launch and resets, the same trap the sweep lock documents.
    If held > 0.0 && held <= lockNow && (lockNow - held) < 60.0
        Return
    EndIf
    StorageUtil.SetFloatValue(None, "SNKin_MenuLock", lockNow)

    ; READ THE CROSSHAIR BEFORE ANY MENU OPENS, not after.
    ;
    ; Both crosshair actions used to read it on the far side of a list prompt,
    ; which asks the player to keep an NPC under a crosshair they can no longer
    ; see while they read a menu. The press is the moment the player is aiming
    ; at someone; that is the moment worth trusting.
    Actor aimedAt = Game.GetCurrentCrosshairRef() as Actor

    Int pending = CountUnresolved()
    Int future = SNKin_Bridge.CountFutureChildren()
    Int broken = SNKin_Bridge.CountBrokenRecords()
    String[] actions = new String[7]
    ; Listed FIRST and with its count, because it is the only entry that is
    ; time-sensitive: an unresolved shortlist is a question the game already
    ; asked and is waiting on.
    actions[0] = "Choose a mother (" + pending + " waiting)"
    actions[1] = "Assign the person under my crosshair"
    actions[2] = "Assign someone tracked by Fertility Mode"
    actions[3] = "Show what is recorded"
    actions[4] = "Records from a later save (" + future + ")"
    ; Carries its count so the entry answers its own question. Adding or
    ; removing any light plugin renumbers every ESL-sourced form on the roster,
    ; which for anyone running custom followers happens routinely - so this is a
    ; normal maintenance action, not an emergency tool.
    actions[5] = "Repair records broken by a load order change (" + broken + ")"
    ; THE CROSSHAIR IS THE ONLY SENSIBLE WAY IN for an adoption. The panel can
    ; take a FormID, but a player who has just adopted a child is standing in
    ; front of them and does not know their form id - the same reasoning that
    ; makes the crosshair the primary path for assigning a parent.
    actions[6] = "Take the child under my crosshair into the family"
    Int pick = Pick("Kinship", actions)
    ; SAY WHICH ROW CAME BACK, AND WHAT THIS BUILD THINKS IT MEANS. The first
    ; report of the adoption entry running the wrong action left no trace at
    ; all in the log - the menu is the one part of this mod that was completely
    ; silent, and it is the part where two builds can disagree. One line.
    If pick >= 0 && pick < actions.Length
        SNKin_Bridge.Diag(SNKin_Bridge.LOG_INFO(), "Menu: row " + pick + " of " + \
            actions.Length + " -> " + actions[pick])
    Else
        SNKin_Bridge.Diag(SNKin_Bridge.LOG_DEBUG(), "Menu: closed without a choice (" + pick + ").")
    EndIf
    If pick == 0
        ResolveUncertain()
    ElseIf pick == 1
        AssignCrosshairParent(aimedAt)
    ElseIf pick == 2
        AssignRemoteParent()
    ElseIf pick == 3
        ShowRoster()
    ElseIf pick == 4
        ReviewFuture()
    ElseIf pick == 5
        RepairRecords()
    ElseIf pick == 6
        AdoptCrosshairChild(aimedAt)
    EndIf
    StorageUtil.SetFloatValue(None, "SNKin_MenuLock", 0.0)
EndFunction

Function AdoptCrosshairChild(Actor akWho) Global
    { Point at a child you have already adopted - through Hearthfire or any
      other mod - and Kinship starts keeping their record.

      CONFIRMED FIRST, because it is a write the player cannot see the result
      of from where they are standing, and because pointing at the wrong NPC in
      a crowded room is easy. Undoing it is Forget in the panel, which
      tombstones rather than deletes, but a confirmation is cheaper than an
      explanation.

      NOTHING HERE ASKS WHICH MOD ADOPTED THEM. Hearthfire, an adoption
      overhaul, a follower mod's orphan - the record is the same, and asking
      would make this depend on the part of a load order that varies most.

      akWho IS CAPTURED AT THE KEYPRESS by OpenMenu, not read here. The
      crosshair the player was aiming at when they reached for the hotkey is
      the one they mean; what is under it after two menus have been read is
      anyone's guess. }
    Actor who = akWho
    If who == None
        Say("Nothing was under your crosshair when you opened the menu.")
        Diag("nothing was under the crosshair at the keypress")
        Return
    EndIf
    If who == Game.GetPlayer()
        Say("That is you.")
        Diag("the crosshair was on the player")
        Return
    EndIf
    String nm = who.GetDisplayName()
    ; EVERY EXIT FROM HERE IS LOGGED, and that is a direct response to the
    ; first live attempt: it recorded nobody and left NOTHING in the log to say
    ; whether this function had even run. A path whose failures are invisible
    ; cannot be diagnosed from a save that has already moved on.
    Diag("chose " + nm + " (" + who.GetFormID() + ")")
    ; BORN OR TAKEN IN, asked here rather than assumed (1.12.1). Every child
    ; recorded this way used to be described as adopted, including one a
    ; female player had borne herself.
    String borne = "Yes - I fathered " + nm
    If Game.GetPlayer().GetActorBase().GetSex() == 1
        borne = "Yes - I gave birth to " + nm
    EndIf
    String[] confirm = new String[3]
    confirm[0] = borne
    confirm[1] = "Yes - I took " + nm + " in"
    confirm[2] = "No"
    Int answer = Pick("Record " + nm + " as your child?", confirm, False)
    If answer != 0 && answer != 1
        Diag("declined at the confirmation for " + nm)
        Return
    EndIf
    Int kind = SNKin_Bridge.KIND_ADOPTIVE()
    If answer == 0
        kind = SNKin_Bridge.KIND_BIRTH()
    EndIf
    If SNKin_Bridge.AdoptChild(who, -1, kind)
        Say(nm + " is now recorded as your child.")
    Else
        ; The bridge has already logged WHICH of the four refusals this was, at
        ; error level, with the name. Repeating it in a corner notification that
        ; disappears in four seconds would not help anyone fix it.
        Say("Could not record " + nm + " - see snkin.log.")
    EndIf
EndFunction

Function RepairRecords() Global
    { Folds roster entries a load order change split into duplicates.

      Safe to run at any time and safe to run twice: it only touches records
      whose FormID no longer resolves AND that have a live counterpart to point
      at. Nothing is ever deleted without somewhere for its references to go. }
    Int broken = SNKin_Bridge.CountBrokenRecords()
    If broken == 0
        Say("Nothing to repair - every recorded person still resolves.")
        Return
    EndIf
    String[] confirm = new String[2]
    confirm[0] = "Repair " + broken + " broken record(s)"
    confirm[1] = "Leave them alone"
    If Pick("Repair records?", confirm, False) != 0
        Return
    EndIf
    Int fixedCount = SNKin_Bridge.RepairFormDrift()
    If fixedCount > 0
        Say(fixedCount + " record(s) repaired.")
    Else
        ; Every broken record was one whose person is simply not present in this
        ; load order any more. Saying "0 repaired" without that explanation
        ; reads as a failure rather than as nothing being wrong.
        Say("No repairs possible - those people are not in this load order.")
    EndIf
EndFunction

Function ReviewFuture() Global
    { The keep-or-delete prompt for records dated after this save point.

      TWO DELIBERATE STEPS, and the second names the consequence in full. This
      is the only destructive action in the mod, and the situation it fires in -
      "I loaded an old save for a minute" - is exactly the one where a hasty
      yes would cost a family that took days of play to build.

      SkyrimNet asks a similar question about its own history, and it would be
      neater to inherit the answer than to ask twice. It exposes no such event,
      so we ask separately and say plainly what OUR yes destroys, because the
      two are not the same thing: theirs is memories, ours is the record of
      which NPCs are whose children. }
    Int n = SNKin_Bridge.CountFutureChildren()
    If n == 0
        Say("Nothing recorded after this point - the timeline looks consistent.")
        Return
    EndIf

    String[] first = new String[2]
    first[0] = "Keep them (I am going back to a later save)"
    first[1] = "Review deleting them"
    If Pick(n + " child record(s) are dated after this save", first, False) != 1
        Return
    EndIf

    ; Name them, so the choice is made against actual children rather than a
    ; count. UILIB_1 shows one row per line.
    String[] names = StringUtil.Split(SNKin_Bridge.FutureChildNames(), StringUtil.AsChar(10))
    Pick("These would be deleted", names)

    String[] confirm = new String[2]
    confirm[0] = "No, keep them"
    confirm[1] = "Yes - permanently delete these " + n + " record(s)"
    If Pick("This erases who their parents were, for good", confirm, False) == 1
        Int gone = SNKin_Bridge.ForgetFutureChildren()
        Say(gone + " record(s) deleted.")
    EndIf
EndFunction

Int Function CountUnresolved() Global
    { How many children were recorded with a shortlist AND still have no mother.

      BOTH HALVES, because the shortlist outlives the question. It is kept
      after a mother is established on purpose - deleting it on assignment is
      in the backlog as a mistake an early build of the panel made - so
      counting shortlists alone reports children who were settled long ago as
      still waiting, and invites the player to overwrite them. See
      ResolveUncertain, where that actually happened. }
    String f = SNKin_Bridge.StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")
    Int count = 0
    Int i = 0
    While i < n
        If JsonUtil.IntListCount(f, "child." + i + ".candidates") > 0 \
                && JsonUtil.GetIntValue(f, "child." + i + ".motherId", 0) == 0
            count += 1
        EndIf
        i += 1
    EndWhile
    Return count
EndFunction

Function ResolveUncertain() Global
    { Resolves a child whose mother could not be told apart at the time.

      This is the payoff for keeping the shortlist. Two mothers who give birth
      in the same in-game minute mature in the same minute ten days later, so
      the automatic path cannot separate them and refuses to guess - but it
      knows it was one of these two. Choosing between two named women is a
      question the player can actually answer; "which of Skyrim's NPCs bore
      this child" is not. }
    String f = SNKin_Bridge.StoreFile()
    Int n = JsonUtil.StringListCount(f, "roster")

    ; Collect the children still waiting, remembering which roster index each
    ; row maps back to.
    Int[] idxOf = Utility.CreateIntArray(32, -1)
    String[] rows = Utility.CreateStringArray(32, "")
    Int count = 0
    Int i = 0
    While i < n && count < 32
        Int c = JsonUtil.IntListCount(f, "child." + i + ".candidates")
        ; A CHILD WHO ALREADY HAS A MOTHER IS NOT WAITING FOR ONE, and offering
        ; them here did real damage on a live save: a child whose mother had
        ; been established months earlier was still listed, because the
        ; shortlist that failed to identify her at the time is kept
        ; deliberately - it is evidence, and an early build that deleted it on
        ; assignment is recorded in the backlog as a LOSS.
        ;
        ; So the shortlist stays and the question goes away. Answering it could
        ; only ever overwrite a settled answer with a guess this mod already
        ; knew it could not make - which is exactly what happened: a correct
        ; mother replaced by a candidate, from a menu that presented itself as
        ; an open question.
        ;
        ; The panel had this right from the start - Store::Child::NeedsMother
        ; tests both halves - and this side did not.
        If c > 0 && JsonUtil.GetIntValue(f, "child." + i + ".motherId", 0) == 0
            idxOf[count] = i
            rows[count] = JsonUtil.StringListGet(f, "roster", i) + "   (" + c + " possible mothers)"
            count += 1
        EndIf
        i += 1
    EndWhile

    If count == 0
        Say("Nothing waiting - every child either has a mother or never had a shortlist.")
        Return
    EndIf

    String[] shown = Utility.CreateStringArray(count, "")
    Int j = 0
    While j < count
        shown[j] = rows[j]
        j += 1
    EndWhile
    Int pickChild = Pick("Which child?", shown)
    If pickChild < 0
        Return
    EndIf
    Int childIdx = idxOf[pickChild]
    String childName = JsonUtil.StringListGet(f, "roster", childIdx)

    ; Offer only that child's shortlist. The names were stored alongside the
    ; FormIDs at record time precisely so this list can be shown without the
    ; candidates being loaded - they are usually nowhere near the player.
    Int nc = JsonUtil.IntListCount(f, "child." + childIdx + ".candidates")
    String[] names = Utility.CreateStringArray(nc, "")
    Int k = 0
    While k < nc
        names[k] = JsonUtil.StringListGet(f, "child." + childIdx + ".candidateNames", k)
        k += 1
    EndWhile
    Int pickMother = Pick("Who bore " + childName + "?", names)
    If pickMother < 0
        Return
    EndIf

    Int formId = JsonUtil.IntListGet(f, "child." + childIdx + ".candidates", pickMother)
    If SNKin_Bridge.SetParentByIdStatic(childName, formId, 0)
        Say(childName + "'s mother is " + names[pickMother] + ".")
    Else
        Say("Could not record that - see snkin.log.")
    EndIf
EndFunction

Function AssignCrosshairParent(Actor akWho) Global
    { Point at someone and press the key: they become a parent of a child you
      then choose.

      THE CROSSHAIR IS THE PRIMARY PATH because it needs no candidate list at
      all - the hard part of "which of Skyrim's NPCs is this" is answered by
      the player looking at them. AssignRemoteParent covers the ones you cannot
      walk to.

      akWho IS CAPTURED AT THE KEYPRESS, in OpenMenu. This used to read the
      crosshair here, after the menu - which works only because the player
      usually has not moved, and quietly picks up whoever they HAVE moved onto
      when they have. }
    Actor who = akWho
    If who == None
        Say("Nothing was under your crosshair when you opened the menu.")
        Diag("assign-parent: nothing was under the crosshair at the keypress")
        Return
    EndIf
    If who == Game.GetPlayer()
        Say("That is you. Point at the other parent.")
        Return
    EndIf
    Diag("assign-parent: " + who.GetDisplayName() + " (" + who.GetFormID() + ")")

    ; ASK WHICH WAY ROUND, unless the store already answers it. Pointing at
    ; your own child and choosing this entry is the natural mistake - it is
    ; the entry that mentions the crosshair - and it used to lead straight to
    ; "which child is <the child> a parent of?", with themselves in the list.
    Int id = who.GetFormID()
    String f = SNKin_Bridge.StoreFile()
    Int asChild = JsonUtil.GetIntValue(f, "ref." + id + ".child", -1)
    If asChild >= 0 && JsonUtil.GetIntValue(f, "child." + asChild + ".hidden", 0) == 1
        Say(who.GetDisplayName() + "'s record was forgotten. Restore it in the F1 panel, " + \
            "under Forgotten records.")
        Diag("assign-parent: " + who.GetDisplayName() + " is forgotten record " + asChild)
        Return
    EndIf
    If asChild < 0 && JsonUtil.IntListCount(f, SNKin_Bridge.ParentPath(id)) == 0
        String nm = who.GetDisplayName()
        String[] ways = new String[2]
        ways[0] = nm + " is my child"
        ways[1] = nm + " is a parent of one of my children"
        Int way = Pick("Who is " + nm + "?", ways)
        If way == 0
            AdoptCrosshairChild(who)
            Return
        ElseIf way != 1
            Return
        EndIf
    EndIf
    AssignTo(who)
EndFunction

Function AssignRemoteParent() Global
    { For a parent who is nowhere near you - the common case when filling in
      history. Offers everyone Fertility Mode has tracked, which is the only
      list of plausible parents available without another mod's data. }
    Actor who = PickTrackedActor()
    If who == None
        Return
    EndIf
    AssignTo(who)
EndFunction

Function ShowRoster() Global
    { Read-only: every child and what is recorded for them. Exists because the
      first question anyone asks is "what does it already think?", and until
      now the only answer was a PowerShell call. }
    Int n = JsonUtil.StringListCount(SNKin_Bridge.StoreFile(), "roster")
    If n == 0
        Say("No children recorded yet.")
        Return
    EndIf
    String[] rows = RosterRows(n)
    Pick("Recorded children (" + n + ")", rows)
EndFunction

; ===========================================================================
; The flow
; ===========================================================================

Function AssignTo(Actor akParent) Global
    { Shared tail of both entry points: choose the child, choose the role,
      confirm, write. }
    Int n = JsonUtil.StringListCount(SNKin_Bridge.StoreFile(), "roster")
    If n == 0
        Say("No children recorded yet - nothing to assign.")
        Return
    EndIf

    Int childIdx = PickChild(akParent.GetDisplayName(), n)
    If childIdx < 0
        Return
    EndIf
    String childName = JsonUtil.StringListGet(SNKin_Bridge.StoreFile(), "roster", childIdx)
    If JsonUtil.GetIntValue(SNKin_Bridge.StoreFile(), "child." + childIdx + ".refId", 0) == akParent.GetFormID()
        Say(childName + " cannot be their own parent.")
        Diag("assign-parent: refused " + childName + " as their own parent")
        Return
    EndIf

    Int isFather = PickRole(akParent, childName)
    If isFather < 0
        Return
    EndIf

    ; Confirm before writing. A wrong parent is permanent and renders in the
    ; child's own bio as established fact - the same asymmetry that makes the
    ; automatic path fail closed rather than guess.
    String role = "mother"
    If isFather == 1
        role = "father"
    EndIf
    String[] yesNo = new String[2]
    yesNo[0] = "Yes - record it"
    yesNo[1] = "No - cancel"
    If Pick(akParent.GetDisplayName() + " is " + childName + "'s " + role + "?", yesNo, False) != 0
        Return
    EndIf

    If SNKin_Bridge.SetParentStatic(childName, akParent, isFather)
        Say(childName + "'s " + role + " is now " + akParent.GetDisplayName() + ".")
    Else
        Say("Could not record that - see snkin.log.")
    EndIf
EndFunction

Int Function PickChild(String asParentName, Int aiCount) Global
    { Lists every child WITH what is already recorded, so the player can see at
      a glance which ones still need a parent rather than picking blind. }
    Return Pick("Which child is " + asParentName + " a parent of?", RosterRows(aiCount))
EndFunction

String[] Function RosterRows(Int aiCount) Global
    { One row per child: name, then mother and father or a dash.

      Deliberately shows BOTH parents even when only one is being set - seeing
      "Toryy   mother: - / father: Haruk" is what tells you the entry is half
      done. }
    String f = SNKin_Bridge.StoreFile()
    String[] rows = Utility.CreateStringArray(aiCount, "")
    Int i = 0
    While i < aiCount
        String m = JsonUtil.GetStringValue(f, "child." + i + ".mother", "")
        String d = JsonUtil.GetStringValue(f, "child." + i + ".father", "")
        If m == ""
            m = "-"
        EndIf
        If d == ""
            d = "-"
        EndIf
        rows[i] = JsonUtil.StringListGet(f, "roster", i) + "   (mother: " + m + " / father: " + d + ")"
        i += 1
    EndWhile
    Return rows
EndFunction

Int Function PickRole(Actor akParent, String asChildName) Global
    { Mother or father. Returns 0, 1, or -1 for cancelled.

      THE ACTOR'S SEX ONLY CHOOSES WHICH OPTION IS LISTED FIRST - it never
      decides. Parentage in this mod is recorded by FormID on both sides
      precisely so a female player's children can have an NPC father, and a UI
      that inferred the role from sex would quietly re-introduce the assumption
      the storage model just removed. }
    String[] roles = new String[2]
    Int femaleFirst = 0
    If akParent.GetActorBase().GetSex() == 1
        femaleFirst = 1
    EndIf
    If femaleFirst == 1
        roles[0] = "Mother of " + asChildName
        roles[1] = "Father of " + asChildName
    Else
        roles[0] = "Father of " + asChildName
        roles[1] = "Mother of " + asChildName
    EndIf
    Int pick = Pick("What is " + akParent.GetDisplayName() + " to " + asChildName + "?", roles)
    If pick < 0
        Return -1
    EndIf
    ; Map the chosen row back through the ordering above.
    If femaleFirst == 1
        Return pick        ; 0 mother, 1 father
    EndIf
    Return 1 - pick        ; 0 father, 1 mother
EndFunction

; ===========================================================================
; Candidates
; ===========================================================================

Actor Function PickTrackedActor() Global
    { Everyone Fertility Mode is tracking, women and men in one list.

      TrackedActors holds the women it follows cycles for; TrackedFathers holds
      the men it has recorded as fathers. Together they are the only list of
      plausible parents obtainable without taking a dependency on another mod,
      and they cost nothing because this mod already reads both arrays.

      Capped at 128 rows: Papyrus arrays cannot exceed that, FMR's own tracking
      ceiling is 256, and a list longer than a screen is not a picker anyway.
      When it overflows, say so rather than silently truncating. }
    _JSW_BB_Storage store = SNKin_Bridge.ResolveStorage()
    If store == None
        Say("Fertility Mode not found.")
        Return None
    EndIf

    Form[] women = store.TrackedActors
    Form[] men = store.TrackedFathers
    ; `new Actor[128]`, not Utility.CreateActorArray - PapyrusUtil provides
    ; Create*Array for Form, Alias, Int, Float, String and Bool but NOT Actor.
    ; A literal-size `new` is the only way to size an Actor array.
    Actor[] found = new Actor[128]
    String[] rows = Utility.CreateStringArray(128, "")
    Int count = 0

    count = Gather(women, found, rows, count, "")
    count = Gather(men, found, rows, count, "")

    If count == 0
        Say("Fertility Mode is not tracking anyone yet.")
        Return None
    EndIf

    ; Trim to what was actually filled - ShowList would otherwise render blanks.
    String[] shown = Utility.CreateStringArray(count, "")
    Int i = 0
    While i < count
        shown[i] = rows[i]
        i += 1
    EndWhile

    Int pick = Pick("Tracked by Fertility Mode (" + count + ")", shown)
    If pick < 0
        Return None
    EndIf
    Return found[pick]
EndFunction

Int Function Gather(Form[] akSource, Actor[] akInto, String[] asRows, Int aiCount, String asTag) Global
    { Appends the non-empty, non-duplicate actors from one FMR array. Returns
      the new count. Duplicates matter: a woman can appear in both arrays on a
      female-player save. }
    If !akSource
        Return aiCount
    EndIf
    Int n = aiCount
    Int i = 0
    While i < akSource.Length && n < akInto.Length
        Actor a = akSource[i] as Actor
        If a != None && akInto.Find(a) < 0
            akInto[n] = a
            String sex = " (m)"
            If a.GetActorBase().GetSex() == 1
                sex = " (f)"
            EndIf
            asRows[n] = a.GetDisplayName() + sex + asTag
            n += 1
        EndIf
        i += 1
    EndWhile
    Return n
EndFunction
