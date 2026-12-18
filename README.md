# Maison Botanique: Noël Under Glass

An immersive spatial experience for Apple Vision Pro. Step into a lit glass conservatory on a snowy Christmas night, change the lights and the snowfall, and decorate the tree by picking up ornaments and gifts with your hands.

<img src="Exhibition/demo.gif" alt="Walking into the conservatory" width="100%">

- **Role**: Individual project · Advisor: Judy Minji Lee, Tech Mentor. Concept, spatial and interaction design, 3D asset pipeline (Blender, Tripo), and visionOS development, using Claude Code as an AI coding collaborator
- **Timeline**: Nov–Dec 2026
- **Platform**: Apple Vision Pro (visionOS 27)
- **Tech**: SwiftUI · RealityKit · ARKit, Blender, Python, Tripo AI, Claude Code (AI coding collaborator)
- **Languages**: English and Korean (String Catalog, follows the device language)
- **Code**: about 6,900 lines of Swift
- **Status**: Exhibited in December 2026. Not yet on the App Store; a release is planned.

![Maison Botanique](Exhibition/thumbnail.png)

## Demo

A 44-second walkthrough: entering the conservatory, picking an ornament for the tree, dimming the lights, changing the snowfall, and visitors trying it at the exhibition.

https://github.com/user-attachments/assets/e82e1b38-7ce7-415e-bcdd-26524f0bc4bc

Full 54-second demo on Vimeo: https://vimeo.com/daychae/maisonbotanique

## Exhibition

Shown at the **Spatial Computing & IoT Exhibition** — Thursday, December 3, 2026, 14:30–16:30, Apple Developer Academy @ POSTECH (NURI-LAB). Visitors put on Apple Vision Pro, walked into the conservatory and decorated the tree themselves.

**Shown.** Spatial Computing & IoT Exhibition, Apple Developer Academy @ POSTECH (NURI-LAB), Dec 3, 2026. I ran one-visitor demos for the full two-hour session, and more people walked in than had booked.

**Observations.** I watched each visitor. People decorated the tree the way they would a real one, and they enjoyed it. Visitors told me that hanging the ornaments by hand, and changing the lights and the snow themselves, felt convincingly real.

> "The coolest piece in the exhibition."
> — A visitor, Spatial Computing & IoT Exhibition, Dec 3, 2026 (translated from Korean)

- Exhibition website: https://spatial-iot-exhibition.vercel.app/
- Poster, venue photos and exhibition notes: [Exhibition/README.md](Exhibition/README.md)

<p>
<img src="Exhibition/photos/visitor-putting-on-headset.jpg" alt="A visitor putting on Apple Vision Pro while I guide the demo" width="49%">
<img src="Exhibition/photos/visitor-in-garden.jpg" alt="A visitor reaching into the conservatory in Apple Vision Pro, with the live view on a monitor" width="49%">
</p>
<p>
<img src="Exhibition/photos/certificate.jpg" alt="Receiving the certificate of participation at the Spatial Computing Exhibition 2026" width="66%">
</p>

## Features

| Feature | Description |
|---|---|
| Immersive glass conservatory | Walk around a life-size conservatory with an iron-and-glass dome, a fountain, flower beds and a Christmas tree |
| Decorate by hand | Pinch to pick up ornaments and gifts and move them. Ornaments released near the tree hang on the closest branch; gifts and lanterns settle on the floor beneath it |
| Lighting control | Adjust string lights, tree lights, candles, path lights, lamp posts and moonlight as separate groups. Bulbs flicker softly like incandescent lights |
| Snow | Falls only outside the glass. Change its character from slow, gentle flakes to a swirling flurry |
| Real moon phase | The moon's phase is calculated from today's date — crescent, half or full — and the moonlight gets brighter as the moon fills |
| Move without walking | A "To tree" button brings the visitor to the tree, and "To entrance" returns them. Walking in a headset is a burden for first-time users, and walking safely needs a wide, empty, flat floor, which the exhibition space could not provide. User testing showed that moving quickly through the conservatory could crash the app, because it was running close to the headset's memory limit. (see below) |
| Christmas countdown | Shows the days left until Christmas using time from `time.apple.com`, falling back to the device clock when offline |
| Follow-along HUD | Floats to the front-right of the user so it is easy to reach with the right hand, and glides back into place when the user walks or turns. A grab handle under the panel lets users move it anywhere, and it then follows from that spot |
| Spatial audio | The sound of the fountain comes from the fountain itself; music-box carols loop seamlessly |

## Problems solved along the way

### From Blender to Tripo: raising asset quality
I first built the whole scene — conservatory, beds, flowers and decorations — by hand in Blender. The spatial layout worked, but up close in Vision Pro the plants and decorations lacked detail. To raise the quality, I generated high-fidelity models with Tripo, an AI 3D generation tool.

Instead of rebuilding the scene from scratch, I kept the Blender scene as the skeleton:
- Tripo models were cleaned up in Blender, scaled and oriented, then converted to USDZ.
- At launch, the app reads the position and size of each original model and swaps a Tripo model into its place (`AssetSwap.swift`). Which model replaces which is defined in `AssetSwap.json`, so models can be swapped one at a time without changing code.
- This kept the layout exactly as designed in Blender while the model quality improved step by step.

Swapping in heavier models increased memory use, which led to the next problem.

### Reducing memory (app crashes)
The app crashed when choosing decorations, and in user testing it also closed when testers moved quickly through the conservatory. For the exhibition version I designed the experience to be enjoyed from one spot (the "To tree" button) and reduced memory in stages:
- Removed 156 original objects (about 900k faces) in the conservatory model that had become invisible after being replaced by Tripo models, at the USD level (25 MB → 1.6 MB) — `Tools/strip_usda.py`
- Removed 47 unused objects from the Christmas decoration set
- Stopped loading the original flower models; replacements are scaled to pre-measured sizes instead
- Lowered floor and sky texture resolution, and streamed audio instead of loading it fully into memory
- Removed unused files from the app bundle

The simulator measurement (RSS) dropped from about 448 MB to 300 MB, and the app size from 168 MB to 64 MB. The app's actual memory use (`footprint`) is now about 140 MB.

### A seamlessly looping carol track
`Tools/make_carols.py` synthesizes four public-domain carols (Silent Night, Jingle Bells, Deck the Halls, We Wish You a Merry Christmas) as a music box. To hide the loop point, the reverb tail of the last song is not cut off but wrapped around to the start of the file, so the end flows naturally into the beginning (2:49).

### The moon behind translucent glass
Drawn as a translucent quad, the moon disappeared behind the glass dome because of transparency draw order. I fixed it with an opaque material cut out in the shape of the moon (alpha cutout).

### Realism over fantasy
The guiding rule was to use only light sources that could plausibly exist — incandescent bulbs, candles, moonlight and lamp posts — with no fantasy effects.

## Code structure

| File | Role |
|---|---|
| `MaisonBotanique/StudioLily.swift` | Builds the conservatory scene: model loading, sky, sunlight and reflection environment, fountain |
| `MaisonBotanique/AssetSwap.swift` | Swaps original models for high-fidelity ones, floor materials (configured by `AssetSwap.json`) |
| `MaisonBotanique/Christmas.swift` | Christmas scene, lighting controls, snow, decoration placement, HUD, time sync, audio |
| `MaisonBotanique/Moon.swift` | Moon phase calculation and rendering |
| `MaisonBotanique/Items.swift` | Pickable decoration items |
| `MaisonBotanique/ImmersiveView.swift` | Immersive space entry point |
| `Tools/make_carols.py` | Carol synthesis script |
| `Tools/strip_usda.py` | Removes invisible objects from USD files to make models lighter |

## Building it yourself

This repository contains **code only**. 3D models (`.usdz`), environment maps (`.exr`) and audio (`.wav`, `.m4a`) are not included for licensing and size reasons, so a build from this repository will show an empty scene.

- The required model file names can be found in `MaisonBotanique/AssetSwap.json` and in the names loaded by each Swift file.
- The carols can be regenerated with `python3 Tools/make_carols.py` (requires numpy).
- The 3D models were generated with a paid Tripo AI plan and refined in Blender.

Open `Maison Botanique.xcodeproj` in Xcode and run the `MaisonBotanique` scheme on a visionOS device or simulator.

## License

The code is published for portfolio viewing. Assets such as 3D models, textures and audio are not included and may not be redistributed.
