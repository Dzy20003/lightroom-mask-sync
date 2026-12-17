# MaskHint Pilot (.lrplugin) — 连拍蒙版同步

Lightroom Classic 16.0 插件。选中一组连拍照片（主选 = 参考帧），从
**图库 → 增效工具额外信息** 选一个菜单：

- **蒙版同步**：一次点击完成全部工作。参考帧只有 1 个对象主体时走原来的单主体流程；
  有多个对象主体时自动照抄参考帧的分组（多对象在一个蒙版或分属多个蒙版）。
- **多对象同步（同一蒙版）**：把参考帧的全部对象识别主体写进**同一个蒙版**（一个 correction，内含多个 Mask/Image）。
- **多对象同步（多蒙版）**：每个对象识别主体**各自一个蒙版**（每个对象一个 correction）。

流程：

1. 导出选中帧（1600px JPEG）到 `%TEMP%\lrmask_frames`，同时读出参考帧的种子点；
2. 用 SAM 2.1 追踪每帧每个主体，写出掩膜 PNG 与 `paint.txt`；
3. 写回照片。多对象菜单与多主体「蒙版同步」用 `writeObjectSync`，只读取参考帧的**对象识别蒙版**
   （`Mask/Image`，MaskSubType 0）；目标照片上其它类型的蒙版（渐变、画笔等）原样保留、不搬运。
   单主体「蒙版同步」仍走原来的对象种子 / 画笔 / 对象提示流程（**对象种子模式优先**，有掩膜时）：
   - **对象种子模式**：把目标蒙版里对象组件的 `Mask/Image` 保留为对象识别类型（MaskSubType 0），
     但把它的种子 `Gesture` 笔迹换成 SAM 选区形状（`Dabs`），清掉 digest，让 LR 用这个选区
     重算对象蒙版。每张（含参考帧）各自使用自己的 SAM 掩膜；参考帧只有画笔组时会合成对象组件。
   - **画笔模式**（对象种子写入失败时回退）：把对象组件换成 `Mask/Aggregate` + 每笔
     `Mask/Paint`，LR 按几何原样渲染，不再重算 AI。
   - **对象模式**（无掩膜时回退）：只改对象组件的 `ReferencePoint` 与笔迹位移。

correction 级的局部参数（曝光等）不动。

## 裁切与进度条

- Lightroom 的蒙版坐标是**原图（未裁切）归一化**，而导出帧是裁切后的画面。插件在导出参考点、
  写回 hints / paint 时按每张照片自己的裁切几何（CropLeft/Top/Right/Bottom/CropAngle，含旋转）
  做双向换算；未裁切的照片恒等不变。
- 运行期间 Lightroom 左上角显示进度条：一开始一小段，`updateAISettings` 之前到 3/4，
  更新完成后填满并消失；不显示任何数量。

## 安装

1. File > Plug-in Manager，添加 `lr-mask-pilot.lrplugin`（名字必须以 `.lrplugin` 结尾）。
2. 菜单出现在 图库 → 增效工具额外信息 → 蒙版同步。
3. 只改了 `core.lua` / `OneClick.lua` 时不用重启 Lightroom（点击时重新 dofile）；
   改了 `Info.lua` 需要重新加载插件。

## 文件

| 文件 | 作用 |
| --- | --- |
| `core.lua` | 共用实现：导出帧、读参考点、写对象模式、写画笔模式 |
| `OneClick.lua` | 一键执行（入口脚本） |
| `MenuMultiOne.lua` | 菜单「多对象同步（同一蒙版）」→ 设 `_G.LRMASK_SYNC_MODE='one_mask'` 后载入 OneClick |
| `MenuMultiEach.lua` | 菜单「多对象同步（多蒙版）」→ 设 `_G.LRMASK_SYNC_MODE='multi_mask'` 后载入 OneClick |
| `Info.lua` | 插件元数据与菜单定义 |
| `ExportFrames.lua` / `WriteHint.lua` / `UpdateAI.lua` / `ReadMasks.lua` / `SelfTest.lua` | 备用工具（已无菜单入口） |
| `hints.txt` | 对象模式坐标：`<文件名>#<k> x y` |
| `paint.txt` | 画笔模式笔迹：`<文件名>#<k> strokes=<n>`，然后 `r <半径>` / `d x y` |

## 数据约定

- 主体编号 k 按参考帧的每个 `Mask/Image`（subtype 0）组件编号；参考帧只有画笔组时按 Aggregate 编号
- 对象种子模式：蒙版仍是 `Mask/Image` 对象组件，`Gesture`（`Mask/Paint` 的 `Dabs`）就是 SAM 选区，`ReferencePoint` 取选区第一个笔点
- 对象组件里的 `Gesture` 是 LR 自己的识别种子（手绘涂抹形状），不是成品蒙版；替换它即可用 SAM 选区驱动对象识别
- 参考帧若只有画笔蒙版，取笔迹质心作 SAM 种子
- Lightroom 的 `Radius` 单位是画面宽度；`CenterWeight` 是硬度（0 软 1 硬，默认 0.9）
- 多对象同步三种写法的 correction 归属：`auto` 按参考帧每个含对象组件的 correction 一组；
  `one_mask` 全部对象合并进一个 correction（使用第一个对象 correction 的参数）；
  `multi_mask` 每个对象一个 correction（复制其来源 correction 的参数，CorrectionID/CorrectionSyncID 重新生成，名称接着目标已有蒙版号排）
- 多对象同步时目标照片自己的非对象蒙版（如 6653/6655/6656 的径向渐变）保持原样不动

详见 `HANDOFF.md` 的「画笔模式」「多对象同步」「裁切坐标换算 + 进度条」各节。