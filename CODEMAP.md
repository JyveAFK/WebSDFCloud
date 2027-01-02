# Code map: WebSDFCloud (WebClouds)

Where things are. What it does, its settings, demo keys and known limits: [README.md](README.md).

## How it fits together

- `WebCloudBaker` fills a `WebCloudData` resource once: a repeating tile of cloud shape stored as
  distance and density, plus detail noise. A ready-made bake ships in `web_clouds/baked/`.
- `WebCloudRenderer` (node) loads that data, or bakes it at start-up. It builds everything else in
  code: two SubViewports that take turns running the march shader, and one full-screen quad with the
  composite shader.
- `WebCloudFront` (a moving dust wall) and `WebCloudLight` (lights that glow in fog) are optional scene
  nodes. They join a group; the renderer finds them there every frame and passes them to the shaders.
- `WebCloudRain` (settings) in the renderer's `resRain` turns on rain. `WebCloudWeather` ranks the clouds into storms when
  baking; `WebCloudRainMap` draws a top-down map of light and storms from that, and the march and composite read it.
- The march shader draws cloud colour in the left of its image and, at half size, rough cloud depth at
  the top right and rain at the bottom right. The composite shader reads both, compares them with the scene's depth, and adds cloud shadows.
- Every frame the renderer reads the camera and sun and sends all shader values from `_process()`.

## `web_clouds/` (the part to reuse)

| File | What it does | Connects to |
| --- | --- | --- |
| `WebCloudRenderer.gd` | The node you add. In order: settings, start-up and baking, building viewports and quad, quality, fades and "settled" signals, per frame, floating origin, lighting, gameplay queries. | Data, baker, both shaders, your camera, sun and sky material |
| `WebCloudLens.gd` | Water on the camera: adds, moves, merges and dries the drops, and draws them as one MultiMesh of quads. Optional node. | Asks the renderer for `get_rain()` and `get_cloud_water()` at the camera |
| `shaders/web_cloud_resolve.gdshader` | Only with `bolSpread`: puts the quarter of the picture drawn this frame into the whole one, and passes depth and rain on. | Between the march and the composite |
| `shaders/web_cloud_lens.gdshader` | One drop: its outline, and the picture bent through it. | Used by `WebCloudLens` |
| `WebCloudPace.gd` | Holds a frame rate: judges frame times each second and picks one of seven levels of detail. Knows nothing of the clouds themselves. | Updated by the renderer (`_update_pace()`), which applies the level in `get_drawn_scale()` and `get_drawn_quality()` |
| `WebCloudData.gd` | The baked resource: generation settings, stored bytes, 3D textures, and distance and density lookups on the CPU. `get_scaled()` makes a resized view of it that shares the bytes. | Filled by the baker; read by the renderer and demo |
| `WebCloudBaker.gd` | Makes the data in stages: scatter blobs, mid-level deck, distance field, detail noise. Pauses between frames when given a SceneTree. | Used by the renderer and `tools/bake_clouds.gd` |
| `WebCloudPatches.gd` | The no-repeat sky for CPU queries, and its shader values. | Used by the renderer; same maths as `web_cloud_shape.gdshaderinc` |
| `WebCloudRain.gd` | Weather settings and presets; storm strength by rank. | `resRain` on the renderer |
| `WebCloudWeather.gd` | Which clouds are storms: cloud groups, their ranks, cloud base heights, as one small picture per bake. | Called by the baker, or by the data for old bakes; read by the map shader and `get_rain()` |
| `WebCloudRainMap.gd` | SubViewport with the top-down map around the camera; decides when to draw it again. | Made by the renderer, first, so it is drawn before the clouds |
| `WebCloudStorm.gd` | One thundercloud to place, move and grow (extends `WebCloudFront`, uses its slot). | Found by the renderer; its rain goes into the weather map |
| `WebCloudStormWall.gd` | A long line of storms: one baked piece drawn end to end, bent and tapered (extends `WebCloudStorm`). | Bends in `get_warp()`; three pieces ship in `baked/web_cloud_wall_*.res` |
| `WebCloudEdge.gd` | A line with clear air in front and the repeating clouds behind, with rain of its own; can follow a storm wall. | Found by the renderer (`get_edge()`); cuts in `sample_shape()` and the rain map |
| `WebCloudStormData.gd` | One growth stage of it (extends `WebCloudFrontData`). | Baked by `bake_storm()`, three ship in `baked/web_cloud_storm_*.res` |
| `WebCloudFront.gd` | Dust wall node: movement, rolling, morphing between shapes, camera-inside effects, its own queries. | Its front data; found by the renderer |
| `WebCloudFrontData.gd` | Baked shape of one dust wall: a single box that does not repeat. Extends `WebCloudData`. | Filled by `bake_front()` in the baker |
| `WebCloudLight.gd` | Script for an `OmniLight3D` that also lights fog; `flash()`. | Found by the renderer |
| `shaders/web_cloud_march.gdshader` | Ray march through the cloud tile and the dust wall, sun and point lighting, blending with the last frame, depth packing. | Runs in the SubViewports |
| `shaders/web_cloud_composite.gdshader` | Upsamples the clouds and hides or fogs them against meshes; depth debug views. | Runs on the quad |
| `shaders/web_cloud_rain_map.gdshader` | Draws that map: sunlight and sky light through the clouds, storm strength, base height. | Runs in `WebCloudRainMap` |
| `shaders/web_cloud_rain.gdshaderinc` | Reading the map (`rain_map()`), rain thickness, where rain falls. | Included by the march and the composite |
| `shaders/web_cloud_shape.gdshaderinc` | Reading the cloud tile: `sample_shape()`, plain or without repeats. | Included by the march and the shadow file |
| `shaders/web_cloud_shadow.gdshaderinc` | Cloud and dust shadows on meshes. | Included by the composite |
| `shaders/web_cloud_front.gdshaderinc` | Where the dust wall is and how to sample it. | Included by the march and the shadow file |
| `baked/web_cloud_front.res`, `baked/web_cloud_front_b.res` | Two dust wall shapes. Generated. | |
| `baked/web_cloud_stratocumulus.res`, `baked/web_cloud_altocumulus.res`, `baked/web_cloud_cumulonimbus.res` | The other cloud types. Generated. | |
| `baked/web_cloud_data.res` | The shipped cumulus bake. Generated: remake it, don't edit it. | |

Keep in step: that image layout (`vc2iColorSize` in the renderer, march and composite); the light array size (`intShaderLights` in the renderer, `intMaxLights` in the march); the
storm maths (`storm_of_rank()` and `get_extinction()` in `WebCloudRain.gd`, `get_core()` in `WebCloudWeather.gd`, `WebCloudStorm.gd` and `WebCloudStormWall.gd`, the wall's bends (`get_warp()` and `front_warp()`), the edge (`get_behind()` and `edge_behind()`, `_cut_density()` and `sample_shape()`), and the
rain shaders); the
depth packing (`encode_depth()` in the march, `decode_depth()` in the composite, and
`fltDepthEncodeMax` in both), and the `R` = distance, `G` = density layout shared by the data, the
baker and both shaders.

## `web_shared/` (needed by both `web_clouds/` and `web_gas/`)

| File | What it does | Connects to |
| --- | --- | --- |
| `WebPusher.gd` | Ships and blasts that shove clouds and gas aside: wake, `explode()`, picking the 8 that matter, `look_up()` for CPU queries. | Found through a group by the renderer and the gas field |
| `WebSight.gd` | Line of sight through clouds, dust and gas together. | Calls `get_visibility()` on everything in its group |
| `shaders/web_push.gdshaderinc` | `push_at()`: where the cloud or gas at a point came from. | Included by the march, shadow and gas shaders |

Keep in step: `push_at()` and `look_up()`, and the three constants at the top of both files.

## `web_gas/` (tear gas and smoke; does not need `web_clouds/`)

| File | What it does | Connects to |
| --- | --- | --- |
| `WebGasField.gd` | The node you add. In order: settings (type, style), finding solid cells, releasing, spreading around walls (`_work()`, on a thread or in slices), sending shader values, gameplay queries. | Physics world, noise, gas shader |
| `WebGasCanister.gd` | Thrown canister: flight, fuse, puff trail, then `release()`. | Finds its field through a group |
| `WebGasNoise.gd`, `baked/web_gas_noise.res` | Puff pattern: `R` = domes, `G` = distance to a crease. Generated by `tools/bake_gas_noise.gd`. | Read by the gas shader |
| `shaders/web_gas.gdshader` | Traces the gas surface; the three styles, ink lines, haze inside, ground shadow. | On a box around the live gas |
| `shaders/web_gas_trail.gdshader`, `web_gas_trail_line.gdshader` | Trail puffs and their outline. | Colours from `apply_look()` |

Keep in step: 8 releases (`intMaxReleases` in the field and the shader, two textures of four channels),
and the `GasStyle` order with `intStyle` in the shader.

## `demo/` and `tools/`

- `demo/web_cloud_demo.tscn` (the main scene) with `WebCloudDemo.gd` (test ships, keys, HUD, sun,
  `--capture` screenshots) and `FlyCamera.gd`.
- `demo/web_cloud_storm_demo.tscn` with `WebCloudStormDemo.gd`: a colony, the dust wall, lights and
  lightning. Also has `--capture`.
- `demo/web_gas_demo.tscn` with `WebGasDemo.gd`: a street built in code, canisters, a launcher volley,
  types and styles. Also has `--capture`.
- `demo/web_rain_demo.tscn` with `WebRainDemo.gd`: storms over hills, sliders for the weather, presets, saving.
  Also has `--capture`.
- `demo/DemoShell.gd` is in every demo scene: the loading screen until the scene is finished, and the
  F1 to F4 bar, sized for fingers on phones and tablets.
  Each demo's touch buttons are listed there.
- `demo/TouchControls.gd`: thumb stick, drag to look and buttons on touch screens. Drives `FlyCamera.gd`
  and sends the demos their usual keys. New demos are listed at the top of it.
- `tools/bake_clouds.gd` bakes without a display and overwrites the shipped bake. It takes a seed, or a cloud type and a seed;
  the other generation settings are the defaults in `WebCloudData.gd`. `front <seed> <file name>` bakes
  a dust wall instead.
- There are no automated tests. `--capture` saves pictures and prints image differences to read.

## Using it in another project

Copy `web_clouds/` and `web_shared/` to the same paths (shaders are loaded by full `res://` path), add a `Node` with
`WebCloudRenderer.gd`, and give it the baked data. The README has the steps, the loading screen example
and how to join an existing floating origin (`shift_origin()`). Nothing in `demo/` is needed.
[SolarPunkGlider](https://github.com/JyveAFK/SolarPunkGlider)'s loading cover looks for this node and
waits on its public names, so renaming those affects it.

Names carry a type prefix (`flt`, `int`, `bol`, `vc3`, `nod`, `res`); keep to that.

## Where to start for common jobs

- **Gas look:** `shade()` in `web_gas.gdshader`. **How it spreads:** `_spread()` in `WebGasField.gd`.
- **Cloud amount, height, towers, tile size:** the settings in `WebCloudData.gd`, then bake again.
  Changing them on data that is already baked does nothing until it is rebaked.
- **Cloud shapes themselves:** `_scatter_and_splat()` and `_add_deck()` (cumulus), `_lay_sheet()`
  (stratocumulus), `_lay_puff_rows()` (altocumulus) and `_build_giant()` (thunderclouds) in `WebCloudBaker.gd`. **A new type:** add it to
  `CloudType` and `make()` in `WebCloudData.gd`, then to `bake()`.
- **Rain look and light:** `march_rain()` in the march. **Which clouds rain:** `make()` in `WebCloudWeather.gd` (then
  `tools/bake_clouds.gd -- weather`) and `storm_of_rank()`. **Dark ground, meshes in rain:** `under_cloud()` and `rain_before()` in
  the composite.
- **Cloud size:** `fltCloudScale` on the renderer and `get_scaled()` in `WebCloudData.gd`. The renderer draws and asks `_resDrawn`,
  the resized copy, never `resCloudData` directly.
- **The single storm:** growth in `_apply_growth()`, shape in `_build_giant()` (the wall: `_build_wall()`), its rain in `storm_core()` of the rain map shader.
- **Look (density, wisps, haze):** the Look settings on the renderer, then `cloud_density()` in the march.
- **Anime style:** `anime_shade()` and the `bolAnime` branch in the march; outlines are `ink_at()` in the
  composite. **Other styles:** where `intStyle` is read in the renderer.
- **Dust wall shape:** `_shape_front()` in the baker and the Front settings in `WebCloudFrontData.gd`, then
  bake. **Its colour and billows:** the settings on `WebCloudFront`, then `front_density()` in the march.
- **Lights in fog:** `_set_light_uniforms()` in the renderer, then `light_transmit()` and the point light
  loop in the march.
- **Light, sunset, night:** `_apply_lighting()` in the renderer.
- **Speed and quality:** `_apply_quality()` and `fltResolutionScale`; check with the demo's step heatmap.
- **Halos or clouds over meshes:** the composite shader. **Shadows:** `web_cloud_shadow.gdshaderinc`.
- **Smearing or flicker:** the history part of `fragment()` in the march, and `reset_history()`.
- **Jumps when the world moves:** `shift_origin()` and `_set_volume_uniforms()`.
- **Loading and fading in:** `clouds_settled`, `get_forming_progress()` and `_update_fade()`.
- **A different kind of view:** override `_compute_view()` and `_set_composite_view_uniforms()`.
