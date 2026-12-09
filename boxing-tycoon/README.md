# Boxing Tycoon

A Roblox boxing game: build a gym, train a fighter, climb a CPU career
ladder and fight ranked PvP. Written in Luau, synced into Studio with Rojo,
and server-authoritative throughout.

**Status: Milestone 1** (project setup, saving, movement and combat against
a training dummy). See [docs/playtest/M1.md](docs/playtest/M1.md) for what to
test and which numbers to tune.

## Getting started

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then in this folder:

   ```bash
   rokit install
   ```

   This installs the exact tool versions in `rokit.toml` (Rojo, Selene,
   StyLua, Lune).

2. Install the Rojo plugin in Studio (`rojo plugin install`, or from the
   Creator Store), open a Baseplate, and run:

   ```bash
   rojo serve
   ```

   In Studio, open the Rojo plugin and click **Connect**. The code syncs in
   live as you edit.

   Or build a place file and open it:

   ```bash
   rojo build -o BoxingTycoon.rbxl
   ```

3. Press **Play**. With an empty Baseplate, the server builds a placeholder
   practice ring with a training dummy about 36 studs in front of spawn.

### Saving in Studio

Real saving needs a published place with **Game Settings → Security →
Enable Studio Access to API Services** turned on. Without it, the game uses a
temporary in-memory store and shows a toast saying so. `Config/Data.StudioMode`
controls this (`Auto`, `Mock`, `Real`).

## Checks

From this folder:

```bash
lune run tests/run
```

```bash
selene src
```

```bash
stylua --check src tests
```

`tests/run` compiles every file and runs the unit tests: combat rules,
damage math, hitboxes, lag compensation, session-locked saving with two
simulated servers, migrations, remote validation and the config validator.
The tests need no Studio; they run the real modules in Lune with a small
fake of the instance tree (`tests/harness`).

Selene generates its Roblox standard library the first time it runs. The
tests folder has its own Selene config for the test globals: run
`selene .` from inside `tests`.

## Layout

```
src/shared   -> ReplicatedStorage.Shared       config, shared types, utilities
src/server   -> ServerScriptService.Server     services (authoritative game logic)
src/client   -> StarterPlayerScripts.Client    controllers (input, UI, effects)
tests/       Lune test runner, harness and specs (not synced into the game)
docs/        architecture, asset pipeline, playtest guides
```

**Every tunable number lives in `src/shared/Config`.** The server validates
all configs at startup (`ConfigValidator`), so a typo stops the game in
Studio with a clear message rather than causing odd behavior mid-fight.

| Config | What's in it |
| --- | --- |
| `Combat` | punch stats, blocking, slipping, counters, knockdowns, lag compensation |
| `Movement` | walk speed per combat state, slip distances, lock-on, speed check |
| `Controls` | keyboard, gamepad and touch bindings |
| `Data` | DataStore name, autosave, session lock and retry settings |
| `Network` | remote rate limits and suspicion thresholds |
| `TrainingDummy` | dummy modes, health, counter-punch timing |
| `Feedback` | camera shake, damage numbers, hit sparks, sounds |
| `UI` | HUD sizes, colorblind-safe palettes |
| `Animations`, `ProceduralPoses` | animation asset ids and placeholder poses |
| `World`, `Appearance` | placeholder ring and gloves |

## Docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the code fits together and why.
- [docs/ASSET_PIPELINE.md](docs/ASSET_PIPELINE.md): sourcing, licensing and importing art, animation and audio.
- [docs/playtest/M1.md](docs/playtest/M1.md): Milestone 1 playtest checklist and tuning guide.

## Roadmap

| Milestone | Scope |
| --- | --- |
| **M1** ✅ | Project setup, data saving, movement, combat vs training dummy |
| M2 | Attributes, XP, fighting styles, 3 CPU fighters, bouts with rounds and decisions |
| M3 | Equipment, loot boxes, inventory UI |
| M4 | Training minigames and sparring |
| M5 | Ranked PvP, leaderboards, friend challenges |
| M6 | Tycoon gym plots, daily challenges, polish, mobile testing |
