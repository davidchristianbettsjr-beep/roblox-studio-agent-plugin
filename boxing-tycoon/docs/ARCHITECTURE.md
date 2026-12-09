# Architecture

How Boxing Tycoon's code fits together and why it's built this way. Read
this before adding a system; the later milestones are designed to plug into
what's here.

## Principles

1. **The server decides everything that matters.** Health, stamina, hits,
   knockdowns, currency and saved data are computed only on the server.
   Clients send *requests* ("I pressed Jab") and play animations and
   effects. An exploiter can change anything on their own client, so
   nothing a client says is trusted until the server has checked it.
2. **Rules are plain Luau, separate from Roblox plumbing.** The boxing
   rules (`Combat/CombatCore`), damage math, hitbox geometry, the session
   lock and the dummy's brain are pure modules with their inputs injected.
   Services wrap them with Roblox APIs. This is "functional core,
   imperative shell": the rules run unchanged in unit tests, and players,
   the dummy, CPU fighters (M2) and ranked PvP (M5) all fight under the same
   code.
3. **Every tunable number is in `src/shared/Config`,** validated at
   startup. Balancing never means hunting through logic.
4. **No framework.** Services and controllers are plain ModuleScripts with
   `Init()` (set up, never yields) and `Start()` (connect and run). The two
   `Main` scripts load them in a fixed, explicit order. There's nothing to
   learn beyond Luau, and the dependency order is visible in one list.

## Startup

**Server** (`src/server/Main.server.luau`):

1. `ConfigValidator.AssertValid` checks every config; any problem errors
   with a list of what's wrong.
2. `Remotes.CreateAll()` creates every RemoteEvent, so clients never race
   the server for them.
3. Services load in this order, all `Init()` first, then all `Start()`:
   `DataService`, `WorldService`, `CharacterService`, `MovementService`,
   `CombatService`, `StatsService`, `TrainingDummyService`.

**Client** (`src/client/Main.client.luau`) does the same with
`DataController`, `InputController`, `MovementController`,
`LockOnController`, `AnimationController`, `HudController`,
`CombatController`, `FeedbackController`, `NameplateController`,
`TouchControlsController`.

## Folder map

```
src/shared/
  Config/            every tunable number (see the README table)
  ConfigValidator    startup checks for Config
  CombatStates       the list of fighter states
  Data/              DataTemplate (a new player's data), DataUtil (copy, reconcile, validate)
  Net/Remotes        every remote, by name
  Util/              Signal, Trove (cleanup), RateLimiter (token bucket)
src/server/
  Combat/            CombatCore (rules), CombatMath (damage), HitboxMath, PositionHistory
  Data/              SessionStore, SessionLock, Migrations, Retry, MockDataStore
  Net/               RemoteGuard (rate limit + parse), ActionValidator
  Npc/DummyBrain     training dummy decisions
  Security/          Suspicion scores
  World/Zones        combat-zone membership
  Services/          the Roblox-facing shell around all of the above
src/client/
  Controllers/       input, movement, lock-on, animation, HUD, combat, feedback, nameplates, touch
  Animation/         PoseMath, ProceduralAnimator (placeholder poses until real animations exist)
  UI/Create          tiny helper for building UI in code
```

## Combat

### Fighter states

```
Idle ⇄ Blocking               (hold block)
Idle → Windup → Recovery → Idle            a punch
Idle → Slipping → Recovery → Idle          a slip / duck
any  → HitStun | BlockStun | GuardBroken → Idle
any  → KnockedDown → Standing → Idle       got up before 10
                   → KO → (training: reset to Idle after a pause)
```

`Movement.StateSpeedMultipliers` slows you per state, so you can't run
forward mid-punch or walk away while stunned.

### A punch, step by step

1. The client sends `{ t = "Punch", m = "Hook", b = false, s = 17 }`.
2. `RemoteGuard` rate-limits it, `ActionValidator` turns it into a trusted
   table or drops it, and `CombatCore:RequestAction` checks the fighter
   can act (not down, not busy, enough stamina). Stamina is spent now.
3. **Windup** (`Moves.X.Windup`): the punch is on its way. A clean hit
   during your windup cancels it and counts as a counter hit for them.
4. **Impact** at the end of the windup. The server finds the closest
   fighter inside the punch's hitbox (a box `Range` deep and `HalfWidth`
   to each side, against a cylinder of `Hitbox.TargetRadius` around each
   fighter) where they were on the attacker's screen (see lag
   compensation below), then decides:
   - **Evaded** if the target's slip is live and this punch is in its
     `EvadedBy` list (jab and cross: any slip; hook: duck or pull back;
     uppercut: side slip or pull back; body shots: pull back only).
     A successful evade opens a `Slip.CounterWindow` for the defender.
   - **Blocked** if the target is blocking and facing the attacker
     (`Block.FrontArcDegrees`). Head punches do `Block.DamageMultiplier`
     chip damage and cost the blocker stamina; body shots go through for
     `Body.ThroughBlockDamageMultiplier`. A guard that runs out of stamina
     breaks (`GuardBroken`).
   - **Hit** otherwise, with the hit stun from the move.
5. **Recovery**, longer after a miss (`WhiffRecoveryExtra`), so whiffing
   is punishable.

Punches whose windups end on the same server frame resolve together:
both land and neither counts as a counter (a **trade**). Without this,
whichever fighter had the lower id would always win the exchange.

**Counter hits** (`CounterHit`) come from three things: hitting someone
mid-windup, punching inside your counter window after a slip, and an
uppercut that catches a duck. **Combos** add `Combo.DamageBonusPerHit` for
each landed punch within `Combo.Window` of the last, up to `MaxBonus`.

Damage, in `CombatMath`:

```
base = Damage * attacker Power / defender Defense
       * Body.DamageMultiplier      (body shots)
       * (1 + combo bonus)          (landed punches)
       * CounterHit.DamageMultiplier (counters)
```

The knockdown meter fills by `KnockdownBuild / Chin` per hit (less for
body shots and blocked punches) and decays after `Knockdown.DecayDelay`
without being hit. Body shots exist to drain stamina
(`Body.StaminaDrainPerDamage`) rather than to knock down.

### Knockdowns and the count

The meter reaching `Knockdown.Threshold`, or health reaching 0, knocks a
fighter down. The count goes up every `CountInterval` seconds. Mashing
fills get-up progress (`MashProgressPerPress`, capped at
`MashMaxPressesPerSecond`), and so does time on its own
(`PassiveProgressPerSecond`). You stand when progress reaches the required
amount and the count has reached `MinimumCount`, so a knockdown always
costs some time. Each knockdown in the same fight, and low health, raise the
required amount. At `CountTo` it's a KO. In training, a KO resets the
fighter after `Training.KOResetDelay`. In M2 bouts, the bout decides what
a KO means (and 3 knockdowns in a round will be a TKO).

### Lag compensation

On Roblox, each player sees other characters slightly in the past (their
position has to travel to the server and then to you). If the server
tested hits against where the target is *now*, you'd miss punches that
clearly connected on your screen. So:

```
 your screen  : you see the target at T - (ping + interpolation)
 server       : impact resolves at T
 rewind       = min(ping * PingMultiplier + ExtraSeconds, MaxRewindSeconds)
 hit test     : target's position at T - rewind (PositionHistory, sampled every frame)
```

`ping` is `Player:GetNetworkPing()`. Roblox's API reference doesn't state
its units, so `PingMultiplier = 1` treats it as round-trip seconds; check
this in a live server (the M1 playtest guide has the steps).
`MaxRewindSeconds` caps how far back a very laggy player can reach, so they
can't hit someone who has clearly walked away.

**Evasion favors the defender.** If a slip was live at any point in the
rewind window, it counts. Being hit through a dodge you saw succeed feels
far worse than an attacker occasionally missing a borderline punch.

### Client prediction

The server is authoritative, but waiting a round trip before your punch
animation starts would feel sluggish. `CombatController`:

1. checks locally whether the action is likely allowed (free, not down,
   enough stamina by the last replicated value),
2. starts the animation immediately and sends the action with a sequence
   number,
3. cancels the animation if `ActionResult` says the server rejected that
   sequence number (and says why, e.g. "Too tired!").

**Input buffering** (`InputBufferSeconds`): a punch or slip pressed shortly
before you're free is queued and fires the moment you are, both on the
client and on the server, so fast combos aren't dropped by a few
milliseconds of timing.

### Who can hit whom

`CombatService` only lets fighters inside a **combat zone** act, and
`Combat.Rules.AllowPlayerVsPlayer` is `false` in M1, so players can only
hit the dummy. Ranked PvP (M5) and bouts (M2) set up fights explicitly.

## Networking

| Remote | Type | Direction | Payload |
| --- | --- | --- | --- |
| `Action` | RemoteEvent | client → server | `{t="Punch", m, b?, s}`, `{t="Block", h}`, `{t="Slip", d, s}`, `{t="Mash"}` |
| `ActionResult` | RemoteEvent | server → client | `{s, r}`: sequence number and rejection reason |
| `CombatFx` | UnreliableRemoteEvent | server → nearby clients | moves, slips, hits, knockdowns, counts (cosmetic only) |
| `DataChanged` | RemoteEvent | server → owner | changed paths of your saved data, batched per frame |
| `GetDataSnapshot` | RemoteFunction | client → server | your full saved data, once on join |
| `Notify` | RemoteEvent | server → client | toast messages |

Fighter state (health, stamina, meter, state, count) reaches clients as
**attributes on the fighter's model**, which Roblox replicates reliably
and in order. `CombatFx` is unreliable on purpose: a lost hit spark doesn't
matter, and unreliable events never hold up anything else.
Effects are sent only to players within `Replication.FxRadius`.

Every client-to-server remote goes through `RemoteGuard`:

1. **Rate limit**: a token bucket per player (`Network.RateLimits`).
2. **Parse**: wrong types, unknown moves, NaN or out-of-range numbers make
   the request vanish.
3. Dropped and malformed requests add to a **suspicion score**
   (`Network.Suspicion`). Crossing the threshold logs the player. M1 only
   logs; automatic bans aren't planned, because lag spikes cause false
   positives and a person should decide.

## Movement

Roblox lets each client simulate its own character, so speeds are applied
on the client (`MovementController`), but the server owns the inputs:

- `MovementService` decides who is inside a part tagged `CombatZone` and
  publishes `InCombatZone`, `BaseWalkSpeed` and `BaseJumpHeight` as
  character attributes. Inside a zone you walk at `Movement.Stance` speed,
  can't jump, and lock onto the nearest opponent (`Movement.LockOn`).
- The client multiplies that speed by `StateSpeedMultipliers[state]`.
- The server samples positions every `SpeedCheck.Interval` and adds
  suspicion when someone covers more ground than their speed allows
  (`Tolerance`, `BurstAllowanceStuds` for knockbacks and slips). M1 only
  flags; `RubberBand = true` would also pull them back.
- Slips move you `Movement.Slip.Distance` studs in their direction.

## Animation

`Config/Animations` maps each action to an animation asset id. While an id
is `""`, `ProceduralAnimator` poses the R15 joints from
`Config/ProceduralPoses`, so the game is fully playable before any
animation exists. Drop in real ids as they're made; each action switches
over on its own. See [ASSET_PIPELINE.md](ASSET_PIPELINE.md).

Animations play on clients only. Your own character's animations replicate
to others automatically. The server never waits on an animation: hit timing
comes from `Combat.Moves.X.Windup`. Set each animation's `ImpactTime` to
match it.

## Saving player data

`DataService` is the only code that touches DataStores. Other services read
and change data through `DataService:Get/Set/Increment`, which also send
the change to that player's client.

### Record shape

```lua
{
  Data = { Cash = 0, XP = 0, Level = 1, Stats = { ... }, Settings = { ... }, ... },
  Meta = {
    Version = 1,                -- schema version (Migrations.CurrentVersion)
    CreatedAt, LastSaveAt, SaveCount, LoadCount,
    Lock = { JobId, PlaceId, Time },  -- the server that owns this session, or nil
  },
}
```

Key: `Data.KeyPrefix .. UserId` in the `Data.StoreName` DataStore.

### Loading (on join)

One `UpdateAsync` does everything atomically:

1. Read the record (a missing or unreadable record becomes a new one).
2. Refuse records with a newer schema `Version` than this server knows
   (`TooNew`). During a rolling update, old servers must not overwrite
   data written by new ones.
3. Check the **session lock** (`SessionLock.Decide`):

   | Lock found | Decision |
   | --- | --- |
   | none, or ours | **Acquire** |
   | another server's, not refreshed for `Lock.StaleAfterSeconds` (it crashed) | **Steal** |
   | another server's, fresh | **Wait** `Lock.RetryDelay`, try again (it's usually saving you on your way out) |
   | still there after `Lock.LoadAttempts` | **Steal** if `StealWhenAttemptsRunOut`, else give up |

4. Run **migrations** from the record's version to the current one.
5. **Reconcile** with `DataTemplate`, adding any fields added since the
   player last saved.
6. Write our lock, tagged with the player's UserId (Roblox uses this for
   data-deletion requests).

If loading fails, the player is **kicked with an explanation** rather
than allowed to play progress that won't save.

### Saving

- **Autosave** every `Data.AutoSaveInterval` seconds per player, staggered
  by join time so a full server doesn't save everyone in the same frame.
- **On leave**: save and release the lock. If the player rejoins this
  same server before that save finishes, their load waits for it, so
  it never reads data older than their last session.
- **On shutdown** (`BindToClose`): release everyone in parallel, wait for
  saves already in flight, give up at `Data.ShutdownTimeout`.
- Each save is an `UpdateAsync` that only writes if **the lock is still
  ours**. If another server has taken the session, the save is cancelled
  (`LockLost`) and the player is kicked here, because the other copy is the
  live one. This is what stops item duplication and progress rollback
  when a player hops servers quickly.
- Data that can't be stored faithfully (NaN, infinity, mixed tables,
  Instances, cycles) is never written: the last good save is kept, the lock
  is still refreshed, and an error is logged.
- Every request waits for DataStore budget, and failures retry with
  exponential backoff and jitter (`Data.Retry`).

### Changing the data shape

1. Bump `Migrations.CurrentVersion`.
2. Add `Migrations.Steps[old]`, a function from version `old` to `old + 1`.
   Never edit a step after it has shipped.
3. Update `DataTemplate` for new players.
4. Add a test to `tests/specs/DataUtil.spec.luau` (there's an example).

Adding a new field only needs step 3: reconcile fills it in for everyone.

### In Studio

`Data.StudioMode = "Auto"` uses real DataStores when the place has Studio
API access and a temporary in-memory store when it doesn't (with a toast
saying progress won't persist). `"Mock"` always uses the temporary store;
`"Real"` never does.

## Level design hooks

The server builds a placeholder ring (`WorldService`, ~25 parts) only when
Workspace has no model named `TrainingArea`. To replace it with a real one
built in Studio:

1. Make a Model named **`TrainingArea`** in Workspace.
2. Add an invisible, non-colliding, anchored part covering the fighting
   area (canvas plus a margin past the ropes, and tall enough to cover
   players) and tag it **`CombatZone`** (Tag Editor or the Properties
   pane's Tags section). Several zones are fine.
3. Add a small invisible anchored part where the dummy should stand, tag
   it **`DummySpawn`**, and give it a string attribute **`DummyId`** (e.g.
   `"Ring1"`). The dummy faces the part's front.
4. Optionally add a visible part tagged **`DummyPanel`** with the same
   `DummyId`. Players use its prompt to change the dummy's mode.

Rules for the world, which matter more as the gym and tycoon plots arrive:

- **StreamingEnabled is on.** Clients only have nearby parts. Client code
  must never assume a far-away part exists: use `WaitForChild` with a
  timeout, or react to `CollectionService` tags being added and removed
  (as the client controllers already do for fighters).
- **Keep part counts low.** Prefer one MeshPart over dozens of small
  parts, anchor everything static, turn `CanCollide`, `CanTouch` and
  `CanQuery` off for decoration, and set `CastShadow` off on small
  details. Group a gym's decoration into one model per area so streaming
  can drop it as a unit.
- Server logic only looks things up by **tag**, never by name or path, so
  artists can restructure models freely.

## Testing

`lune run tests/run` (from the project folder) compiles every file and runs
the specs in `tests/specs`. `tests/harness/Harness.luau` mounts `src/` into
a fake instance tree that mirrors `default.project.json` and gives each
module `script`, `require`, `game:GetService` and Roblox datatypes from
`@lune/roblox`, so the real modules run unchanged. Services that need a
live game (DataStores, characters, physics) are tested by playtesting;
everything they delegate to is unit-tested.

## How later milestones plug in

- **M2 (attributes, XP, styles, CPU fighters, bouts).** Attributes become
  `CombatCore:SetStats` overrides (Power, Speed, Chin, Defense,
  Recovery, AccuracyRangeBonus all exist already). CPU fighters register with
  `CombatService:RegisterNpc` like the dummy, with a smarter brain. A
  `BoutService` will create fighters with `Context = "Bout"`, run rounds
  and score decisions from `CombatService.Events`. Styles add special
  moves to `Config/Combat.Moves`.
- **M3 (equipment, loot boxes).** Gear adds to the same stat overrides,
  capped in config. Inventory lives in `DataTemplate` behind a migration.
- **M5 (ranked PvP).** Turns on player-vs-player inside matched bouts only.
  The lag compensation and trade rules above are already built for this.
- **XP, challenges and leaderboards** listen to `CombatService.Events`, as
  `StatsService` does now.
