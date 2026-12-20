# The shared UI theme

Kinship and Relationships use one look on their Magelight pages. The CSS is
[`ui/kinship/theme.css`](../ui/kinship/theme.css). Relationships copies that file
unchanged, along with the fonts and the rules below.

## What is fixed

| | |
|---|---|
| Heading font | **Fraunces** (SIL OFL), for names of people, dialog titles and section titles |
| Body font | **Inter** (SIL OFL), for everything else: labels, buttons, lists, tables |
| Text sizes | six: `--fs-xs` .72, `--fs-sm` .85, `--fs-md` 1, `--fs-lg` 1.2, `--fs-xl` 1.6, `--fs-2xl` 2 (rem) |
| Spacing | `--space-1`…`--space-6`: .25, .5, .75, 1, 1.5, 2 rem |
| Corners | `--radius` 8px for windows and cards, `--radius-sm` 5px for controls, pills fully round |
| Logo | the mod's emblem, its wordmark and a tag line, `--logo-h` 5rem, no glow |

The fonts ship in the page's `typefaces/` folder (not `fonts/`: Vortex mistakes that name for a game Data folder) with their licence files. Magelight
pages have no network, so nothing loads from the web.

## Themes: colours only

A theme is a `[data-theme]` block that sets every colour token and nothing else.
The page sets `<html data-theme="…">`. Each mod keeps its own setting:
Kinship's is picked in its window's settings and kept by the DLL in
`StorageUtilData/SNKin_UI.json`, the same for every save. It is not in
SkyrimNet's settings page: the choice lives where it can be seen.

| Theme | Colours |
|---|---|
| `hearth` (default) | warm charcoal, brass |
| `ember` | smoked umber, copper |
| `dusk` | plum night, rose |
| `frost` | cold slate, ice blue |
| `grove` | near-black, sage |
| `vellum` | ivory page, oxblood (the one light theme) |

The colour tokens are `--scrim`, `--panel`, `--panel-2`, `--surface`,
`--surface-hi`, `--line`, `--text`, `--muted`, `--faint`, `--accent`,
`--accent-ink`, `--accent-soft`, `--danger` and `--ok`. To add a theme, add one
more block that sets all of them, in both mods.

Relationships adds colours that mean what a bond is: `--track-platonic`,
`--track-romantic`, `--state-*` for its seven states and `--ill-1`…`--ill-3`
for ill will. Like `--danger`, they are meaning, never decoration. The dark
themes share one set and Vellum has its own; a new light theme sets them too.

## Rules for the pages

1. **No colour literals** outside `theme.css`. A page's own stylesheet only
   arranges things.
2. **One accent, one meaning.** `--accent` marks what is selected and the one
   main action on a screen. Nothing decorative uses it.
3. **Status colours mean status.** `--danger` is for destructive actions and
   problems, and `--ok` for done or healthy. Both are kept apart from the
   other controls.
4. **Fraunces is for names and titles; Inter is for everything you read to act.**
5. **One window frame:** `.window` with `.window-head` (brand, at most three
   tabs, search, ⚙, ×), the content in `.window-body`, and key hints in
   `.window-foot`. Small questions use `.dialog`.
6. **One component set:** `.btn` (`-primary`, `-quiet`, `-danger`, `-sm`),
   `.icon-btn`, `.input`, `.select`, `.field`, `.tab`, `.badge`, `.pill`,
   `.chip`, `.eyebrow` and `kbd`. Add a component to `theme.css` for both mods
   rather than styling a one-off.
7. **Keyboard first:** Escape closes, and every control shows focus.
8. **Ultralight limits:** no `:has()` and no `backdrop-filter`. Size everything
   in rem so that the page scales with the screen.
