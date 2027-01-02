# WebClouds

Volumetric clouds for Godot's **Compatibility renderer**, so they run in a **web export (WebGL 2)**: no compute shaders, no CompositorEffect, no multiple render targets. Built and tested on Godot 4.8 rc2: desktop OpenGL and a real web export running in Chrome.

It also runs under **Forward+ and Mobile**: the composite shader picks the right depth convention for the active renderer (not yet tested there). If you use TAA or FSR2 under Forward+, expect slight smearing of clouds over moving meshes, because the composite quad writes no motion vectors.

Open the project and run it. There are two demos:

| Key | Demo | Scene |
| --- | --- | --- |
| **F1** | Clouds (starts first) | `demo/web_cloud_demo.tscn` |
| **F2** | Dust storm | `demo/web_cloud_storm_demo.tscn` |
| **F3** | Tear gas in a street | `demo/web_gas_demo.tscn` |

**On a phone or tablet:** the thumb stick flies (pull well past its rim to go fast), **Up** and **Down**
climb and sink, and dragging anywhere else looks around. Buttons on the right do what the keys do, aimed
at the cross in the middle. On sharp screens the 3D view is drawn at a lower resolution
(`fltTouchPixels` in `demo/DemoShell.gd`). Run with `-- --touch` to see this on a computer.

Press the key, or click its name at the bottom left (**H** hides it with the rest of the text). Each demo shows a "please wait" screen until its clouds are finished (the picture is `demo/loading_screen.png`, also used as the start-up splash); `demo/DemoShell.gd` is a working example of that for your own game.

## How it works

```
WebCloudData (baked once, 1.7 MB)
  shape volume 128x48x128 RG8    R = signed distance to cloud, G = base density
  detail noise 2 x 64^3 L8       billows + wisps that erode the base shape
  visual SDF (CPU only)          distance to the visible surface, for gameplay

Each frame
  SubViewport A or B (half-float, 1.5x wide, scale 0.75)   <- the two take turns
    left      : raymarch -> colour, blended with last frame (reprojected)
    top right : half-size, unlit march -> cloud entry depth + 50%-opaque depth (16-bit packed)
  Composite quad in the 3D scene
    reads the scene depth texture, upsamples the clouds 4 taps at a time,
    and hides/fogs cloud against meshes using the rough cloud depth
```

* **Empty-space skipping with the SDF.** The ray sphere-traces through clear air (it steps by the stored distance minus a safety margin) and only switches to small density steps near a cloud. The baked field is checked against brute force: its worst overestimate is 9.7 m, inside half of one 8-bit step (19.6 m).
* **Rough depth for meshes.** The march stores where the cloud starts and where it becomes half opaque. In *soft* mode a mesh fogs in gradually as it sinks into a cloud; in *hard* mode the cloud entry depth cuts cleanly.
* **Temporal blending.** Each frame jitters the ray start. Last frame's result is reprojected with the cloud depth and blended in (90%), with a disocclusion check against last frame's stored depth.
* **Lighting.** Sun light uses a short shadow march toward the sun, which also uses the SDF to skip. It adds a two-lobe phase function (silver lining), a three-octave multiple-scattering approximation and a powder term. Ambient light comes from the sky, darkened by how deep inside the cloud the point is (read straight from the SDF). Aerial perspective fades distant clouds toward the horizon colour.

### Measured in this build (software GL, so relative numbers only)

| Same view, medium quality (96 steps) | Frame time | Clouds drawn |
| --- | --- | --- |
| SDF skipping **on** | 152 ms | all, out to the horizon |
| SDF skipping **off** | 232 ms | far clouds missing: the step budget runs out |

On a real GPU expect far higher frame rates. Press **K** in the demo to compare on your machine, and **F** three times for the step-count heatmap.

## Use it in your own scene

1. Copy the `web_clouds/` and `web_shared/` folders into your project.
2. Set the project to the Compatibility renderer (required for web anyway).
3. Add a `Node`, attach `WebCloudRenderer.gd`, and set:
   * `nodCamera` (optional): your Camera3D. Leave it empty to use the scene's active camera; it is checked every frame, so switching cameras works.
   * `nodSun` (optional): your DirectionalLight3D. Its direction, colour and `light_energy` drive cloud lighting; leave it empty to use the first DirectionalLight3D in the scene. `fltFullDaylightEnergy` sets which energy counts as full daylight, and `fltNightAmbient` sets how much moon/starlight is left at night.
   * `resCloudData`: `web_clouds/baked/web_cloud_data.res`, or leave it empty to bake at startup
   * `resSkyMaterial` (optional): a ProceduralSkyMaterial to keep the sky colours matched to the sun

The composite quad is created at runtime and draws last (render priority max).

The clouds fade in when they're ready instead of popping in: `fltFadeInSeconds` (default 2.5, 0 = off) after `intFadeDelayFrames` frames. While fully faded out the clouds are not rendered, so hiding them with `fade_out()` also saves their cost. Call `fade_in(seconds)`, `fade_out(seconds)` or `fade_to(opacity, seconds)` at any time; `fade_finished` fires when a fade completes.

### Waiting for the clouds behind a loading screen

`clouds_settled` fires once, when the clouds have finished forming: baked (at runtime if needed), drawn for `intFadeDelayFrames` frames so temporal blending has settled, and the startup fade-in complete. `bolSettled` says the same for code that connects late. `get_forming_progress()` returns 0..1 for a progress bar, and `skip_fade()` finishes the fade at once when the view is covered anyway.

```gdscript
if not nodClouds.bolSettled:
	nodClouds.skip_fade()            # nobody can see it, so don't wait out the fade
	await nodClouds.clouds_settled
hide_loading_screen()
```

### Floating origin

Far from the origin, float precision falls off. The clouds handle a floating origin in two ways:

* **Automatic:** turn on `bolAutoFloatingOrigin`. When the camera gets `fltOriginShiftDistance` (default 5000 m) from the origin horizontally, every top-level Node3D under `nodWorldRoot` (default: the current scene root) moves back by the camera's position, and the clouds stay in step. `origin_shifted(vc3Shift)` fires afterwards, so you can fix anything that is not a top-level Node3D.
* **Your own system:** leave it off and call `shift_origin(vc3Shift)` right after your code moves the world by `-vc3Shift`.

Either way, the clouds and the frame-to-frame blending carry on without a seam. Shifting by 123 km x 99 km in the test changed the image no more than one frame to the next does. The shift is stored in `vc3WorldOffset` (local position + offset = absolute cloud position). Inside the shader it is wrapped to one cloud tile and one noise period, so precision never degrades however far you travel. `get_cloud_distance()` and `get_cloud_density()` take scene positions and add the offset for you.

### Cloud types

Four bakes ship with the project. Give one to the renderer's `resCloudData`, or swap while running:

| Type | File in `web_clouds/baked/` | What it is |
| --- | --- | --- |
| Cumulus | `web_cloud_data.res` | Separate heaps and towers, 1000 to 6600 m |
| Stratocumulus | `web_cloud_stratocumulus.res` | A low, lumpy sheet with gaps, 700 to 2000 m |
| Altocumulus | `web_cloud_altocumulus.res` | A high, thin field of small puffs, 4200 to 4900 m |
| Cumulonimbus | `web_cloud_cumulonimbus.res` | A storm sky: ordinary heaps with three giant thunderclouds in every 40 km, 1000 to 13000 m, with towers and anvils |

```gdscript
await nodClouds.change_clouds(load("res://web_clouds/baked/web_cloud_stratocumulus.res"), 2.0)  # fades out, then in
await nodClouds.change_clouds(WebCloudData.make(WebCloudData.CloudType.ALTOCUMULUS, 7))         # bakes a new layout first
```

Every type works with the styles, the no-repeat sky, pushers, shadows and queries. The renderer draws
one type at a time. Bake your own with `tools/bake_clouds.gd -- stratocumulus <seed>` (or `altocumulus`, or `cumulonimbus`).

The storm sky is a 4.3 MB file against 1.7 MB for cumulus, and took about as long to draw in software rendering. Leave the
file out of your export if you don't use it. Its giants rain first (see *Rain and storms*). It ignores `bolNoRepeat`, which
would cut through them. `intGiantCount` and `fltAnvilHeight` in `WebCloudData` change the giants when you bake.

### Cloud size

`fltCloudScale` on the renderer (0.5 to 4) makes any type smaller or larger, at once and without baking. Clouds grow up and out
from the height of their bases, so they never sink into the ground; fine detail grows less than they do. Rain, shadows and
gameplay queries follow. Changing it moves the clouds, so choose it for a scene rather than animating it, and use
`get_cloud_data()` when you need the heights and tile size as drawn.

### A sky that never repeats

The baked clouds are one tile (20 km for cumulus) that comes round again and again. Turn on `bolNoRepeat` and each
patch of sky (about 12 km for cumulus) uses it with its own random shift, turn and mirroring, blended along wavy
borders. It needs no extra memory or baking and works with the floating origin and all gameplay queries.

It is off by default because it is slower: about 55% more time per frame in software rendering, which
does the border work for every pixel. A graphics card should skip most of it (about a fifth of the sky
lies near a border), but that has not been measured. Press **L** in the demo to compare on yours.

Switching it moves the clouds. If you place things by cloud, ask the renderer (`get_cloud_distance()`),
not the `WebCloudData` resource, which only knows the plain tile.

### Styles

`intStyle` on the renderer changes how clouds are drawn; it can be switched while running (**Y** in the demos).

- `FLUFFY`: soft and realistic (the default).
- `ANIME`: solid puffs in three flat tones with thin outlines (`fltInkStrength`, `colInk`; 0 = no lines).
  The dust wall is drawn this way too. About 15 to 20% slower than fluffy in software rendering.
- `DUSTY`: thin, hazy cloud tinted with `colDusty`. Storms and storm walls follow it; a dust wall keeps its own colour. About 40 to 50% slower, as rays go deeper.

`colCloud` tints the clouds in the other two styles. Outlines follow the half-size depth image, so they
are slightly stepped up close; a higher `fltResolutionScale` makes them finer.

### Rain and storms

Give the renderer's `resRain` a `WebCloudRain` and the biggest clouds start to rain. Empty = dry clouds,
which then cost nothing extra.

```gdscript
$WebCloudRenderer.resRain = WebCloudRain.make(WebCloudRain.Preset.DOWNPOUR)  # DRIZZLE, STEADY, THUNDERSTORM
$WebCloudRenderer.resRain.fltCover = 0.8     # any setting can change while running
var fltRain := $WebCloudRenderer.get_rain($Ship.global_position)  # 0 = dry, 1 = the worst
```

- **Storms are places.** Clouds that stand together form a group, and the bake ranks the groups by size.
  `fltCover` sets how far down the ranking the rain reaches, so one cloud can pour while the next, across a
  gap, stays dry. `fltStrength` sets how thick, dark and wet the storms are.
- **Light.** Rain with the sun behind it glows, and its thick middle stays dark; with the sun behind you it is slate
  grey. Sunlight is followed back to where it came through the clouds, so a low sun shines in under the edge.
- **How far you see in it:** about 15 km in drizzle, 2 km in steady rain, 400 m in a downpour and 150 m in the worst of a
  thunderstorm. `fltRainThickness` changes that.
- **Meshes** fade into the rain in front of them and darken under cloud, without `bolCloudShadows`.
  The whole lit colour darkens, as with cloud shadows.
- **How it is fast:** a 512 x 512 map of the sky from above holds how much light gets through and how stormy it
  is. It is drawn only when the sun, the settings or the place change. The rain is drawn at half the clouds' size,
  into a part of their image that was empty.
- **Limits:** rain falls out to 32 km. The cover cannot make clouds bigger or close gaps, as their shapes are baked:
  use the storm sky or `fltCloudScale` for bigger ones.
  Line of sight (`WebSight`) does not see rain yet, ships do not part it, and lights do not glow in it.

`demo/web_rain_demo.tscn` (F4) has a slider for every setting, and can save them or copy them as text.
Older bakes get their storm map when they load; `tools/bake_clouds.gd -- weather` adds it to the shipped ones.

### A single storm

`WebCloudStorm` is one thundercloud that you place, move and grow, over any sky or with no other clouds at all.

```gdscript
var nodStorm := WebCloudStorm.new()
nodStorm.fltGrowth = 0.0            # 0 = small heap, 0.5 = tower, 1 = full anvil
add_child(nodStorm)
nodStorm.global_position = Vector3(8000, 0, -12000)  # the ground under its middle
nodStorm.grow_to(1.0, 60.0)         # over a minute; growth_finished says when
```

- It travels, and its anvil streams, along its -Z axis: `fltSpeed`, `bolMoving`.
- It brings its own rain and darkness (`fltRain`), even when `resRain` is empty. If `resRain` is set, its look settings are used.
- It climbs as it grows: it blends between three baked shapes, each stretched to the storm's height at that moment.
  `tools/bake_clouds.gd -- storm <seed>` bakes another one. The three files take 1.5 MB.
- It uses the renderer's one slot for moving shapes, so it replaces a `WebCloudFront` dust wall: the nearest is drawn.
- Close to it, the frame costs about twice as much (software rendering, storm filling the view); from 22 km, about the same.

### A storm wall

`WebCloudStormWall` is a line of thunderclouds, as along a cold front. It is used like a `WebCloudStorm` and grows the same way.
The line runs along its X axis and travels along -Z.

- `fltLength` is how long it is (80 km to start with). One baked piece of 24 km, with five storms, is drawn end to end, so length
  costs no memory. Both ends taper off.
- `fltBow`, `fltWander` and `fltHeightVariation` bend the line and vary its height, so the repeats don't show.
- The rain is hardest under its front and eases off behind.
- `tools/bake_clouds.gd -- wall <seed>` bakes another piece. The three files take 2.8 MB.
- It costs more than a single storm, as it fills more of the view. In software rendering: about 390 ms a frame alone from 26 km,
  530 ms close up, and 1070 ms close up behind a full sky of clouds (that sky alone is about 300 ms).

### The edge of a front

`WebCloudEdge` draws a line across the sky: clear air in front, the renderer's clouds behind. The line runs along its X axis
without end; the clear side is -Z, the way it travels.

```gdscript
var nodEdge := WebCloudEdge.new()
nodEdge.nodFollowWall = $StormWall   # optional: a whole cold front, moving and bending with the wall
nodEdge.fltRain = 0.7                # rain of its own, hardest just behind the line
add_child(nodEdge)
```

- With the stratocumulus sheet and no wall, it is the sharp edge of a cloud sheet as seen from a plane.
- Clouds shrink toward the line over `fltSoftness` metres. `fltRagged`, `fltWander` and `fltBow` shape the line.
- It costs next to nothing, and the clear side is quick to draw. Rain, shadows and gameplay queries follow it.
- It cuts only the repeating clouds. They stay where they are as it passes: more of them appear behind it. One edge at a time.

`get_sunlight(position)` on the renderer says how much sun gets through all clouds to a place, 0 to 1. With rain, the renderer
also uses it to turn down the sun's highlight on water (`light_specular` of the sun) when cloud covers it. Turn that off with
`bolDimSunGlint`.

### Cloud shadows

Turn on `bolCloudShadows` and meshes darken where clouds sit between them and the sun. The composite marches the cloud volume toward the sun from each mesh pixel (`intShadowSteps`, default 6). `fltShadowStrength` (default 0.6) sets how dark full cover gets, and `fltShadowDensity` sets how quickly cloud turns into shadow. Shadows fade with the sun's daylight and with the cloud fade. This is a screen-space approximation: it darkens the whole lit colour, so emissive parts dim too, and the meshes' own lighting is unchanged.

### Moving dust wall (storm front)

`WebCloudFront` is a dust or fog bank that touches the ground and rolls across the scene. Try it in `demo/web_cloud_storm_demo.tscn`.

1. Add a `Node3D`, attach `WebCloudFront.gd` and give it `web_clouds/baked/web_cloud_front.res` (or nothing: it bakes its own at start-up, about 2 s of work).
2. Place it where the middle of the wall should meet the ground. The wall faces and moves along the node's **-Z**, at `fltSpeed` metres per second.
3. For a cloudless planet, turn off `bolCloudLayer` on the `WebCloudRenderer`.

* **Moving needs no re-bake.** The same baked shape is sampled through the node's transform. Cloud shadows, the floating origin and the gameplay queries follow it.
* **It boils.** Billows climb the face and roll back over the top at `fltRollSpeed`.
* **Look:** `colDust`, `fltExtinction` and the erosion settings. `fltStrength` thins the whole wall out, to 0 = gone.
* **Changing shape:** `morph_to(resData, seconds)` blends to another baked shape, `bake_and_morph(seed, seconds)` bakes one in the background first (on its own thread; web exports without threads spread it over frames), and `resMorphDataArray` with `fltMorphInterval` cycles by itself. Shapes must have the same box size.
* **Camera inside:** `fltEngulfed` (0..1) and `engulfed_changed` tell you when the dust arrives. Set `nodWorldEnvironment` and its fog, ambient light and sky brown out too, then return to their own values.
* **New shapes:** `godot --headless --path . --script res://tools/bake_clouds.gd -- front <seed> <file name>`. Height, slope, curve and bulge size are settings on `WebCloudFrontData`.

Only the nearest visible front is drawn.

### Lights in the clouds and dust

Attach `WebCloudLight.gd` to an `OmniLight3D`. It lights meshes as usual, and the fog around it glows: wide and dim when the light is deep inside, a bright core near the surface, with denser billows dark in front and lit at the rims.

* `light_color` and `light_energy` drive both. `fltFogEnergy` scales only the glow, `fltFogRange` is its reach (separate from `omni_range`; it usually wants to be much larger), and `fltFogCoreSize` softens the core.
* `bolFogShadows` off is cheaper and gives an even halo.
* `flash(peak_energy, seconds)` is for lightning and weapon fire. Flashes are at full brightness on their first frame and leave no trail.
* The renderer draws the strongest lights near the camera: `intMaxFogLights` (6), or `intMaxFogLightsWeb` (3) in a web export. `fltFogLightDimming` sets how deep a light can be and still show.

### Tear gas and smoke (`web_gas/`)

Gas that billows out at ground level, creeps around walls and blocks sight. It is separate from the
clouds (centimetres instead of kilometres) and works without them: copy `web_gas/` and `web_shared/`.

1. Add a `Node3D` with `WebGasField.gd` on the ground in the middle of the area and set `vc3Size`.
   At start-up it finds the solid cells: anything with a collision shape on `intCollisionMask`, except
   rigid bodies. Call `rescan()` if walls move.
2. Throw a canister, or release gas yourself:

```gdscript
var nodCanister := WebGasCanister.new()
nodCanister.fltVolume = 1500.0            # cubic metres of gas
add_child(nodCanister)
nodCanister.global_position = vc3Muzzle
nodCanister.launch_at(vc3Target, 1.2)     # lands there in 1.2 s, trailing smoke

nodField.release(vc3Position, 1200.0, 20.0)  # volume, seconds before it clears
```

Two separate options, which can be mixed:

- `intType`: `TEAR_GAS`, `SMOKE`, `STEAM`, `SAND`, or `CUSTOM` (your own four colours).
- `intStyle`: `ANIME` (flat tones, ink lines), `FLUFFY` (smooth, soft edges) or `DUSTY` (hazy).

For gameplay: `is_in_gas(position)`, `get_gas_depth(position)` and `get_visibility(from, to)` (1 = clear,
0 = nothing; gas only, so check walls with a raycast).

How it works: each release works out how far every cell is from the source *going around walls*. That
distance minus how far the gas has spread is a distance field, so spreading only changes one number per
release. It spreads by volume, so gas goes further in narrow streets.

Limits: 8 releases at once (a ninth replaces the oldest), each release is worked out just before
it shows (well under 0.1 s, longer on slow machines), walls should be at least half a cell (0.38 m) thick, and gas stops at the edge of the box.

Speed: where there are threads, a release is worked out in the background and costs the game almost
nothing. Web builds without threads do it a little every frame instead (`fltBudgetMsec`, 3 ms), one
release after another. The gas and trail shaders are compiled while the field gets ready, so keep a
loading screen up until `field_ready`: a camera must be active for that to work.

### Ships and explosions push clouds and gas aside (`web_shared/WebPusher.gd`)

One node moves both the clouds and the gas. Nothing is cut out: cloud and gas are squeezed outward, so
puffs ride along, and they slide back as the pusher lets go.

```gdscript
# On a ship or vehicle: a hole that is dragged along, with a wake that closes behind it.
var nodPusher := WebPusher.new()
nodPusher.fltRadius = 200.0        # a bit larger than the hull
nodPusher.fltWakeSeconds = 4.0
nodShip.add_child(nodPusher)

# A blast: thrown outward, then settles back over 8 seconds. Frees itself.
WebPusher.explode(self, vc3Position, 400.0, 8.0)
```

The dust wall, cloud shadows and the gameplay queries follow it too. Gas is not pushed through walls.
Each renderer uses the 8 pushers that look biggest from the camera. Cost per frame in software
rendering: next to nothing with none, 10 to 15% with one, about 65% with eight.

### Line of sight (`web_shared/WebSight.gd`)

`WebSight.get_visibility(self, from, to)` gives 1 for clear air down to 0 for nothing, counting clouds,
the dust wall and gas together (a query through cloud took about 0.15 ms). For enemies:

```gdscript
if WebSight.can_see(self, vc3Eyes, vc3Player, 0.15, 1):  # needed visibility, physics layers of walls
```

Pass a wall mask only from `_physics_process()`. Clouds are judged by their base shape, so thin wisps
do not count.

### Gameplay queries (CPU, cheap)

```gdscript
var fltDist := nodClouds.get_cloud_distance(vc3Pos)   # metres to the visible cloud surface, negative inside
var fltDensity := nodClouds.get_cloud_density(vc3Pos) # 0..1, rough visible density
```

These use the **visual** distance field. `resCloudData.get_signed_distance(vc3Pos, true)` returns the conservative skip boundary instead, which is further out because the shader's noise erodes the cloud edge.

### Baking new clouds

* In the editor: change the seed or the *Generation* settings on a new `WebCloudData` and run the scene with it. It bakes on startup with progress in the HUD and console, then saves to `strBakeSavePath`. If a file is already there, it is kept and a warning appears in the debugger. To save the new bake, turn on `bolOverwriteBake` on the renderer, or set `strBakeSavePath` to a new file.
* Offline: `godot --headless --path . --script res://tools/bake_clouds.gd -- <seed>` (about 4 s). This always replaces the shipped bake.
* At runtime on the web: the bake spreads over frames (12 ms per frame) so the page never freezes. It is faster and smaller to ship a pre-baked `.res`.

## Water on the camera

Add a `WebCloudLens` node and set its `nodClouds`. Rain puts drops on the camera and cloud leaves fine beads. They
bend the picture behind them, run down the glass, leave trails, flow together, and stream outward when you fly
fast. In dry air they shrink and go. Dust walls and the `DUSTY` style stay dry.

* `fltAmount`, `fltDropSize`, `fltBend` and `intMaxDrops` set the look. `bolSheltered = true` for a camera under a
  roof or in a cabin, and `clear()` wipes the glass.
* It draws on canvas layer -1, above the 3D view and below your interface.
* It costs nothing while dry. Wet, it copies the picture once and draws only the pixels under each drop.

## Wet ground

`get_wet_map()` on the renderer gives a ground shader what it needs to get wet under the rain: the weather map seen
from above and how to read it. [NoisyTerrain](https://github.com/JyveAFK/NoisyTerrain) uses it for dark ground,
puddles and a sheen toward the sun (`wet.gdshaderinc` there).

## Water, haze and Forward+

* `bolWater` and `fltWaterHeight`: see-through water is not in the depth texture, so tell the clouds where it is.
* `fltShadowHaze`: haze or fog per metre, so cloud shadows darken the land and not the haze in front of it.

## Faster on weak graphics cards

`bolSpread` works out a quarter of the cloud picture each frame and keeps the rest from earlier frames. Edges get a
little softer. It pauses by itself while a storm, dust wall, fog lights or pushers show.

## A steady frame rate, and web builds

Set `intHoldFps` on the renderer (0 = off) to hold a frame rate. It caps the game there, and while frames run late
it draws the clouds with less detail: first less resolution, then lower quality. The rest of the scene stays sharp.
`intQuality` and `fltResolutionScale` are the most it uses.

* **More detail again:** a cap hides how much time is to spare, so after 20 s of steady frames it tries one step more.
  If that is too slow it goes back within about 2 s, and waits twice as long before the next try (up to 5 minutes).
* **When something else is slow** (terrain, physics), less cloud detail does not help. It notices, puts the detail
  back and leaves the clouds alone for a minute.
* **The cap** is `Engine.max_fps`. If your game or project already sets one, that stays. `bolHoldCaps = false` means no cap.
* **Web exports** start with `intWebHoldFps` (30), `intWebQuality` (medium) and `fltWebResolutionScale` (0.6) instead.
  Turn that off with `bolWebSettings`, for example when your game has its own graphics menu.
* `describe_pace()` gives a line for the screen, such as "holding 30 fps, clouds at 0.60 medium". Each change is also
  printed in the console.

## Demo controls

| Key | Action |
| --- | --- |
| Click, Esc | Look round (either button captures the mouse), let go of it |
| WASD, Q/E, Shift, wheel | Move, down/up, fast, speed |
| 1 / 2 / 3 | Quality low / medium / high (64 / 96 / 144 steps) |
| R | Cloud resolution scale 0.35 / 0.5 / 0.75 / 1.0 (starts at 0.75) |
| K | SDF skipping on/off |
| O | Cloud shadows on/off (the green test deck sits below the clouds) |
| T | Temporal blending on/off |
| M | Drops on the camera on/off (clouds and rain demos) |
| I | Hold 30 fps / 60 fps / no frame rate (web builds start at 30) |
| Y | Style: anime, fluffy, dusty (also in the dust storm demo) |
| C | Cloud type: cumulus, stratocumulus, altocumulus, storm sky |
| L | Repeating sky / sky that never repeats |
| P | Freighter that ploughs through the clouds on/off |
| X | Blast at the crosshair (all demos). In the gas demo, **3** sends a van through |
| Z | Soft / hard mesh depth |
| F | Debug: cloud depth, mesh visibility, step heatmap |
| V | Escort ship on/off |
| G | Next viewpoint (start, toward sun, above tops, under base, inside cloud) |
| Arrows | Move the sun (left/right azimuth, up/down elevation) |
| H | Hide HUD |

In the rain demo: **1** to **4** weather, **5** your saved weather, **0** dry, **C** cloud type, **T** a single storm,
then it alone, a storm wall, the wall alone, a whole cold front, the edge of a cloud sheet from the air, then none; the top line says which, **U** sliders, **J** moves the sun
(behind the rain, behind you, to the side, overhead), **V** quality, and **G**, **Y**, **L**, arrows and **H** as above.

The grey "ladder" ships are placed 60 m in front of the cloud, then 30, 90 and 250 m inside it, so you can see the soft and hard depth modes side by side.

`-- --capture=<folder>` runs the viewpoints, saves screenshots and quits (used for testing).

## Web notes

* Export with the **nothreads** web template (the default); `export_presets.cfg` is included. The web build is about 34 MB, of which the Godot engine is 32 MB and the four cloud types together about 8.5 MB before compression.
* Half-float viewports need `EXT_color_buffer_half_float` / `EXT_color_buffer_float`, which practically every desktop browser has. If you need to support devices without it, set `bolHdrStorage = false`. Colour is then stored scaled into 8 bits, with some banding.
* For phones, start at quality LOW and scale 0.35.

## Known limits / next steps

* **Storm front and fog lights are only tested in Compatibility** (desktop and a web export), not Forward+ or Mobile. In software rendering the wall added about 60% to a frame and the storm demo's lights another 15 to 25%.
* **Depth is per low-res pixel.** At mesh silhouettes the 4-tap composite keeps halos small but not zero. The default scale is now 0.75 for tighter edges; 0.5 is about 2.2x cheaper if you need the speed.
* **Your PaintedClouds points** can feed this baker directly: `_scatter_and_splat` only needs a list of spheres (centre, radius, base height).

## Files

* `web_clouds/WebCloudRenderer.gd`: viewports, the frame-to-frame swap, uniforms, lighting, queries
* `web_clouds/WebCloudBaker.gd`: scatter, splat, exact periodic distance transform, detail noise (yields between frames)
* `web_clouds/WebCloudData.gd`: baked resource, texture building, CPU sampling
* `web_clouds/shaders/web_cloud_march.gdshader`: raymarch pass (canvas_item)
* `web_clouds/shaders/web_cloud_composite.gdshader`: depth-aware composite (spatial)
* `demo/`: demo scenes, fly camera, HUD, capture mode, loading screen and demo switching (`DemoShell.gd`)
* `tools/bake_clouds.gd`: offline bake
