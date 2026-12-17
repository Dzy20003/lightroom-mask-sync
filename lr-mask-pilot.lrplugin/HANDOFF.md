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

## 多主体（v0.3.0）：按**对象组件**编号，不是按蒙版

数据流按"参考帧上的每个 \`Mask/Image\` 对象组件"编号 k。两种真实结构都必须支持：

**0491 式**——两个对象分属两道蒙版：

\`\`\`
correction 1 = { Mask/Paint, Mask/Image(对象 1) }   refPt 0.423828, 0.501466
correction 2 = { Mask/Paint, Mask/Image(对象 2) }   refPt 0.583984, 0.419355
\`\`\`

**0496 式**——两个对象在**同一道**蒙版里（2026-12-14 从目录里读出）：

\`\`\`
correction 1 "蒙版 1" = {
  { What="Mask/Image", MaskSubType=0, ReferencePoint="0.283203 0.530792", MaskName="对象 1", Gesture={ 2883 dabs } },
  { What="Mask/Image", MaskSubType=0, ReferencePoint="0.500000 0.410557", MaskName="对象 2", Gesture={ ... } },
}
\`\`\`

注意 0496 里每个对象组件的 \`Gesture\` 自带一大段涂抹笔迹（没有独立的 \`Mask/Paint\` 组件），
所以必须**按组件各自的位移**平移它自己的笔迹。

v0.2.0 是**按 correction** 取"该蒙版里第一个对象"的，遇到 0496 这种结构会把第二个对象
也顶到第一个对象的位移上——这就是 v0.3.0 要修的东西。

### 数据格式（未变）

| 文件 | 格式 |
| --- | --- |
| \`refpoint.txt\` | 第 1 行参考帧文件名；之后**每个对象组件一行**：\`x y bbox\` |
| \`hints.txt\` | 每帧每个对象一行：\`<文件名>#<k> x y\` |

### 写回规则

- 编号顺序 = 先 correction 再组件，与 \`refpoint.txt\` 的行序严格一致
- 每个对象组件 → 用**自己**的参考点算 \`dx,dy\`，只平移**自己**的 \`Gesture\`
- 同一道蒙版里的涂抹/渐变组件 → 跟随该蒙版**第一个**对象组件的位移
- 被触及的组件一律清空 \`MaskDigest/InputDigest/LocalInputDigest\`、置 \`MaskActive\`
- \`CorrectionReferenceX/Y\` 取该蒙版第一个对象的**新**坐标
- 某个对象拿不到坐标就原地不动（digest 仍清空），**绝不**退化成把两个对象叠到同一点
- 单对象时 \`hints.txt\` 允许省略 \`#k\`，与旧版单点逐位等价
- 读取 refpoint/manifest 用 \`utf-8-sig\`，容忍别的工具写出的 BOM

## 迁移与调用链上的两个坑

- **\`LrTasks.execute\` 不认带引号的双路径命令行**：\`"py.exe" "script.py"\` 会 0.1 秒就返回 1，
  进程根本没起来。改成调用 \`C:\lrmask\run_track.cmd\` 包装脚本，并把 python 输出重定向到
  \`%TEMP%\lrmask_track_console.txt\`，失败时弹窗会带上控制台尾部。
- **\`hints.txt\` 的输出路径不能写死**：仓库迁移后旧绝对路径失效。
  \`track_frames.py\` 现在用 \`Path(__file__).resolve().parent.parent / "lr-mask-pilot.lrplugin"\`，
  \`resolve()\` 会跟随 \`C:\lrmask\` 联接，两种调用方式都对。

## 离线回归测试

\`lr-mask-tools\tests\sim_writehints.js\` 把**真实的 core.lua** 装进 fengari（纯 JS 的 Lua 虚拟机），
配一套假的 LR API 和真实的蒙版文本，断言每个组件写回后的提示点与首个笔迹点。
不启动 Lightroom 就能验证写回逻辑。

\`\`\`
pnpm add fengari                                   # 任意目录，用 FENGARI=<dir> 指过去
python probes/export_masks_text.py _DSC0496 masks.txt
node lr-mask-tools/tests/sim_writehints.js masks.txt
\`\`\`

三个场景：同一道蒙版内两个对象（各自独立位移）、只有单条无编号坐标（第二个对象原地不动）、
两道蒙版各一个对象（0491 式不受影响）。

## 已知限制

- **复杂背景会失败**：纹理密集（枝叶、飞鸟）时单点提示不稳定，干净背景成功率高
- **推理**：GPU 292 ms/帧（RTX 4060 Laptop 8GB）；CPU 兜底 4755 ms/帧
- **对象蒙版判定靠眼**：脚本只给面积比/触边等启发式，结论仍需人看
- **同一道蒙版内多个对象的验证**：逻辑已离线验证，实机（0496）尚待跑一遍确认落点

## 如果继续做

1. 复杂场景：把笔迹包围盒作为 box 提示一起喂给 SAM（`--box` 已支持，未调优）
2. 批量与回滚：整组日志、失败帧队列、逐张撤销
3. 参考帧没有对象蒙版的帧：目前整张跳过，可考虑用相邻帧的追踪结果补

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

## 画笔模式（v0.6.0）：SAM 形状直接写成画笔蒙版

对象蒙版是"提示 + LR 本地重算"，形状由 LR 决定；画笔蒙版是**纯几何**，LR 按笔迹原样渲染，
不再跑 AI。要处理的主体换成了小主体（占画面比例小），走这条路更稳。

### 数据链

1. `track_frames.py` 把每帧每个主体的 SAM 掩膜存成 `%TEMP%\lrmask_frames\masks\<stem>__k<N>.png`（二值图）。
2. `masks_to_dabs.py` 把掩膜转成笔迹：
   - 距离变换后，只在"半径 r 的圆盘完全在掩膜内"的区域取笔迹点，按扫描线逐行排点
   - 3 趟递减半径（r → r/2 → r/4）补齐薄边与尖角；自测 IoU 0.987–0.994
   - 半径是**画面宽度**的分数（Lightroom 的 Radius 单位就是宽度）
   - 输出 `paint.txt`：`<文件名>#<k> strokes=<n>`，然后每笔一行 `r <半径>` 加若干 `d x y`
3. `core.readPaint()` 解析成 `byLeaf/byBase → {k → {strokes}}`（k 与 refpoint.txt 行序一致）。
4. `core.writePaint()` 把参考帧结构深拷贝到每张目标照片，把**被改到的那道蒙版**里的对象组件
   替换成一个 `Mask/Aggregate`，其 `Masks` 里每笔一个 `Mask/Paint`（自带 MaskID、MaskSyncID、
   Radius、Flow、CenterWeight=0.9、Dabs）。参考帧本身保持不动。
   - 同一 correction 里的多个对象组件 → 它们的笔迹合并进同一个 Aggregate
   - 只替换"带对象组件的 correction"；纯渐变/纯画笔的其它 correction 原样保留
   - 清掉 correction 级的 InputDigest / LocalInputDigest
5. `OneClick.lua`：`paint.txt` 有内容就走 `writePaint`，否则回退 `writeHints`（对象模式）。

### 结构事实（2026-12-17 从目录与 autoshade/xmp 文档核实）

- Lightroom 的画笔组是两层：`Mask/Aggregate`（MaskName、MaskBlendMode、MaskValue、MaskInverted、MaskSyncID）
  → 子节点 `Masks` → 每笔 `Mask/Paint`（MaskID、MaskSyncID、Radius、Flow、CenterWeight、Dabs、
  MaskValue=1、MaskBlendMode=0、MaskInverted=false）
- `Mask/Paint` 出现在 correction 顶层会被 LR 忽略（autoshade 统计 398/398 都在 Aggregate 里）
- `Radius` 单位是**画面宽度**；每个 dab 在像素上是圆（故 y 半轴 = r·W/H）
- LR 自己把手写笔迹按 0.2·r 加密；`Dabs` 里的 `r`/`f`/`h` token 可覆盖初始半径/流量/硬度
- `CenterWeight` 就是硬度：0 = 软边，1 = 硬边；我们默认 0.9
- 参考帧只有画笔组时也能跑：`exportFrames` 对没有对象组件的 correction 取 Aggregate 笔迹的质心作 SAM 种子

### 新增文件与测试

- `lr-mask-tools/masks_to_dabs.py`（模块 + 命令行）
- `lr-mask-tools/tests/sim_writepaint.js`：fengari 里跑真实 `core.writePaint`，断言 Aggregate 的
  组数、笔数、dab 数、ReferenceX/Y；用例 `node sim_writepaint.js masks_0496.txt`
- `track_frames.py` 结束时自动调 `convert_dir` 写 `paint.txt`；失败只会删掉 paint.txt，不中断
- 写回后仍调 `catalog:updateAISettings()`，让 LR 重新渲染蒙版缩略图

### 一个实测得到的事实：LR 会把文本画笔重存成 BrushTable

写入时用文本 `Masks` / `Mask/Paint` 的 Aggregate，LR 能读、能渲染、能继续编辑；但是 LR 保存后会把子节点换成
`BrushTable_<hash> = "…"` 这种编码表（磁盘上 `Adobe_imageDevelopSettings.text` 里看不到 `What = "Mask/Paint"`）。
SDK 的 `getDevelopSettings()` 仍返回 `Masks` 表，所以下次读取参考帧的种子点不受影响。
这条只影响用 SQLite 直接读目录文本的调试脚本，别被 `paint=0` 骗了。
