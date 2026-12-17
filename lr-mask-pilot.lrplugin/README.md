# MaskHint Pilot (.lrplugin) — 连拍蒙版同步

Lightroom Classic 16.0 插件。选中一组连拍照片（主选 = 参考帧），点一次菜单
**图库 → 增效工具额外信息 → 蒙版同步**，完成：

1. 导出选中帧（1600px JPEG）到 `%TEMP%\lrmask_frames`，同时读出参考帧的种子点；
2. 用 SAM 2.1 追踪每帧每个主体，写出掩膜 PNG 与 `paint.txt`；
3. 写回目标照片：
   - **画笔模式**（有掩膜时）：把目标蒙版里的对象组件换成一个 `Mask/Aggregate`
     （其中每笔是一个 `Mask/Paint`，带 Radius/Flow/CenterWeight/Dabs），
     LR 按几何原样渲染，不再重算 AI 识别；
   - **对象模式**（无掩膜时回退）：只改对象组件的 `ReferencePoint` 与笔迹位移。

参考帧不动；correction 级的局部参数（曝光等）不动。

## 安装

1. File > Plug-in Manager，添加 `lr-mask-pilot.lrplugin`（名字必须以 `.lrplugin` 结尾）。
2. 菜单出现在 图库 → 增效工具额外信息 → 蒙版同步。
3. 只改了 `core.lua` / `OneClick.lua` 时不用重启 Lightroom（点击时重新 dofile）；
   改了 `Info.lua` 需要重新加载插件。

## 文件

| 文件 | 作用 |
| --- | --- |
| `core.lua` | 共用实现：导出帧、读参考点、写对象模式、写画笔模式 |
| `OneClick.lua` | 唯一菜单：一键执行 |
| `Info.lua` | 插件元数据与菜单定义 |
| `ExportFrames.lua` / `WriteHint.lua` / `UpdateAI.lua` / `ReadMasks.lua` / `SelfTest.lua` | 备用工具（已无菜单入口） |
| `hints.txt` | 对象模式坐标：`<文件名>#<k> x y` |
| `paint.txt` | 画笔模式笔迹：`<文件名>#<k> strokes=<n>`，然后 `r <半径>` / `d x y` |

## 数据约定

- 主体编号 k 按参考帧的每个 `Mask/Image`（subtype 0）组件编号；参考帧只有画笔组时按 Aggregate 编号
- 参考帧若只有画笔蒙版，取笔迹质心作 SAM 种子
- Lightroom 的 `Radius` 单位是画面宽度；`CenterWeight` 是硬度（0 软 1 硬，默认 0.9）

详见 `HANDOFF.md` 的「画笔模式」一节。
