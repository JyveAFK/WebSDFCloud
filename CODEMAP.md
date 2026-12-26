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
- The march shader draws cloud colour in the left of its image and rough cloud depth, at half size, at
  the top right. The composite shader reads both, compares them with the scene's depth, and adds cloud shadows.
- Every frame the renderer reads the camera and sun and sends all shader values from `_process()`.

## `web_clouds/` (the part to reuse)

| File | What it does | Connects to |
| --- | --- | --- |
| `WebCloudRenderer.gd` | The node you add. In order: settings, start-up and baking, building viewports and quad, quality, fades and "settled" signals, per frame, floating origin, lighting, gameplay queries. | Data, baker, both shaders, your camera, sun and sky material |
| `WebCloudData.gd` | The baked resource: generation settings, stored bytes, 3D textures, and distance and density lookups on the CPU. | Filled by the baker; read by the renderer and demo |
| `WebCloudBaker.gd` | Makes the data in stages: scatter blobs, mid-level deck, distance field, detail noise. Pauses between frames when given a SceneTree. | Used by the renderer and `tools/bake_clouds.gd` |
| `WebCloudFront.gd` | Dust wall node: movement, rolling, morphing between shapes, camera-inside effects, its own queries. | Its front data; found by the renderer |
| `WebCloudFrontData.gd` | Baked shape of one dust wall: a single box that does not repeat. Extends `WebCloudData`. | Filled by `bake_front()` in the baker |
| `WebCloudLight.gd` | Script for an `OmniLight3D` that also lights fog; `flash()`. | Found by the renderer |
| `shaders/web_cloud_march.gdshader` | Ray march through the cloud tile and the dust wall, sun and point lighting, blending with the last frame, depth packing. | Runs in the SubViewports |
| `shaders/web_cloud_composite.gdshader` | Upsamples the clouds and hides or fogs them against meshes; depth debug views. | Runs on the quad |
| `shaders/web_cloud_shadow.gdshaderinc` | Cloud and dust shadows on meshes. | Included by the composite |
| `shaders/web_cloud_front.gdshaderinc` | Where the dust wall is and how to sample it. | Included by the march and the shadow file |
| `baked/web_cloud_front.res`, `baked/web_cloud_front_b.res` | Two dust wall shapes. Generated. | |
| `baked/web_cloud_data.res` | The shipped bake. Generated: remake it, don't edit it. | |

Keep in step: that image layout (`vc2iColorSize` in the renderer, march and composite); the light array size (`intShaderLights` in the renderer, `intMaxLights` in the march); the
depth packing (`encode_depth()` in the march, `decode_depth()` in the composite, and
`fltDepthEncodeMax` in both), and the `R` = distance, `G` = density layout shared by the data, the
baker and both shaders.

## `demo/` and `tools/`

- `demo/web_cloud_demo.tscn` (the main scene) with `WebCloudDemo.gd` (test ships, keys, HUD, sun,
  `--capture` screenshots) and `FlyCamera.gd`.
- `demo/web_cloud_storm_demo.tscn` with `WebCloudStormDemo.gd`: a colony, the dust wall, lights and
  lightning. Also has `--capture`.
- `demo/DemoShell.gd` is in every demo scene: the loading screen until the clouds are finished, and the
  F1 / F2 bar. New demos are listed at the top of it.
- `tools/bake_clouds.gd` bakes without a display and overwrites the shipped bake. It takes a seed only;
  the other generation settings are the defaults in `WebCloudData.gd`. `front <seed> <file name>` bakes
  a dust wall instead.
- There are no automated tests. `--capture` saves pictures and prints image differences to read.

## Using it in another project

Copy `web_clouds/` to the same path (shaders are loaded by full `res://` path), add a `Node` with
`WebCloudRenderer.gd`, and give it the baked data. The README has the steps, the loading screen example
and how to join an existing floating origin (`shift_origin()`). Nothing in `demo/` is needed.
[SolarPunkGlider](https://github.com/JyveAFK/SolarPunkGlider)'s loading cover looks for this node and
waits on its public names, so renaming those affects it.

Names carry a type prefix (`flt`, `int`, `bol`, `vc3`, `nod`, `res`); keep to that.

## Where to start for common jobs

- **Cloud amount, height, towers, tile size:** the settings in `WebCloudData.gd`, then bake again.
  Changing them on data that is already baked does nothing until it is rebaked.
- **Cloud shapes themselves:** `_scatter_and_splat()` and `_add_deck()` in `WebCloudBaker.gd`.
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
