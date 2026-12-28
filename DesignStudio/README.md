# Kel Engage Studio

A Mac app for designing the Kel Engage apps: every iPhone, Watch and complication screen on one canvas, made of real parts
you can move, change, link and play through.

```bash
DesignStudio/build.sh --install
```

That builds it, puts it in `~/Applications` and opens it. It needs Xcode's command line tools and nothing else.

## Using it

| To | Do |
| --- | --- |
| Get around | Scroll to move, pinch or ⌘-scroll to zoom. ⌘9 shows everything, ⌘8 the selection. ⌘K jumps to any screen. |
| Change something | Click it, then use the Edit panel. Double-click words to type over them. |
| Move it | Drag, on the same screen or to another. ⌥-drag copies. ⌘-drag places it anywhere. |
| Cut, copy, paste | ⌘X or ⌘C, point where it goes, ⌘V. |
| Add a button | Add panel: click or drag. Or the + under the selection. |
| Say what it opens | Drag its arrow handle to a screen, or press L. |
| Add a picture | Drop it from the Finder, or copy it in any app and press ⌘V: onto a screen, or empty canvas for a panel of its own. |
| Bring in the real app | File › Add Simulator Screenshot: the iPhone simulator, or the Watch one on the Watch and Complications tabs. |
| See the flow | ⌘↩ plays: each button pressed adds the next screen beside the last. Save it to replay or draw it on the canvas. |
| Mark up | C comment, P pen, M marker, A arrow, R box, T note. |
| Try another idea | ⌘D on a screen makes a variation next to it. |
| Compare with the app today | Hold \ |
| Build it | Changes › Copy for Claude, then paste into Claude Code. |

⌘/ lists every shortcut. The Checks panel lists small buttons, buttons that open nothing, and screens nothing opens.

The design saves itself to `~/Library/Application Support/Kel Engage Studio/`, never to this public repository.

## Files

- `Studio.swift`: the window, menus, saving, pictures and SF Symbols. `build.sh` compiles it.
- `web/library.js`, `web/screens.css`: the parts, and how they look.
- `web/screens.js`: the apps' screens as they are today, with **made-up data only**.
- `web/app.js`, `web/app.css`: the canvas.

The screens open in dark mode, like Kel's phone (View › Dark Appearance switches). Colors, spacing and rows were matched to the app on an
iPhone 16 Pro Max simulator on 2026-12-28; the search fields on Projects, To-dos, Waiting, Recipes and Card Characters are left out
because the app hides them until you pull down.

**When an app screen changes**, change it in `web/screens.js` too and raise `SEED_VERSION`: screens Kel hasn't touched update,
and his own changes stay. Keep existing `id`s. Then run both checks:

```bash
node DesignStudio/check-screens.js
```

```bash
"DesignStudio/build/Kel Engage Studio.app/Contents/MacOS/Studio" --home "$(mktemp -d)" --script DesignStudio/test.js
```
