# Art, Animation and Audio Pipeline

How we source, check, import and hook up models, textures, animations and
sounds. The goals: every asset is **cleared for commercial use**, fits
**Roblox's limits** with room to spare, works with **R15** characters, and
keeps the game fast on phones.

Roblox limits below were checked against the Creator Docs on 2026-12-09
(sources at the end). Roblox changes these occasionally, so re-check before
a big import.

## 1. Licensing comes first

Boxing Tycoon earns money (game passes, Robux purchases), so every asset
must be licensed for **commercial use in a game**. "Free" is not a license.

**Rule: no license record, no import.** Every external asset gets a row in
`docs/asset-log.csv` *before* it goes into the place:

```
asset_name,roblox_asset_id,source,source_url,author,license,license_url,commercial_ok,modified,date_added,added_by
```

Keep a copy of the license text or receipt (screenshot or PDF) in your
private records. Store pages change, and the record is what proves you had
the right to use the asset.

Checklist for each source (fill in for the sources you've chosen):

| Question | Must be |
| --- | --- |
| Commercial use allowed? | Yes, explicitly |
| Use inside a game distributed to players allowed? | Yes. Some "editorial" or "personal" licenses forbid it |
| Redistribution in a compiled or uploaded form allowed? | Yes. Uploading to Roblox puts the asset on Roblox's servers |
| Attribution required? | Fine, but list credits in-game (a Credits screen arrives in M6) |
| AI-training or "no-modification" clauses? | Read them; we retopologize and retexture most assets |
| Character likeness, logos, real brands? | Never. No real boxers, brands or league logos |

Roblox's own catalog:

- **Creator Store models and meshes made by other people:** Roblox's
  terms let you use them in Roblox experiences, but the Creator Docs don't
  state a commercial-use clause for them. Prefer assets we make or
  license ourselves. If you do use a Creator Store model, log it, and
  **delete every script inside it** before it touches the place. Free
  models are the most common source of backdoors.
- **Audio:** use only sounds we own or license, or audio that is
  distributed on the Creator Store. Roblox's docs say asset privacy doesn't
  restrict audio, and the Creator Store FAQ excludes Creator Store audio
  from the composite-asset restriction. Log every sound id anyway.
- **Assets uploaded by our account or group** carry the same license as
  their source file. Uploading doesn't change who owns the rights.

## 2. Characters and rigs (R15)

Every fighter, players and NPCs alike, is an **R15** Humanoid. Combat code
finds joints by their R15 names (`LeftShoulder`, `RightElbow`, `Waist`,
`Root`, ...), and the procedural poses depend on them.

- NPCs (training dummy now, CPU fighters in M2) are built with
  `Players:CreateHumanoidModelFromDescriptionAsync` from a
  `HumanoidDescription`, so they get a standard R15 rig. To give a CPU
  fighter a custom look, set the description's body parts, clothing and
  accessories rather than hand-building rigs.
- A custom body made from scratch must follow Roblox's character body
  specification: **15 separate mesh parts** with the standard R15
  hierarchy. For marketplace-quality bodies Roblox's triangle budget is
  head 4,000, torso 1,750, each limb 1,248, **10,742 total**. Treat these as
  hard ceilings for NPC bodies too, since several fighters are on screen
  at once.
- Gloves (M3) are **accessories** welded to the hands, not mesh edits, so
  any avatar can wear any glove. Target **≤ 1,500 triangles per glove** and
  one 512×512 texture.

## 3. Meshes and textures

Roblox limits (from the Creator Docs):

- **20,000 triangles** maximum per mesh.
- **One material** per mesh object.
- Skinned meshes: **at most 4 bones** influencing any vertex.
- Textures: the docs list **4096×4096** as the maximum resolution, but
  another section on the same page mentions **1024×1024**. The table below
  stays at 1024 or less, which is safe either way.

Our budgets (much stricter, because mobile is a target platform):

| Asset | Triangles | Texture |
| --- | --- | --- |
| Small prop (≈5 studs: dumbbell, bottle) | ≤ 500 | 256×256 |
| Medium prop (≈10 studs: bench, punching bag) | ≤ 2,000 | 512×512 |
| Large piece (≈20 studs: ring, machine) | ≤ 6,000 | 1024×1024 |
| Ring rope / post | ≤ 300 | shared 256 atlas |
| Glove accessory | ≤ 1,500 | 512×512 |
| Whole gym (M6 tycoon plot, everything visible) | ≤ 150,000 | |

Texture sizes follow Roblox's own guidance (256 for ~5-stud objects, 512
for ~10, 1024 for ~20). Downsize textures before uploading. Roblox's
docs note it can improve memory use.

Import settings and conventions:

1. Model in real-world proportions: **1 stud ≈ 28 cm** for a character
   about 5 studs tall. Apply scale and rotation before export; +Y up,
   −Z forward.
2. Export **FBX** (or glTF). Import with Studio's **3D Importer**. Check the
   triangle count it reports.
3. On each MeshPart:
   - `RenderFidelity = Automatic` (Roblox lowers detail past 250 and 500
     studs).
   - `CollisionFidelity = Box` for anything players only bump into,
     `Hull` for odd shapes, `PreciseConvexDecomposition` only when it
     really matters (it costs the most). Decoration: `CanCollide`,
     `CanTouch` and `CanQuery` off.
   - Anchor everything static. `CastShadow` off for small details.
4. Use **SurfaceAppearance** (PBR) for hero pieces (ring, gloves) and plain
   `TextureID` or materials elsewhere.
5. Name assets `Category_Name_Variant` (e.g. `Prop_PunchingBag_Heavy`).
   Never rename a tagged part's tag. Code finds things by tag (see
   [ARCHITECTURE.md](ARCHITECTURE.md), "Level design hooks").

## 4. Animations

### Authoring

Author in Studio's **Animation Editor** (or Blender/Maya with an R15 rig,
exported as FBX and imported through the Animation Editor). Use the default
R15 proportions so animations fit every avatar.

The game expects these animations (`src/shared/Config/Animations.luau`):

| Key | Looped | Notes |
| --- | --- | --- |
| `Guard` | yes | Fighting stance. **Key the upper body only** (arms, torso, head) so walking still drives the legs |
| `Block` | yes | High guard, upper body only |
| `Jab`, `Cross`, `Hook`, `Uppercut` | no | Full body is fine. Mark the impact frame |
| `JabBody`, `CrossBody`, `HookBody`, `UppercutBody` | no | Same punches aimed at the body: knees bent, torso dipped |
| `SlipLeft`, `SlipRight`, `SlipBack`, `Duck` | no | About 0.3 s total, fully evaded pose from 0 to ~0.24 s |
| `HitHead`, `HitBody` | no | Short flinch, ~0.3 s |
| `KnockedDown` | yes | Lying on the canvas |
| `GetUp` | no | ~1.2 s, matching `Knockdown.StandUpInvulnerability` |

Punches face **−Z** with the lead hand on the **left** (orthodox). Southpaw
mirroring arrives with fighting styles in M2.

### Timing

You don't need to match the combat timings by hand. Each punch entry has an
`ImpactTime` (seconds into the animation where the fist lands). The game
speeds the animation up or down so that moment lines up with
`Combat.Moves.X.Windup`, so designers can retune punch speed without
re-animating. **Hits are decided by the server's timers, never by the
animation**, so an animation can't make a punch faster or slower.

Priorities are set in code (`Action` for punches, slips and reactions,
`Idle` for looping stances), so whatever you choose in the editor is
overridden.

### Publishing

1. In the Animation Editor: **⋯ → Publish to Roblox**.
2. If the game is owned by a **group**, choose that group in the
   **Creator** field. Publish every animation under the same owner as the
   game. Animations owned by another account generally won't load in your
   game. The doc pages we checked don't spell this rule out, so test each
   new animation in a live server, not just Studio.
3. Paste the id into `Config/Animations.Assets.X.Id` as `"rbxassetid://<id>"`.
   That action switches from the procedural placeholder to the asset;
   the rest keep their placeholders until they're replaced too.
4. Add a row to `docs/asset-log.csv` (source: "in-house", or the
   motion-capture or animation pack's license).

Purchased animation packs and motion capture are fine if the license allows
commercial game use (checklist in section 1). Retarget to R15, clean up,
and publish them from our account or group like any other animation.

## 5. Audio

- Sound ids go in `src/shared/Config/Feedback.luau` (`Sounds`); empty ids
  are skipped.
- Short SFX (punch impacts, whooshes, crowd, bell): mono, normalized to
  around −1 dBFS peak, trimmed to the transient. Keep each under 2 s.
- Music (M6): licensed tracks only, with the license logged; Creator Store
  audio is the simplest route.
- Every sound plays through `SoundService` with `RespectFilteringEnabled`
  on (already set in `default.project.json`), so clients can't play sounds
  for other players.

## 6. Pre-import checklist

- [ ] License recorded in `docs/asset-log.csv`, commercial use confirmed
- [ ] Triangles within the budget table above (and under 20,000 per mesh)
- [ ] Textures at the budgeted size, one material per mesh
- [ ] No scripts inside imported models
- [ ] Collision and fidelity settings set, static parts anchored
- [ ] Characters are R15. Animations are published under the game's owner
- [ ] Tested in a live server (not just Studio) on a phone-sized screen

## Sources

Roblox Creator Docs, read 2026-12-09:

- Mesh specifications: <https://create.roblox.com/docs/art/modeling/specifications>
- Texture specifications: <https://create.roblox.com/docs/art/modeling/texture-specifications>
- Character body specifications: <https://create.roblox.com/docs/avatar/character-bodies/specifications>
- Animation Editor: <https://create.roblox.com/docs/animation/editor>
- Creator Store: <https://create.roblox.com/docs/production/creator-store>
- Asset privacy: <https://create.roblox.com/docs/projects/assets/privacy>
- RenderFidelity / CollisionFidelity: <https://create.roblox.com/docs/reference/engine/enums/RenderFidelity>, <https://create.roblox.com/docs/reference/engine/enums/CollisionFidelity>
