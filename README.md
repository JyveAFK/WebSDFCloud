# WebClouds

Volumetric clouds for Godot's **Compatibility renderer**, so they run in a **web export (WebGL 2)**: no compute shaders, no CompositorEffect, no multiple render targets. Built and tested on Godot 4.8 rc2: desktop OpenGL and a real web export running in Chrome.

It also runs under **Forward+ and Mobile**: the composite shader picks the right depth convention for the active renderer (not yet tested there). If you use TAA or FSR2 under Forward+, expect slight smearing of clouds over moving meshes, because the composite quad writes no motion vectors.

Open the project and run it. The demo scene is `demo/web_cloud_demo.tscn`.

## How it works

```
WebCloudData (baked once, 1.7 MB)
  shape volume 128x48x128 RG8    R = signed distance to cloud, G = base density
  detail noise 2 x 64^3 L8       billows + wisps that erode the base shape
  visual SDF (CPU only)          distance to the visible surface, for gameplay

Each frame
  SubViewport A or B (half-float, 2x wide, scale 0.5)   <- the two take turns
    left half : raymarch -> colour, blended with last frame (reprojected)
    right half: cheap march -> cloud entry depth + 50%-opaque depth (16-bit packed)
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

1. Copy the `web_clouds/` folder into your project.
2. Set the project to the Compatibility renderer (required for web anyway).
3. Add a `Node`, attach `WebCloudRenderer.gd`, and set:
   * `nodCamera` (optional): your Camera3D. Leave it empty to use the scene's active camera; it is checked every frame, so switching cameras works.
   * `nodSun` (optional): your DirectionalLight3D. Its direction, colour and `light_energy` drive cloud lighting; leave it empty to use the first DirectionalLight3D in the scene. `fltFullDaylightEnergy` sets which energy counts as full daylight, and `fltNightAmbient` sets how much moon/starlight is left at night.
   * `resCloudData`: `web_clouds/baked/web_cloud_data.res`, or leave it empty to bake at startup
   * `resSkyMaterial` (optional): a ProceduralSkyMaterial to keep the sky colours matched to the sun

The composite quad is created at runtime and draws last (render priority max).

The clouds fade in when they're ready instead of popping in: `fltFadeInSeconds` (default 2.5, 0 = off) after `intFadeDelayFrames` frames. Call `fade_in(seconds)`, `fade_out(seconds)` or `fade_to(opacity, seconds)` at any time; `fade_finished` fires when a fade completes.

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

### Cloud shadows

Turn on `bolCloudShadows` and meshes darken where clouds sit between them and the sun. The composite marches the cloud volume toward the sun from each mesh pixel (`intShadowSteps`, default 6). `fltShadowStrength` (default 0.6) sets how dark full cover gets, and `fltShadowDensity` sets how quickly cloud turns into shadow. Shadows fade with the sun's daylight and with the cloud fade. This is a screen-space approximation: it darkens the whole lit colour, so emissive parts dim too, and the meshes' own lighting is unchanged.

### Gameplay queries (CPU, cheap)

```gdscript
var fltDist := nodClouds.get_cloud_distance(vc3Pos)   # metres to the visible cloud surface, negative inside
var fltDensity := nodClouds.get_cloud_density(vc3Pos) # 0..1, rough visible density
```

These use the **visual** distance field. `resCloudData.get_signed_distance(vc3Pos, true)` returns the conservative skip boundary instead, which is further out because the shader's noise erodes the cloud edge.

### Baking new clouds

* In the editor: change the seed or the *Generation* settings on a new `WebCloudData` and run the scene with it. It bakes on startup with progress in the HUD and console, then saves to `strBakeSavePath`.
* Offline: `godot --headless --path . --script res://tools/bake_clouds.gd -- <seed>` (about 4 s).
* At runtime on the web: the bake spreads over frames (12 ms per frame) so the page never freezes. It is faster and smaller to ship a pre-baked `.res`.

## Demo controls

| Key | Action |
| --- | --- |
| Click / right-drag, Esc | Look (click captures the mouse) |
| WASD, Q/E, Shift, wheel | Move, down/up, fast, speed |
| 1 / 2 / 3 | Quality low / medium / high (64 / 96 / 144 steps) |
| R | Cloud resolution scale 0.35 / 0.5 / 0.75 / 1.0 (starts at 0.75) |
| K | SDF skipping on/off |
| O | Cloud shadows on/off (the green test deck sits below the clouds) |
| T | Temporal blending on/off |
| Z | Soft / hard mesh depth |
| F | Debug: cloud depth, mesh visibility, step heatmap |
| V | Escort ship on/off |
| G | Next viewpoint (start, toward sun, above tops, under base, inside cloud) |
| Arrows | Move the sun (left/right azimuth, up/down elevation) |
| H | Hide HUD |

The grey "ladder" ships are placed 60 m in front of the cloud, then 30, 90 and 250 m inside it, so you can see the soft and hard depth modes side by side.

`-- --capture=<folder>` runs the viewpoints, saves screenshots and quits (used for testing).

## VR (vr-mode branch, experimental)

`WebCloudVRRenderer` is a drop-in replacement for `WebCloudRenderer` in XR scenes. It subclasses it and only overrides the view setup (`_compute_view`), so baking, lighting, fades, the floating origin, cloud shadows and queries all behave the same. The original renderer is unchanged.

* **One cloud render for both eyes.** Clouds are far away compared with the distance between your eyes, so they are raymarched once per frame from the head. The view is built to cover both eyes' frusta, plus `fltFovMargin` (8%) so a head turn never reaches the edge of the image. This costs about half as much as rendering each eye separately, and both eyes see identical noise (per-eye noise reads as shimmer in a headset).
* **Per-eye composite.** `web_cloud_composite_vr.gdshader` runs for each eye (multiview). It finds each pixel's spot in the shared cloud image by world direction, and tests against that eye's own scene depth.
* **Pixel density** follows the headset's render target, times `fltResolutionScale`.
* **`bolStandalonePreset`** sets LOW quality and a 0.3 scale for Quest-class headsets. On PC VR, consider 0.5 instead of the 0.75 default: the shared view is wider than one eye.
* With no XR running it renders for the camera's flat view, so XR scenes can be tried on a monitor.

**Demo:** `demo/web_cloud_vr_demo.tscn`. In a headset, the left stick flies where you look, the right stick snap-turns, and the right trigger goes fast. Without a headset it runs flat (click to look, WASD/QE, Shift).

**Project settings on this branch:** `xr/openxr/enabled`, `xr/shaders/enabled` (multiview), and `xr/openxr/startup_alert = false`. Without a headset runtime installed, Godot logs one harmless OpenXR error at startup.

**Tested here:** the flat fallback (renders like the main demo) and the shared-view maths, using synthetic Quest-style and canted Index-style eye layouts: every pixel of both eyes lands inside the shared image with margin. **Not yet tested in a headset.** Things to check first:
* Clouds sit still and line up in both eyes when you turn your head quickly.
* The depth ladder fades the same in both eyes. Under Compatibility with multiview, check that the depth texture works; if it doesn't, try the Mobile renderer.
* Frame time stays within budget (11 ms at 90 Hz). On standalone, start with `bolStandalonePreset`.

**Not included yet:** the distant-cloud panorama for standalone headsets, and WebXR session start-up for VR in the browser. The renderer works with any XR interface, but the demo only starts OpenXR.

## Web notes

* Export with the **nothreads** web template (the default); `export_presets.cfg` is included. The web build is about 34 MB, of which the Godot engine is 32 MB and the clouds 1.7 MB.
* Half-float viewports need `EXT_color_buffer_half_float` / `EXT_color_buffer_float`, which practically every desktop browser has. If you need to support devices without it, set `bolHdrStorage = false`. Colour is then stored scaled into 8 bits, with some banding.
* For phones, start at quality LOW and scale 0.35.

## Known limits / next steps

* **One 20 km tile repeated.** Fine for a prototype; the 3x3 streamed cells from your other cloud projects would remove the repetition (bake one shape volume per cell and pick the texture per ray segment, or atlas them).
* **Depth is per low-res pixel.** At mesh silhouettes the 4-tap composite keeps halos small but not zero. The default scale is now 0.75 for tighter edges; 0.5 is about 2.2x cheaper if you need the speed.
* **Your PaintedClouds points** can feed this baker directly: `_scatter_and_splat` only needs a list of spheres (centre, radius, base height).

## Files

* `web_clouds/WebCloudRenderer.gd`: viewports, the frame-to-frame swap, uniforms, lighting, queries
* `web_clouds/WebCloudBaker.gd`: scatter, splat, exact periodic distance transform, detail noise (yields between frames)
* `web_clouds/WebCloudData.gd`: baked resource, texture building, CPU sampling
* `web_clouds/shaders/web_cloud_march.gdshader`: raymarch pass (canvas_item)
* `web_clouds/shaders/web_cloud_composite.gdshader`: depth-aware composite (spatial)
* `web_clouds/WebCloudVRRenderer.gd`: VR renderer (shared head view for both eyes)
* `web_clouds/shaders/web_cloud_composite_vr.gdshader`: per-eye composite that looks up the shared cloud image by direction
* `demo/`: demo scene, fly camera, HUD, capture mode; `web_cloud_vr_demo.tscn` + `WebCloudVRDemo.gd` for VR
* `tools/bake_clouds.gd`: offline bake
