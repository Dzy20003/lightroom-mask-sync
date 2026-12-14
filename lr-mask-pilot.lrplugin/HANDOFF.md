# 连拍蒙版提示 · 交接记录

2026-12-13 完成，实测于 Lightroom Classic 16.0（ProcessVersion 15.4）。

## 一句话结论

Lightroom 的"对象"蒙版本质是**一条提示 + 本地重算**，不是一张算好的蒙版。
所以不必让 AI 画蒙版，只要**算出每帧的提示点**，写回蒙版记录，LR 就会在正确位置重算，
而局部参数（曝光等）一个都不会动。

## 实测通过的两个场景

| 批次 | 主体 | 结果 |
| --- | --- | --- |
| 测试_DSC6653/6654/6655 | 枝叶间的飞鸟（复杂） | 6653 正确，6655 失败 |
| 测试DSC_0395/0409/0415 | 电线上站立的鸟（干净） | 两张全部正确 |

判定方式：把蒙版曝光大幅提高，一眼看出选区是否正确。

## 2026-12-13 深夜改动（待实机验证）

- **合并成一键**：新增菜单 `0 One-Click: track + write + update`，把导出帧、SAM 追踪、
  写提示、AI 重算串成一次点击。实现抽到 `core.lua`，三个菜单共享。
- **导出改用 LrExportSession**：`photo:requestJpegThumbnail` 对本目录里 4 张照片返回了
  **纯白空图**（5568x3712，mean=255 std=0），追踪端因此完全失灵。现改为正式导出到
  `%TEMP%\lrmask_frames`，统一 1600px，文件名用原名 + manifest。
- **追踪端加两道保险**：空白帧直接判失败；帧尺寸统一缩放到长边 1600（此前混用
  1920 与 5568 两个尺寸，像素坐标链必然错）。
- **Windows 路径**：LR 调用 Python 走 ASCII 联接 `C:\lrmask` → `项目\lr-mask-tools`，
  规避中文路径在 cmd 下的编码问题。

## 组件

### 1. Lightroom 插件 `lr-mask-pilot.lrplugin`

菜单在 **图库 → 增效工具**：

| 菜单 | 作用 | 是否写入目录 |
| --- | --- | --- |
| 0 One-Click: track + write + update | 导出 → 追踪 → 写提示 → 触发 AI 重算 | 是 |
| 1 Export JPG frames (1600px) | 用 LR 自己渲染整组帧到 `%TEMP%\lrmask_frames`，同时写出 `manifest.txt` 与 `refpoint.txt`（参考帧对象蒙版提示点） | 否 |
| 3 Read Masks | 只读，导出激活照片的蒙版结构 | 否 |
| 4 Update AI | 单独触发选中照片的 AI 重算 | 是 |
| 2 Write Hint | 按 hints.txt 改写对象蒙版提示点 | 是 |

### 2. 追踪工具 `lr-mask-tools`

- `跑一组.ps1 -Ref "测试DSC_0395.dng"`：读提示点 → SAM 2.1 追踪 → 写 hints.txt
- `track_frames.py`：SAM 2.1 视频追踪，输出内部最远点 + 置信度 + 叠加图
- `ref_point.py`：**兜底**。正常情况下提示点由 LR 的 0 Export 写成 refpoint.txt，不需要它；
  只有在没跑导出、或 refpoint.txt 与参考帧不符时才回退读目录副本
- `review/`：每帧叠加红点，用于快速抽查

## 完整流程

1. LR 里在参考帧上建一个**对象**蒙版，拖好局部参数
2. 选中整组 → 图库 → 增效工具 → **0 Export JPG frames**
3. 命令行：`跑一组.ps1 -Ref "<参考帧文件名>"`（自动写 hints.txt）
4. LR 里选中整组，**主选参考帧** → 增效工具 → **2 Write Hint**
5. 每张点一次蒙版面板的 **⚠ 更新 AI 设置**

## 关键技术事实（都实测过）

- 对象蒙版记录：`What="Mask/Image"`、`MaskSubType=0`、`ReferencePoint`、`Origin`、
  `Gesture.Dabs`（笔迹，归一化坐标）、`MaskDigest/InputDigest/LocalInputDigest`、`MaskSyncID`
- 子类型：**0=对象、1=主体、2=天空**
- 同步/粘贴复制的是"提示指令"，参考帧的笔迹坐标会被原样搬到目标帧 →
  主体一移动就套错，这就是原始问题的成因
- 改写提示点后 LR 不会自动重算，但**可以程序化触发**（2026-12-13 实测通过）：
  必须在**独立的写事务**里调用 `catalog:updateAISettings()`。
  - 与 `applyDevelopSettings` 放在**同一个** `withWriteAccessDo` 里 → 静默无效（早期踩的坑）
  - `catalog:updateAISettings()` **不传参数 = 更新当前选中的照片**，不是整个目录
  - 实测 8 张选择、一次调用即可全部算完，无需手动点 ⚠
  现在 `2 Write Hint` 会在写完设置后再开一个事务自动重算，弹窗报告
  `AI update: ok in Xs | computed N, pending M`
- 参考帧提示点由 LR 重算后会变成 LR 自己的值（如写入 0.781 得到 0.797），属正常

## LR 16.0 SDK 的四个坑

1. 插件文件夹名必须以 `.lrplugin` 结尾
2. `LrLibraryMenuItems` 的文件是**点击时执行的脚本**，写成 `return function` 会静默不执行
3. 包 SDK 调用不能用标准 `pcall` → 用 `LrTasks.pcall`（否则 Yielding is not allowed）
4. `applyDevelopSettings` 必须在 `catalog:withWriteAccessDo` 里调用

## 一个必须记住的坑

参考帧的一道蒙版里可能有**多个组件**：

```
CorrectionMasks = {
  { What = "Mask/Paint" ... Dabs = {..., "d 0.470526 0.577943"} },  -- 手工涂抹修饰
  { What = "Mask/Image" ... ReferencePoint = "0.462891 0.498534" }  -- 对象识别
}
```

只平移 `Mask/Image` 会让 `Mask/Paint` 停在参考帧的坐标上，在目标帧里显示为
一个孤立的暗块（曾误判为"位移算错"）。必须整道蒙版所有组件一起平移：
Paint 的 Dabs、圆形的 Left/Right/Top/Bottom、渐变的 X/Y。

另一个坑：给对象蒙版塞 4 点矩形手势（想模拟"拖框"）会被 LR 拒绝并清空笔迹，
导致整张蒙版失效。框选提示的编码方式未查明，**不要用**（代码里 `--with-box` 默认关闭）。

## 多主体（v0.2.0）

参考帧上可以有多个"对象"蒙版，每个是一道独立 correction，各自带自己的提示点。
数据流按 **对象序号 k** 贯通：

| 文件 | 格式 |
| --- | --- |
| \`refpoint.txt\` | 第 1 行参考帧文件名；之后**每个对象一行**：\`x y bbox\` |
| \`hints.txt\` | 每帧每个对象一行：\`<文件名>#<k> x y\` |

- 追踪端对每个 k 独立追踪（视频预测器一次喂多个 obj_id），失败再逐帧兜底
- 写回端按 correction 顺序比对 \`refPts[ci]\`：第 k 个带对象组件的 correction 取 \`hints[#k]\`，
  用它自己的参考点算 \`dx,dy\`，只平移该 correction 的全部组件
- 只有 1 个对象时格式退化为 \`<文件名>#1\`，与旧版单点完全等价（实测坐标逐位一致）
- 读取 refpoint/manifest 用 \`utf-8-sig\`，容忍别的工具写出的 BOM

## 迁移与调用链上的两个坑

- **\`LrTasks.execute\` 不认带引号的双路径命令行**：\`"py.exe" "script.py"\` 会 0.1 秒就返回 1，
  进程根本没起来。改成调用 \`C:\lrmask\run_track.cmd\` 包装脚本，并把 python 输出重定向到
  \`%TEMP%\lrmask_track_console.txt\`，失败时弹窗会带上控制台尾部。
- **\`hints.txt\` 的输出路径不能写死**：仓库迁移后旧绝对路径失效。
  \`track_frames.py\` 现在用 \`Path(__file__).resolve().parent.parent / "lr-mask-pilot.lrplugin"\`，
  \`resolve()\` 会跟随 \`C:\lrmask\` 联接，两种调用方式都对。

## 已知限制

- **AI 重算要手动点 ⚠**：这是当前唯一的非自动化环节
- **复杂背景会失败**：纹理密集（枝叶、飞鸟）时单点提示不稳定，干净背景成功率高
- **单目标**：一次只跟一个对象；多人/多主体需要扩展
- **CPU 推理**：约 2 秒/帧；GPU 版 torch 因网速未装（CUDA wheel 2.77GB）
- **对象蒙版判定靠眼**：脚本只给面积比/触边等启发式，结论仍需人看

## 如果继续做

1. 补最后一环：UI 自动化点 ⚠（pywinauto / FlaUI），做到一键全自动
2. 复杂场景：把笔迹包围盒作为 box 提示一起喂给 SAM（`--box` 已支持，未调优）
3. 多目标：按 `obj_id` 分别追踪，逐个写蒙版
4. GPU：空闲时后台拉 CUDA wheel，推理提速约 20 倍
5. 批量与回滚：整组日志、失败帧队列、逐张撤销

## 环境

- venv: `lr-mask-tools\.venv`（**torch 2.7.0+cu126**、torchvision 0.22.0+cu126、SAM 2.1 base_plus、rawpy、opencv）
- GPU: RTX 4060 Laptop 8GB，`torch.cuda.is_available() == True`
- 实测（1600px 帧，SAM2.1 base_plus，prompt 分割）：
  - CPU 4755 ms/帧
  - **GPU 292 ms/帧（约 16 倍）**
- 安装脚本 `lr-mask-tools\装GPU.ps1`：断点续传下载 CUDA 轮子 → 卸载 CPU 版 → 安装 → 验证，
  日志写 `%TEMP%\gpu_install_status.txt`
- 目录联接 `C:\lrmask` → `项目\lr-mask-tools`：给 LR 插件一个纯 ASCII 路径，
  规避中文路径在 cmd 里的编码问题（一键菜单用的就是它）
- 权重: `lr-mask-tools\ckpt\sam2.1_hiera_base_plus.pt`（323,606,802 字节）
- 不动 DSH 自带 Python；全部依赖装在项目内
