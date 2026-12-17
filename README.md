# Lightroom Mask Sync

Lightroom Classic 插件：用本地 SAM 2.1 追踪连拍照片的对象，把参考帧的对象蒙版同步到整组每张照片。

**中文** | [English](#english)

- [⬇ 下载中文版插件 v0.9.0](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-zh.zip)
- [⬇ Download English version v0.9.0](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-en.zip)

---

## 中文介绍

### 这是什么

Lightroom Classic 为一组连拍照片同步对象识别时，重新识别经常落到错误的位置（比如只圈到鸟肚子），甚至不识别，只能逐张手动圈画。事实是 LR 把一张「对象识别」蒙版同步给连拍的其他照片时，复制的是一串**提示指令**（参考点 / 手势），而不是已经算好的蒙版，所以主体在画面中移动后，会产生蒙版的偏移。

**Lightroom Mask Sync** 在本地用 [SAM 2.1](https://github.com/facebookresearch/sam2) 对每帧重新定位对象，把正确的提示写回每张照片的蒙版，然后让 Lightroom 自己重算。经实测大量鸟类连拍照片（对象为 1-3 个不等），除了少数 LR 自身对象识别不佳的照片外，表现良好。

### 下载

| 版本 | 下载 |
| --- | --- |
| 中文版（中文界面） | [lrmask-0.9.0-zh.zip](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-zh.zip) |
| English version (English UI) | [lrmask-0.9.0-en.zip](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-en.zip) |

两个包功能完全相同，只是界面语言不同。压缩包里是插件本体、Python 追踪工具、安装说明（README）与 LICENSE。

### 功能

- **一键完成**：选中整组（主选 = 参考帧），点一次菜单：导出帧 → SAM 2.1 追踪 → 写回蒙版 → 触发 Lightroom AI 重算。左上角有进度条。
- **三个菜单**（图库 → 增效工具额外信息）：
  - **蒙版同步** —— 自动识别对象数量，多主体时照抄参考帧的蒙版结构；
  - **多对象同步（同一蒙版）** —— 全部对象放进同一个蒙版；
  - **多对象同步（多蒙版）** —— 每个对象各自一个蒙版。
- **对象识别蒙版优先**：把 SAM 选区写进对象组件的 `Gesture` 作为种子，LR 重算后仍是原生对象蒙版，可继续编辑。
- **画笔蒙版回退**：对象种子写入失败时回退为画笔笔迹。
- **裁切感知**：按每张照片自己的裁切几何（含旋转）换算坐标；未裁切照片行为不变。
- **不动其它蒙版**：只处理对象识别蒙版，局部参数（曝光等）不变。
- **多主体**：同一蒙版内的多个对象、或每个对象独立蒙版，均可逐帧追踪写回。

### 要求

- Windows 10/11 x64
- Lightroom Classic 13.3+（在 16.0 上测试）
- Python 3.10+（64 位），PyTorch，SAM 2.1
- 可选 NVIDIA GPU（CUDA，约 0.3 秒/帧）；CPU 也可用（约 5 秒/帧）

### 安装（简版）

详细步骤见压缩包里的 README。

1. 解压到任意位置（例如 `C:\LightroomMaskSync`）。
2. 把 `lr-mask-tools` 放到 `C:\lrmask`（或 `mklink /J C:\lrmask "…\lr-mask-tools"`）。
3. 在 `C:\lrmask` 建虚拟环境并安装 `torch`、`sam2`、`opencv-python-headless`、`pillow`、`numpy`、`hydra-core`、`iopath`、`rawpy`。
4. 下载 SAM 2.1 base_plus 权重到 `C:\lrmask\ckpt\sam2.1_hiera_base_plus.pt`。
5. Lightroom → 文件 → 增效工具管理器 → 添加 `lr-mask-pilot.lrplugin` → 重启 Lightroom。

### 使用

1. 在参考照片上建一个「对象识别」蒙版（可包含多个对象）。
2. 回到图库选中整组，确保参考帧是主选（最近点击/最后选中的那张）。
3. 图库 → 增效工具额外信息 → 选 **蒙版同步**（或两个多对象模式）。
4. 进度条走完后，到「修改照片」里查看各张照片的蒙版。

### 工作原理

1. 导出选中帧（裁切后画面）并读出参考帧对象蒙版的参考点；
2. SAM 2.1 逐帧追踪每个主体，得到掩膜与参考点；
3. 把每帧的 SAM 选区 / 参考点写回该照片对象蒙版组件（`Mask/Image` 的 `Gesture` + `ReferencePoint`），清掉 digest；
4. `catalog:updateAISettings()` 让 Lightroom 重算。只改对象识别蒙版，其它类型的蒙版和局部参数不动。

### 注意事项

- 对象几乎占满画面时，LR 自带的「主题」识别更快更准；推荐「主题」识别效果不佳时再使用插件。
- 照片组的画幅比例应保持一致（待进一步测试）。
- 对象大于等于三个或主体有重叠的照片组推荐以插件功能为辅助，通常需要手动修正，
- 少数照片 LR 的对象识别仍有偏差（可能是 LR 自身的识别模型缺陷）。
- 目前仅支持 Windows。

### 仓库内容

- `lr-mask-pilot.lrplugin/` —— Lightroom 插件（Lua 源码）
- `lr-mask-tools/` —— Python 追踪工具（SAM 2.1）
- `README.md` / `LICENSE`

---

## English

### What it is

When Lightroom Classic syncs an "object" mask across a burst, the recognition often lands in the wrong place (for example it picks up only the bird's belly) or fails to recognise anything, so you end up drawing every photo by hand. The reason is that when LR syncs an "object" mask to the other burst photos, it copies a **hint** (a reference point / gesture) rather than the computed mask, so once the subject moves in the frame the mask becomes offset.

**Lightroom Mask Sync** relocates the object per frame locally with [SAM 2.1](https://github.com/facebookresearch/sam2), writes the correct hint back into each photo's mask, and lets Lightroom recompute. Tested on a large number of bird burst photos (1-3 objects per frame); it performs well apart from a few photos where Lightroom's own object recognition is weak.

### Download

| Version | Download |
| --- | --- |
| 中文版（中文界面） | [lrmask-0.9.0-zh.zip](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-zh.zip) |
| English version (English UI) | [lrmask-0.9.0-en.zip](https://github.com/Dzy20003/lightroom-mask-sync/releases/latest/download/lrmask-0.9.0-en.zip) |

Both packages are functionally identical; only the UI language differs. Each zip contains the plug-in, the Python tracker, installation instructions and the LICENSE.

### Features

- **One click**: select the whole group (primary = reference frame), click once: export frames -> SAM 2.1 tracking -> write masks -> trigger Lightroom AI recompute. A progress bar appears top-left in Lightroom.
- **Three menu entries** (Library -> Plug-in Extras):
  - **Mask Sync** — detects the object count automatically; with multiple subjects it copies the reference frame's mask structure
  - **Multi-Object Sync (One Mask)** — all objects in one mask
  - **Multi-Object Sync (Per-Object Masks)** — one mask per object
- **Object masks first**: the SAM selection goes into the component's `Gesture` seed; Lightroom's recomputed mask is still a native object mask you can edit
- **Brush fallback**: falls back to brush strokes if the object seed cannot be applied
- **Crop aware**: coordinates are converted with each photo's own crop geometry (including rotation); uncropped photos behave as before
- **Leaves other masks alone**: only object-recognition masks are touched; local settings (exposure etc.) stay unchanged
- **Multi-subject**: several objects in one mask, or one object per mask, are both supported

### Requirements

- Windows 10/11 x64
- Lightroom Classic 13.3+ (tested on 16.0)
- Python 3.10+ (64-bit), PyTorch, SAM 2.1
- Optional NVIDIA GPU (CUDA, ~0.3 s/frame); CPU also works (~5 s/frame)

### Installation (short)

See the README inside the zip for the full steps.

1. Extract anywhere (e.g. `C:\LightroomMaskSync`).
2. Put `lr-mask-tools` at `C:\lrmask`, or `mklink /J C:\lrmask "…\lr-mask-tools"`.
3. Create a venv in `C:\lrmask` and install `torch`, `sam2`, `opencv-python-headless`, `pillow`, `numpy`, `hydra-core`, `iopath`, `rawpy`.
4. Download the SAM 2.1 base_plus checkpoint to `C:\lrmask\ckpt\sam2.1_hiera_base_plus.pt`.
5. Lightroom -> File -> Plug-in Manager -> Add `lr-mask-pilot.lrplugin` -> restart Lightroom.

### Usage

1. On the reference photo, create an "object" mask (it may contain multiple objects).
2. Back in Library, select the whole group; make sure the reference frame is the primary selection (the last/primary-clicked photo).
3. Library -> Plug-in Extras -> **Mask Sync** (or one of the two multi-object commands).
4. After the progress bar finishes, check the mask on each photo in Develop.

### How it works

1. Exports the selected frames (cropped view) and reads the reference photo's object-mask reference point;
2. SAM 2.1 tracks each subject frame by frame, producing a mask and reference point per subject;
3. Writes each frame's SAM selection / reference point into that photo's object-mask component (`Mask/Image` Gesture + ReferencePoint) and clears digests;
4. `catalog:updateAISettings()` lets Lightroom recompute. Only object-recognition masks are changed; other mask types and local settings are untouched.

### Notes

- When the object fills almost the whole frame, Lightroom's own "Subject" mask is faster and more accurate; use the plug-in when "Subject" does not work well.
- The photos in a group should keep the same aspect ratio (needs further testing).
- For groups with three or more objects, or with overlapping subjects, treat the plug-in as an assistant - manual fixes are usually needed.
- On a few photos Lightroom's object recognition is still off (probably a limitation of Lightroom's own recognition model).
- Windows only for now.

### Repository layout

- `lr-mask-pilot.lrplugin/` — Lightroom plug-in (Lua source)
- `lr-mask-tools/` — Python tracker (SAM 2.1)
- `README.md` / `LICENSE`

---

## License

MIT — see [LICENSE](LICENSE).
