# Code map: WebSDFCloud (WebClouds)

Where things are. What it does, its settings, demo keys and known limits: [README.md](README.md).

## How it fits together

- `WebCloudBaker` fills a `WebCloudData` resource once: a repeating tile of cloud shape stored as
  distance and density, plus detail noise. A ready-made bake ships in `web_clouds/baked/`.
- `WebCloudRenderer` (node) loads that data, or bakes it at start-up. It builds everything else in
  code: two SubViewports that take turns running the march shader, and one full-screen quad with the
  composite shader.
- The march shader draws cloud colour in the left half of its image and rough cloud depth in the right
  half. The composite shader reads both, compares them with the scene's depth, and adds cloud shadows.
- Every frame the renderer reads the camera and sun and sends all shader values from `_process()`.

## `web_clouds/` (the part to reuse)

| File | What it does | Connects to |
| --- | --- | --- |
| `WebCloudRenderer.gd` | The node you add. In order: settings, start-up and baking, building viewports and quad, quality, fades and "settled" signals, per frame, floating origin, lighting, gameplay queries. | Data, baker, both shaders, your camera, sun and sky material |
| `WebCloudData.gd` | The baked resource: generation settings, stored bytes, 3D textures, and distance and density lookups on the CPU. | Filled by the baker; read by the renderer and demo |
| `WebCloudBaker.gd` | Makes the data in stages: scatter blobs, mid-level deck, distance field, detail noise. Pauses between frames when given a SceneTree. | Used by the renderer and `tools/bake_clouds.gd` |
| `shaders/web_cloud_march.gdshader` | Ray march, cloud lighting, blending with the last frame, depth packing. | Runs in the SubViewports |
| `shaders/web_cloud_composite.gdshader` | Upsamples the clouds and hides or fogs them against meshes; depth debug views. | Runs on the quad |
| `shaders/web_cloud_shadow.gdshaderinc` | Cloud shadows on meshes. | Included by the composite |
| `baked/web_cloud_data.res` | The shipped bake. Generated: remake it, don't edit it. | |

Keep in step: the depth packing (`encode_depth()` in the march, `decode_depth()` in the composite, and
`fltDepthEncodeMax` in both), and the `R` = distance, `G` = density layout shared by the data, the
baker and both shaders.

## `demo/` and `tools/`

- `demo/web_cloud_demo.tscn` (the main scene) with `WebCloudDemo.gd` (test ships, keys, HUD, sun,
  `--capture` screenshots) and `FlyCamera.gd`.
- `tools/bake_clouds.gd` bakes without a display and overwrites the shipped bake. It takes a seed only;
  the other generation settings are the defaults in `WebCloudData.gd`.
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
- **Light, sunset, night:** `_apply_lighting()` in the renderer.
- **Speed and quality:** `_apply_quality()` and `fltResolutionScale`; check with the demo's step heatmap.
- **Halos or clouds over meshes:** the composite shader. **Shadows:** `web_cloud_shadow.gdshaderinc`.
- **Smearing or flicker:** the history part of `fragment()` in the march, and `reset_history()`.
- **Jumps when the world moves:** `shift_origin()` and `_set_volume_uniforms()`.
- **Loading and fading in:** `clouds_settled`, `get_forming_progress()` and `_update_fade()`.
- **A different kind of view:** override `_compute_view()` and `_set_composite_view_uniforms()`.
