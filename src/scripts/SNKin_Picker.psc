Scriptname SNKin_Picker Hidden
{ The FALLBACK naming box, on Fertility Mode's UILib, and Kinship's on-screen
  notices.

  Kinship's own naming box (SNKin_Native.AskChildNameUI) comes first; this one
  opens when that one cannot. The hotkey menu that used to live here was
  retired in 1.13: the Kinship window does everything it did.

  UILIB_1 MUST BE BORROWED FROM A FORM THAT HAS IT ATTACHED. Casting a Form to
  a script type only succeeds when that script is actually on that form, so
  "(Self as Form) as UILIB_1" is None for us. Fertility Mode's handler quest
  carries it - that is how it shows its own naming prompt - so we borrow it,
  as NPC Renamer (_CV_NPCRenamer) does.

  Hidden with Global functions on purpose: nothing here is attached to a form,
  so it ships as a loose script and needs no Creation Kit work. }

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
    { A log line from the naming box, which had none.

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
      that the player only found later. The birth notification is
      off by default, so nothing at all told the player a child was born. }
    If asMother != ""
        Say(asMother + " has given birth. Name the child in the Kinship window.")
    Else
        Say("A child was born. Name them in the Kinship window.")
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
