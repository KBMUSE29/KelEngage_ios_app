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
| Get around | Scroll to move, pinch or ⌘-scroll to zoom. ⌘9 shows everything, ⌘8 the selection. |
| Find something | ⌘K, or the search bar: features, screens, any words on a screen, and commands. Return zooms to it. |
| Work on one feature | Click its name on its border, or press F with something selected. Show All brings the rest back. Drag the name to move all its screens; right-click it to rename. Move to a Feature is in the Edit panel. |
| Clean up | Tidy Up lines screens up by feature, with linked screens close together. Undo puts them back. |
| Keep a layout | ⌘K › Save This Layout as the Default. ⌘K › Default Layout puts the screens back where it has them. |
| Change something | Click it, then use the Edit panel. Double-click words to type over them. |
| Move it | Drag, on the same screen or to another. ⌥-drag copies. ⌘-drag places it anywhere. |
| Cut, copy, paste | ⌘X or ⌘C, point where it goes, ⌘V. |
| Add a button | Add panel: click or drag. Or the + under the selection. |
| Say what it opens | Drag its arrow handle to a screen, or press L. To change it, drag its flow line onto another screen (or empty canvas for the list). |
| Add a picture | Drop it from the Finder, or copy it in any app and press ⌘V: onto a screen, or empty canvas for a panel of its own. |
| Bring in the real app | File › Add Simulator Screenshot: the iPhone simulator, or the Watch one on the Watch and Complications tabs. |
| See the flow | ⌘↩ plays: each button pressed adds the next screen beside the last. Save it to replay or draw it on the canvas. |
| Mark up | C comment, P pen, M marker, A arrow, R box, T note. |
| Try another idea | ⌘D on a screen makes a variation next to it. |
| Compare with the app today | Hold \ |
| Design a watch face | Complications tab › Add › New Watch Face (⇧⌘N). Click a dashed slot to choose what it shows. Click the face itself for moving backgrounds, or drop on a picture or GIF. |
| Make a complication function | Add › New Function, or Ask Claude for Ideas. |
| Build it | Changes › Send to Claude (⇧⌘E). Pick the Claude session; it opens with your message copied (⌘V, Return). A new session has it typed in already. |
| Answer Claude | An orange ? is a question from Claude. Click it and type your answer. |

⌘/ lists every shortcut. The Checks panel lists small buttons, buttons that open nothing, and screens nothing opens.

The design saves itself to `~/Library/Application Support/Kel Engage Studio/`, never to this public repository.

## Files

- `Studio.swift`: the window, menus, saving, pictures and SF Symbols. `build.sh` compiles it.
- `web/library.js`, `web/screens.css`: the parts, and how they look.
- `web/screens.js`: the apps' screens as they are today, with **made-up data only**. Features named "Planned: …" hold what Kel picked but isn't built yet;
  when one is built, move its screens to the feature it belongs to and name their Swift file.
- `web/app.js`, `web/app.css`: the canvas.
- `web/organize.js`: features, Tidy Up, search, dragging flow lines, and the pictures that stand in for phone screens while they're small or
  the canvas is moving (`web/painter.html` draws them; kept in `pictures/` beside the design, made again for each new build).
- `bench.js`: what zooming costs. Run it like `test.js`, on a copy of a design; painting far out should stay well under 100 ms.
- `web/faces.js`: the watch face designer: layouts, backgrounds and `FUNCS`, what complications can show.
- `web/finish.js`, `markup.js`: taking in what Claude has built (below).

The screens open in dark mode, like Kel's phone (View › Dark Appearance switches). Colors, spacing and rows were matched to the app on an
iPhone 16 Pro Max simulator on 2026-12-28; the search fields on Projects, To-dos, Waiting, Recipes and Card Characters are left out
because the app hides them until you pull down.

**When Kel asks for his Studio changes** (Claude):

1. `node DesignStudio/markup.js read` prints every change, comment and drawing, with a picture of each marked-up screen. Look at the pictures.
2. Build them in the apps. Draw each screen as built in `web/screens.js` and raise `SEED_VERSION`.
3. Run the checks below, then `DesignStudio/build.sh --install`.
4. `node DesignStudio/markup.js done …` lists what's finished, by the ids `read` printed; run it alone for how. List only what is really
   built. For something unclear or partly done, use `ask:` and leave its comment out. Add `layout` to tidy the canvas and keep that as the default layout.

Studio then saves a version, shows those screens as built, resolves the comments and clears the drawings. It does this when it opens, or in a
few seconds if it's open and idle. Anything Kel changed after `read` is left alone. Never edit `design.json` by hand.
If `Studio.swift` changed, Studio has to be quit and opened again.
If Kel leaves Studio open, `--install` alone doesn't refresh it: it keeps the old screens until it's quit, or until a `done` list like the one in step 4 arrives.

**Complication functions:** the hand-off lists the ones to build. Apple allows no custom watch faces, so a face
Kel wants for real is built as a page of the Watch app, like the dwarven clock. When a
function is built, put it in `FUNCS` in `web/faces.js` with the same id and `state: 'built'`; it replaces Kel's copy. New ideas Kel picks go there too.

**The dwarven clock** (`web/forge/`) is made of the app's own parts. After changing how one looks in `ClockParts.swift`, run the Watch app in the
44 mm SE 3 simulator with `-clockDemo -clockExport` and copy the pictures from its Documents folder (`xcrun simctl get_app_container … data`)
to `web/forge/`. `FORGE` in `web/faces.js` repeats the places and speeds of `Movement`; keep the two in step. `-clockAt 10:09` poses the hands.
The clock page itself is 3D since build 24 (`GearClock.swift`): Studio shows a picture of it, `web/forge/clock3d.png`, the app's `Gears/poster`.

**When an app screen changes**, change it in `web/screens.js` too and raise `SEED_VERSION`: screens Kel hasn't touched update,
and his own changes stay. Keep existing screen `id`s (parts keep theirs by themselves). Then run both checks:

```bash
node DesignStudio/check-screens.js
```

```bash
"DesignStudio/build/Kel Engage Studio.app/Contents/MacOS/Studio" --home "$(mktemp -d)" --script DesignStudio/test.js
```
