# MaskHint Pilot (.lrplugin)

M2 probe for Lightroom Classic 16.0. Verifies whether an object mask's hint point
can be rewritten through the SDK so that LR recomputes the mask while every
slider stays untouched.

## Install

1. In Lightroom: File > Plug-in Manager. Remove the old entry that points at
   `lr-mask-pilot` (no extension) - it can never load.
2. Click Add and select the folder `lr-mask-pilot.lrplugin`
   (the name MUST end with `.lrplugin`).
3. Status should read "installed and running".
4. Menu: Library > Plug-in Extras > "1 Read Masks" / "2 Write Hint".

## Why the first build failed

| Symptom | Cause | Fix |
| --- | --- | --- |
| "choose a folder whose name ends with .lrplugin" | LR identifies plug-ins by folder extension | renamed to `lr-mask-pilot.lrplugin` |
| "error loading this plug-in" | menu files executed `postAsyncTaskWithContext` at load time; LR requires each menu file to RETURN a function | all menu files now `return function(context) ... end` |
| possible encoding risk | non-ASCII titles in Info.lua | titles are ASCII now |

Also: `LrSdkVersion = 15.6`, `LrSdkMinimumVersion = 13.3` (updateAISettings landed in 13.3).

## Usage

- "1 Read Masks" - read-only. Dumps the active photo's mask groups to `out/masks_*.lua`.
  Compare with what is already in the catalog: `What = "Mask/Image"`, `MaskSubType = 0`,
  `ReferencePoint`, `Origin`, `Gesture`, digests, `MaskSyncID`.
- "2 Write Hint" - writes. Active photo = reference frame; other selected photos get
  their object-mask hint point replaced by the coordinates in `hints.txt`.
  Only `What = "Mask/Image"` and `MaskSubType = 0` entries are touched; Gesture/Origin/digests
  are cleared so LR recomputes; then `updateAISettings` is called.

## hints.txt

```
# per line: filename x y     (0..1 normalized, same space as ReferencePoint)
测试_DSC6654.dng 0.5000 0.5000
offset 0.02 0.01
```

Relative path coordinates are normalized to the *cropped* frame, matching ReferencePoint.
