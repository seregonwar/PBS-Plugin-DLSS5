# DLSS 5 runtime companion for PBS Studio

A public **PBS-SDK schema v5** plugin for [PBS Studio](https://github.com/seregonwar/PBS-Studio).
It is a script plugin: the Lua program travels inside the manifest, and PBS
Studio runs it in its sandbox with only the permissions you approve.

The plugin is a **runtime companion and control panel** for the NVIDIA DLSS 5
*Neural Rendering* package — the `nvngx_dlssnr.dll` build shipped as
`nvngx_dlssnr_compat-fp16-310.9.16-cuda13.4.3`:

- verifies the DLL the operator selects: existence, regular-file status, size,
  SHA-256 and the version encoded in its file name;
- remembers the preferred style, intensity, local tone, local structure and
  skin values in the plugin's own 8 KiB settings store;
- shows live stream facts (resolution, decoder, graphics device, native
  enhancement time) next to the package status;
- on PBS Studio builds with the **`api.enhancement`** host hook, turns the
  native DLSS 5 pass on or off and applies the stored style, intensity, local
  tone, local structure and skin values to it;
- warns when no console is connected, offers the streaming settings shortcut and
  clears its stored checks on request.

## How the native pass works

PBS Studio 0.7 and newer expose `pbs.enhancement.dlss5(...)` to reviewed script
plugins. The host applies the request to its own DLSS 5 pass, directly on the
Direct3D 11 renderer or through an experimental Direct3D 11 interop bridge on
Vulkan. A small, signed helper (`pbs_dlss5_host.dll`, built from
`client/native/dlss5_host`) owns the NGX session and the D3D11/D3D12 interop;
the plugin never loads, maps or executes a library.

The plugin verifies the runtime path and sends it with the apply request; it
asks you to verify again when the path changes. PBS Studio accepts only an
absolute regular file named `nvngx_dlssnr.dll`; it still owns the NGX session
and never loads an arbitrary library supplied by a plugin. The Image quality
page only tunes the pass.

Requirements:

- Windows and an NVIDIA RTX card, with either the **Direct3D 11** renderer or
  the experimental Vulkan interop bridge;
- a driver with NGX Core installed;
- the `nvngx_dlssnr.dll` runtime supplied by the operator. PBS Studio does not
  download or redistribute it.

DLSS 5 Neural Rendering is a same-resolution pass; PBS Studio's normal spatial
upscaler still runs afterwards when the window is larger than the stream.

## Limits

DLSS 5 Neural Rendering was trained inside a game engine. It expects motion
vectors, depth and camera jitter, which tell it what moved, where geometry is
and which detail is missing. A compressed H.264/HEVC stream carries none of
that, so the model can invent detail over compression blocks, alter text and
HUDs, and leave trails or ghosting when the scene moves. These artefacts are
not caused by PBS Studio's upscaler and cannot be fixed in PBS Studio code: the
input the model expects is not in the video.

Frame generation normally uses Vulkan while DLSS 5 used Direct3D 11. PBS Studio
can now run DLSS 5 through an experimental Direct3D 11 interop bridge on the
Vulkan renderer, so 2x/3x/4x frame generation can stay on. The bridge copies
each picture between the two APIs and synchronizes them on the CPU, which adds
latency; if it cannot start, PBS Studio falls back to plain Vulkan. Artefacts
from the missing motion/depth data remain, and frame generation can amplify
them.

## Install

1. Build the manifest (or use the committed `dist/plugin.json`):

   ```sh
   python tools/build.py
   ```

2. In PBS Studio open **Home → Plugins → Add a plugin**, choose
   `dist/plugin.json`, review the permissions and approve it.
3. Grant all six requested permissions, then open the **DLSS 5 runtime** panel.
4. Paste the absolute path of your `nvngx_dlssnr.dll` and press
   **Verify DLSS package**.
5. Press **Apply to PBS Studio**. The plugin sends the verified path to the
   host; the Image quality page only controls the look of the pass.

### Permissions

| Permission | Why |
| --- | --- |
| `runtime.script` | Runs this plugin's Lua source in PBS Studio's sandbox. |
| `api.host` | Reads stream metrics and opens approved settings pages. |
| `api.store` | Saves the path, mode and last verification result. |
| `api.ui` | Builds this plugin's panel and shows its short messages. |
| `api.file` | Probes the single DLL path you type: size and SHA-256 only. |
| `api.enhancement` | Turns PBS Studio's native DLSS 5 pass on/off, tunes its closed parameter set and supplies the verified runtime path. |

Revoke any permission to stop that capability immediately; turning the plugin
off stops its VM. The enhancement permission can name only the verified
`nvngx_dlssnr.dll`; it cannot load or replace arbitrary DLLs.

## Quickstart (Italiano)

1. `python tools/build.py` genera `dist/plugin.json`.
2. In PBS Studio: **Home → Plugins → Aggiungi un plugin**, seleziona
   `dist/plugin.json`, controlla i permessi e approva.
3. Concedi i sei permessi, apri il pannello **DLSS 5 runtime**, incolla il
   percorso assoluto di `nvngx_dlssnr.dll` e premi **Verify DLSS package**.
4. Premi **Apply to PBS Studio**: il plugin invia al host il percorso verificato.
   La pagina Image quality serve solo a regolare l'aspetto del pass.
5. Il plugin configura il pass nativo; non carica la DLL da solo. Servono una
   GPU NVIDIA RTX e il renderer Direct3D 11 oppure il bridge Vulkan sperimentale.
6. DLSS 5 è sperimentale sul video: senza motion vector e depth può alterare
   testo/HUD e lasciare scie sul movimento. Sul renderer Vulkan passa da un
   bridge Direct3D 11 sperimentale, quindi la frame generation può restare
   attiva; il bridge aggiunge copie GPU e latenza.

## Development

```sh
python tools/build.py
python -m pip install jsonschema
# validate against the published v5 schema
git clone --depth 1 https://github.com/seregonwar/PBS-SDK /tmp/PBS-SDK
python /tmp/PBS-SDK/scripts/validate.py dist/plugin.json
```

The host runtime is covered by PBS Studio's `pbs_plugin_script` suite
(sandbox escapes, instruction and memory limits, permission denial, storage
caps, widget budgets, click delivery, file probing and the DLSS 5 host API).

## Layout

```
manifest.base.json     metadata, permissions, schema/API versions
src/plugin.lua         the plugin program (reviewed source of truth)
tools/build.py         embeds the source and writes dist/plugin.json
dist/plugin.json       installable artifact imported by PBS Studio
```

## License

MIT. NVIDIA, DLSS and nvngx_dlssnr are trademarks of NVIDIA Corporation; this
project is not affiliated with or endorsed by NVIDIA.
