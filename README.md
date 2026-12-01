# JJS-Style Third-Person Combat System

A complete, code-only Jujutsu Shenanigans–style combat system for Roblox, built
with Rojo. No uploaded animations, no image assets, no plugins required — every
pose is procedural, every icon is text, every effect is built from parts.

**Third person only.** The player's real R15 character is the fighter; there is
no first-person viewmodel anywhere in this codebase.

---

## What's in the box

| Feature | Where |
|---|---|
| 4-hit M1 punch combo | `src/server/Combat/CombatService.server.luau` + `AnimationLibrary` |
| Heavy punch, uppercut, dash, block | same |
| Procedural animation engine (Motor6D C0) | `src/client/Combat/AnimationController.luau` |
| All move keyframe data | `src/client/Combat/AnimationLibrary.luau` |
| Custom hotbar + combo HUD | `src/client/Combat/Gui/` |
| VFX (arcs, sparks, shockwaves, craters) | `src/client/Combat/VFXController.luau` |
| Cinematic finisher (eyes → jump → dive → crater) | `src/server/Combat/FinisherService.luau` |
| R15 combo dummy that never dies | `src/server/Combat/DummyService.luau` |
| Legacy knife/GUI removal | `src/client/CleanupLegacy.client.luau` |

---

## Install

```powershell
cd D:\myrobloxpro
git pull
```

Then, in Studio, start the Rojo server (`rojo serve`) and connect the plugin.
Everything lands in the right place automatically — see *Rojo layout* below.

---

## IMPORTANT: Rojo does not delete instances

Rojo **adds and updates** instances. If you delete a file from this repository,
the matching instance **stays in your place**. That is why the old knife GUI
"kept showing up".

Before your first test, delete these by hand in Studio (they will not come back):

**StarterGui**
- [ ] `KnifeGui`
- [ ] `JellyGui`
- [ ] `KnifeHUD`
- [ ] any other ScreenGui you recognise from the old system

**StarterPack**
- [ ] `Knife` (Tool)
- [ ] `JellyKnife` (Tool)

**StarterPlayer → StarterCharacterScripts / StarterPlayerScripts**
- [ ] `Viewmodel`, `KnifeViewmodel`, `KnifeClient`, `KnifeServer`

**ReplicatedStorage**
- [ ] `GUI` (Folder from the old system)
- [ ] `KnifeRemotes`, `OldRemotes`, `Effects`, `KnifeConfig`

**Workspace**
- [ ] `Viewmodel`, `KnifeEffects`, `Effects`

**Lighting**
- [ ] `KnifeColorCorrection`, `KnifeBloom`, `KnifeBlur`, `JellyBloom`

**ServerScriptService**
- [ ] `KnifeServer`

You do **not** need to do this perfectly: `CleanupLegacy.client.luau` sweeps
`PlayerGui`, `StarterGui`, `StarterPack`, `ReplicatedStorage`, `Workspace`,
`Lighting` and the character on join, and prints exactly what it removed. Check
the Output window after your first playtest:

```
[CleanupLegacy] Removed 3 legacy instance(s):
  - Players.YourName.PlayerGui.KnifeGui  (PlayerGui)
  ...
```

If that list is empty, you are clean.

---

## Rojo layout

```
default.project.json
└── ReplicatedStorage
    └── Shared                    -> src/shared          (Folder)
        Config, Types, Maid, Signal, Spring, Sounds, CombatRemotes
└── ServerScriptService
    └── Combat                    -> src/server/Combat   (Folder)
        CombatService (Script), HitboxService, ComboService,
        FinisherService, CraterService, DummyService
└── StarterPlayer
    └── StarterPlayerScripts
        ├── Combat                -> src/client/Combat   (Folder)
        │   CombatController (LocalScript), AnimationController,
        │   AnimationLibrary, InputController, CameraController,
        │   SoundController, VFXController, Gui/
        └── CleanupLegacy         -> src/client/CleanupLegacy.client.luau
```

Verify without Studio:

```bash
python3 tools/rojo_simulate.py
```

It reproduces Rojo 7.7.1's mapping rules and prints the exact instance tree.

### Why `.luau` and not `.lua`

Rojo treats `.luau` exactly like `.lua` — the extension is only for editor
support. The suffix rules are what matter:

- `Name.server.luau` → `Script`
- `Name.client.luau` → `LocalScript`
- `Name.luau` → `ModuleScript`
- `init.luau` → the folder itself becomes that script

Nothing in this project uses `init.*` or `$className` alongside a non-Folder
`$path`, so the two Rojo errors that bit us before cannot occur.

---

## How the animation system works (no assets)

Every pose is data. A keyframe is a list of Motor6D offsets from the joint's
rest `C0`:

```lua
{ t = 0.14, ease = "Exponential", pose = {
    RightShoulder = ANG(rad(84), rad(6), rad(-6)),
    Waist         = ANG(0, rad(-34), 0),
    ...
} }
```

`AnimationController` samples the clip each `RenderStepped`, blends between
keyframes with Quad / Back / Elastic / Exponential / Sine easing, and writes
`joint.C0 = restC0 * offset`.

**Why `C0` and not `Transform`:** the default Animate script owns `Transform`
and resets it every step, so writes to it are lost. `C0` persists.

**How it coexists with default animations:** we only write joints the clip
mentions, every frame after Animate has run, and we restore the exact original
`C0` on stop. Walking, jumping and idle therefore resume with no popping.

**Replication:** `C0` changes do not replicate. So the acting client predicts
locally, and the server broadcasts `MoveBroadcast`; every other client runs the
same deterministic clip on that character. No keyframe data ever crosses the
network.

**It cannot stick:** `stop()` restores rest `C0` unconditionally, and it is
wired to death, respawn, character removal, block release and teardown. A guard
rejects NaN CFrames so a bad blend can never corrupt a rig.

---

## The finisher

1. Unlock by landing all 4 M1 hits in one chain (**server-tracked**).
2. Press **4**. The server checks a target within `Config.Finisher.Range` and
   inside `Config.Finisher.ConeDegrees`. Nothing in range → "No target in
   range", unlock **not** consumed.
3. Turn to face → **eye flash** (neon planes + PointLight strobe) → crouch →
   **high jump** (`LinearVelocity`) → **dive** → **impact** (hit stop, white
   flash, shake, shockwave) → **crater** → recovery.
4. Relocks; the combo resets.

The crater is server-created (`CraterService`), purely visual
(`CanCollide = false`), lasts `Config.Crater.Lifetime` (40 s), and is capped at
`Config.Crater.MaxCraters` (10, oldest removed first). Every instance is
destroyed on a timer.

Every exit path — success, death, target destroyed, player leaving, unexpected
error — runs the same **idempotent** cleanup, which is itself wrapped in
`pcall`s so it can never leave a player frozen or stuck in the cinematic.

---

## Tuning

Everything lives in `src/shared/Config.luau`, commented, in sections:

1. Colours & fonts
2. Hotbar / GUI
3. Combo & combat tuning
4. Moves (damage, timings, hitboxes)
5. Finisher
6. Crater
7. Dummy NPC
8. Camera
9. VFX
10. Debug

Common tweaks:

```lua
Config.Combat.ComboWindow = 0.9      -- seconds to chain the next punch
Config.Moves.Punch.Damage = {6,7,8,16}
Config.Finisher.UnlockCombo = 4      -- hits needed to arm the finisher
Config.Crater.Lifetime = 40
Config.Dummy.Anchored = true         -- make the dummy fully static
Config.Debug.Hitboxes = true         -- draw red hitbox boxes
Config.Camera.ShakeEnabled = false   -- no screen shake
```

### Sounds

Every id in `src/shared/Sounds.lua` is a stock placeholder marked
`-- REPLACE ME`. Empty a string (`id = ""`) to mute that sound. There is no
audio asset in this project that you are expected to keep.

---

## Testing checklist

1. `python3 tools/rojo_simulate.py` → exits 0, tree looks right.
2. Studio → Play. Output should show:
   ```
   [Combat] Server combat system online
   [Combat] Client combat system online
   [CleanupLegacy] ...
   [Combat] Spawned 2 combo dummy(s)
   ```
3. Walk to the orange dummy at `(0, 6, -22)`.
4. Press **1** ×4 inside the combo window → dummy shows hits, damage, DPS.
5. HUD right side counts hits, colour ramps white → yellow → orange → red.
6. Slot 4 unlocks with flash + shake + glow + sound.
7. Press **4** near the dummy → full cinematic, crater appears, camera returns.
8. Die → nothing sticks, camera normal, combo cleared, finisher relocked.
9. Respawn → HUD still there (not duplicated), everything works.
10. Test in a 2-player server (Studio → Test → 2 Players) to confirm other
    players see your animations and VFX.

---

## Known limitations

- **Animations are procedural**, so they are stylised rather than mocap-quality.
  That is the trade-off for shipping with zero external assets.
- **Craters are cosmetic** — a real hole in terrain would need `Terrain` edits,
  which cannot be undone cheaply if a player dies mid-finisher.
- **Sound ids are placeholders.** The system is wired correctly; swap the ids.
- Player-vs-player damage is on by default (`Config.Finisher.AllowPlayerTargets`).
  Turn it off for a pure training-server build.
