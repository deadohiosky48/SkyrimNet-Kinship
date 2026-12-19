#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

// THE KINSHIP WINDOW'S KEY (1.13), held by the DLL.
//
// Settings kinWindowHotkey (SkyrimNet's hotkey widget: the player clicks it and
// presses the key, and it stores a Windows VIRTUAL-KEY code) and
// kinWindowHotkeyModifier (a select: None, Left Shift, ...). Keyboard input
// reaches the game as DirectInput SCAN codes, so the key is converted here -
// the conversion is Relationships' Hotkey.cpp, which found the traps in it.
//
// Two callers bind it: Papyrus at every bootstrap (SNKin_Native.SetWindowHotkey)
// and a watcher that rereads Kinship's settings.yaml when SkyrimNet saves it,
// so a new key works a couple of seconds after Save, with no reload.
namespace Kinship::Hotkey {

    // kInputLoaded: listen to the keyboard. The sink only decides, and queues
    // the opening to the main thread.
    void Attach();

    // kDataLoaded: start the settings watcher. The first look is at once.
    void StartWatching();

    // Binds the key: a virtual key (0 or less unbinds) and a modifier option's
    // name. False, binding nothing, when the key has no keyboard scan code or
    // the modifier is not an option. Main thread.
    bool Bind(std::int32_t a_virtualKey, std::string_view a_modifier);

    // "None" or empty 0, "Left Shift" VK_LSHIFT, ... ; nothing for a name that
    // is not one of the manifest's options.
    std::optional<std::int32_t> ModifierFromName(std::string_view a_name);
}
