# myrobloxpro

A Rojo project containing a **first-person blue-jelly knife** system.

## Folder tree

```
src/
  shared/
    Config.luau          -> ReplicatedStorage.Shared.Config       (ModuleScript)
    Spring.luau          -> ReplicatedStorage.Shared.Spring       (ModuleScript)
  server/
    KnifeServer.server.luau -> ServerScriptService.KnifeServer    (Script)
  client/
    KnifeClient.client.luau -> StarterPlayer.StarterPlayerScripts.KnifeClient (LocalScript)
    Viewmodel.luau          -> StarterPlayer.StarterPlayerScripts.Viewmodel   (ModuleScript)
    Effects.luau            -> StarterPlayer.StarterPlayerScripts.Effects     (ModuleScript)
```

`ReplicatedStorage.Remotes.AttackRequest` is created by `default.project.json`.

## Running it

```bash
# one-off build
rojo build -o "myrobloxpro.rbxlx"

# or live-sync into Studio
rojo serve          # then connect the Rojo plugin, and press Play
```

## Controls

| Input | Action |
| --- | --- |
| Left click | Attack (alternating 2-hit combo) |
| `F` | Inspect animation |
| `V` | Toggle the viewmodel on/off |

## Tweaking

Everything numeric lives in `src/shared/Config.luau` — colours, blade size and
transparency, viewmodel offset, spring stiffness, attack timings, damage,
reach, trail length, particle counts, screen pulse and sound ids.

`tools/rojo_simulate.py` prints the instance tree Rojo would build, and fails
if `default.project.json` would be rejected:

```bash
python3 tools/rojo_simulate.py
```
