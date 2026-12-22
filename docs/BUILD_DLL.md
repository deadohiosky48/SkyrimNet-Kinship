# Building the SKSE plugin

`SkyrimNetKinship.dll` is **required** since 1.11. It holds the Kinship window
and its hotkey, the naming box, growing up, SkyrimNet's family lookups, the read
API for other mods, and each save's own copy of the records. The page itself is
plain HTML in `ui/kinship/`, with no build step.

---

## Architecture, and the one rule that matters

**Papyrus is the only writer.**

`SNKin_Parentage.json` is owned by PapyrusUtil's JsonUtil, which holds the whole
document in memory and flushes it on `Save()`. If this DLL wrote the file
directly, the next Papyrus save would overwrite the change without noticing —
and the scripts write on every sweep, so that is a real data-loss race.

So:

| Direction | Route |
|---|---|
| Read | DLL parses the JSON directly, when its write time has moved |
| Write | DLL calls `SNKin_Bridge` Globals through `DispatchStaticCall` |

The window and the scripts therefore execute **identical** write code.

`DispatchStaticCall` can only invoke **Global** Papyrus functions. That is why
`SetParentStatic`, `SetParentByIdStatic` and `ClearParentStatic` exist as
Globals: this DLL has no quest reference to call an instance function on.

---

## Prerequisites

None of this is installed on the development machine as of 2026-08-16.

1. **Visual Studio Build Tools 2022** with *Desktop development with C++*
   (MSVC v143 and the Windows 11 SDK). ~5–8 GB.
2. **CMake** 3.21+ — bundled with the above, or standalone.
3. **vcpkg**:
   ```
   git clone https://github.com/microsoft/vcpkg
   .\vcpkg\bootstrap-vcpkg.bat
   setx VCPKG_ROOT C:\path\to\vcpkg
   ```
4. **CommonLibSSE-NG**, into `SKSE_Source/extern/CommonLibSSE-NG`:
   ```
   git clone https://github.com/alandtse/CommonLibVR.git --branch ng --recursive SKSE_Source/extern/CommonLibSSE-NG
   ```

   **Use a checkout from 23 Aug 2026 or later.** Skyrim AE 1.7.104 ships
   Address Library format 5, and SKSE there loads only plugins that declare
   support for it (`kVersionIndependentEx_AddressLibraryV5`, which CommonLib
   sets by default from that date). Releases 1.9.3 through 1.9.8 shipped a DLL
   built against a 16 Aug checkout and fail to load on 1.7.104. 1.9.9 and 1.10.0
   were built against `4ed481641` (13 Oct 2026). `tools/check.ps1` verifies the
   flag in the built DLL.

   **Licence.** CommonLibSSE-NG relicensed from MIT to GPL-3.0-or-later on
   20 Aug 2026 (`cf24ab81c`), so every DLL built from a checkout this recent is a
   GPL work. That is why `SKSE_Source/` is GPL (see `LICENSE` and `COPYING.txt`)
   and why the packager ships `COPYING.txt` in every archive.

Magelight UI's API header (MIT) is already in `SKSE_Source/include/MagelightUI/`.
It finds the host at runtime, so there is nothing to link against.

---

## Build

Use the script. It handles three traps that cost an afternoon on first contact:

```bash
pwsh -ExecutionPolicy Bypass -File "tools\build-dll.ps1" -Setup
```

then, from there on:

```bash
pwsh -ExecutionPolicy Bypass -File "tools\build-dll.ps1" -Deploy
```

Output: `SkyrimNetKinship.dll` → the deploy folder's `SKSE/Plugins/`.

### The three traps

1. **`cmake` is not on PATH.** Visual Studio bundles it under
   `Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/`, and *only a
   Developer PowerShell puts it on PATH*. A normal shell gives
   `The term 'cmake' is not recognized`. The script locates it through
   `vswhere` so no Developer shell is needed.

2. **`%VCPKG_ROOT%` is CMD syntax.** In PowerShell it does not expand, so
   `-DCMAKE_TOOLCHAIN_FILE=%VCPKG_ROOT%/...` silently becomes a bare relative
   path and cmake fails describing something unrelated. PowerShell needs
   `$env:VCPKG_ROOT`. *(An earlier version of this document had the CMD form —
   that was the bug, not the reader.)*

3. **CommonLibSSE-NG must be cloned `--recursive`.** Without submodules it
   configures fine and then fails deep inside a dependency with no obvious
   cause.

### Doing it by hand instead

Open **Developer PowerShell for VS**, then:

```
cd SKSE_Source
cmake -B build -S . "-DCMAKE_TOOLCHAIN_FILE=$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" -DVCPKG_TARGET_TRIPLET=x64-windows-static
cmake --build build --config Release
```

---

## Verifying

1. `SkyrimNetKinship.log`, in the SKSE log folder, should read
   `Magelight UI <version>: Kinship registered` and, once a save is loaded,
   `Kinship page loaded`.
2. Press Left Shift + 9. The log says `Kinship window open`.
3. The window should list every child with both parents, and `unknown` where a
   parent was never established.
4. Changing a parent should produce a `SetParent:` line in `snkin.log`. **The
   window does not update instantly**: Papyrus dispatch is asynchronous, so it
   asks for a fresh copy about once a second while it is open.

To work on the page without the game, serve `ui/kinship/` with any static web
server and open it in a browser; `mock/host.js` stands in for the DLL.
