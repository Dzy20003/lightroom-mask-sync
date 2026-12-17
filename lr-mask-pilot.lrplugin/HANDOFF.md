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

## 对象种子模式（v0.7.0）：SAM 选区驱动 LR 对象识别

用户口径：画笔蒙版已经很准，但希望最终仍优先是 LR 的**对象识别蒙版**，把 SAM 选区当作它的依据。

### 结构事实（从 0496 原始蒙版文本与 A 组实测核实）

- LR 的对象组件 `Mask/Image`（MaskSubType=0）里带一个 `Gesture`：里面是一个 `Mask/Paint`，
  其 `Dabs` 是一段来回涂抹的笔迹（0496 的 对象1 有 483 个 dab、半径 0.0193，覆盖整个物体轮廓）。
  这就是 LR 对象识别的**种子形状**，旁边还有 `ReferencePoint`、`Origin`、`InputDigest`、
  `LocalInputDigest`、`MaskDigest`、`ModelVersion` 等。
- 所以「用 SAM 选区喂对象识别」的落点就是：保留 `Mask/Image` 类型，把 Gesture 的 Dabs
  换成 SAM 掩膜转换出的笔迹，再清 digest 并 `updateAISettings()` 让 LR 重算。

### 实现

- `core.writeSeeds(catalog, ref, photos)`（core.lua 末尾）：
  - 读 `paint.txt`（与画笔模式同一份数据，SAM 掩膜 → 笔迹）
  - 每张照片（**包括参考帧**，不再跳过）深拷贝参考帧的 MaskGroupBasedCorrections
  - 对每个对象组件（`Mask/Image`, MaskSubType 0）：把 `Gesture` 换成由该主体 SAM 笔迹组成的
    `Mask/Paint`（保留原 MaskID/MaskSyncID、BrushGestureInterpretation=0、CenterWeight=0，Flow=1，
    Dabs 里逐笔写 `r <半径>` 再写 `d x y`），`ReferencePoint` 取选区第一个笔点，清 `Origin` 与 digest
  - 参考帧只有画笔组（Aggregate，没有对象组件）时，**合成** `Mask/Image` 对象组件：带 MaskName="对象 k"、
    MaskSubType=0、MaskVersion=1、ModelVersion=234881976、FullMaskSize、WholeImageArea（尺寸从
    `photo:getRawMetadata('dimensions')` 或参考帧对象组件模板取）
  - correction 级清 `InputDigest`/`LocalInputDigest`，`CorrectionReferenceX/Y` 取种子笔点
  - `applyDevelopSettings` 一次写完，再单独 `updateAISettings()`，统计 MaskDigest 已算的组件数
- `OneClick.lua` 模式优先级：有 `paint.txt` → **object seed (SAM shape)**；若写回数 0 或没有 paint
  数据 → 回退 **brush (SAM shape)** / **object (ReferencePoint)**（画笔与单点路径均保留）。

### 离线与实机验证

- 新增 `lr-mask-tools/tests/sim_writeSeeds.js`（fengari 载入真实 core.lua）：
  - 用 0496 的两对象蒙版文本 + 合成 paint，断言两个 `Mask/Image` 的 Gesture Dabs 变成 SAM 笔迹
    （首行 `r 0.01`，dab 数 5/3），ReferencePoint 换成选区首点，digest 清空，MaskSubType 仍 0
  - 只有 Aggregate 的参考帧 → 两张照片都被合成出 `对象 1` 对象组件
  - 运行：`node sim_writeSeeds.js masks_0496.txt`
- 实机（Lightroom Classic 16.0，桌面 A 组 DSC_0037/0038/0040/0043，目标/参考 0040）：
  - 对话框：`mode: object seed (SAM shape)`、`object seed mode: applied 4 of 3 targets`、
    `AI update: ok in 4.8s | computed 4, pending 0`
  - 每张：1 个 object seed，dabs 分别为 528 / 541 / 748 / 773
  - 目录（Desktop A 副本）里 4 张均为 `What = "Mask/Image"`、`MaskSubType = 0`、MaskDigest 已生成；
    种子 Dabs 为 SAM 笔迹（如 `r 0.003500` / `d 0.412500 0.359888`）
  - 修改照片面板：蒙版1 → **对象 1**，右侧是「选择对象 / 羽化 / 边缘」控件，红色叠加覆盖整只鸟
    （0040、0038、0037、0043 逐张截图确认）
  - D: 盘原件（用户手绘蒙版）未被触碰
- 目录里同名照片有两份（D: 原件 + Desktop A 副本）；插件改的是当前选中/目标的那份（Desktop A）

## 多对象同步（v0.8.0）：三个菜单入口 + 两种分组模式

### 菜单

- **蒙版同步**（原入口）：单主体参考帧 → 原来的对象种子 / 画笔 / 对象提示流程；
  多主体参考帧 → 自动照抄参考帧的分组（多对象同属一个蒙版 / 分属多个蒙版）。
- **多对象同步（同一蒙版）**：全部对象写进同一个 correction（内含多个 Mask/Image 对象组件）。
- **多对象同步（多蒙版）**：每个对象一个 correction（每个一个 Mask/Image）。
- 菜单名里没有短横。包装脚本 `MenuMultiOne.lua` / `MenuMultiEach.lua` 设置全局
  `_G.LRMASK_SYNC_MODE`（'one_mask' / 'multi_mask'）后 `dofile` OneClick.lua，
  OneClick 读取后立即清空；默认 'auto'。

### `core.writeObjectSync(catalog, ref, photos, mode)`

- 主体只取参考帧的**对象识别组件**（`Mask/Image`、MaskSubType 0）；别的类型（渐变/画笔）不参与、
  也不会被复制到目标照片。参考帧只有 1 个主体且 mode='auto' 时返回 nil（OneClick 落到原流程）。
- 参考帧里没有对象组件 → 返回 nil（显式的两个多对象菜单会提示“参考帧没有对象识别蒙版”）。
- 目标照片：保留它自己已有的**非对象蒙版**（如 6653/6655/6656 的径向渐变，原样、参数不动）；
  丢弃它已有的对象蒙版（若有），再按模式重建对象蒙版部分：
  - `auto`：参考帧里每个含对象组件的 correction → 目标照片同样结构（成员为该 correction 的对象）
  - `one_mask`：全部主体合并到一个 correction（用第一个含对象组件的 correction 做模板）
  - `multi_mask`：每个主体一个 correction（用其来源 correction 做模板；CorrectionID/CorrectionSyncID
    重新生成（每个 plan 一次，跨照片一致），CorrectionName 接着目标已有蒙版数往后排）
- 每个对象组件的种子：优先用该帧该主体的 SAM 笔迹（paint.txt）写 Gesture + 首点作 ReferencePoint；
  没有笔迹时退回用 hints.txt 的坐标做位移（shiftGesture + ReferencePoint）；都没有就跳过该主体。
- 清掉新写对象组件与 correction 级的 digest，最后 `updateAISettings()` 让 LR 重算。

### 离线测试（fengari 载入真实 core.lua）

`lr-mask-tools/tests/sim_writeObjectSync.js`（夹具在 %TEMP%\lrmask_sim：masks_DSC_3223/0116/_DSC6654/_DSC6653.txt）：
- 3223 / 0116（2 对象在 1 个 correction）auto → 目标 1 个 correction、2 个 Mask/Image，ReferencePoint 来自各自 hint
- 6654（渐变 + 3 对象）auto → 目标保留自己的渐变（le=0.00775 等原参数不变）+ 1 个含 3 个对象的 correction
- 6654 one_mask → 1 个含 3 个对象的 correction；multi_mask → 3 个 correction 各 1 个对象（名称 蒙版2/3/4，接在目标已有序号后）
- 单主体 auto → nil；只有渐变的参考帧 auto/one_mask → nil
- 其余旧测试（sim_writehints / sim_writepaint / sim_writeSeeds）仍全过
- Lua 5.1 语法检查（luaparse）所有插件文件 OK

实机测试由用户在 Lightroom 中进行（十张、三组：3223/3224/3226、0116/0117/0118、6653/6654/6655/6656）。

## 裁切坐标换算 + 进度条（v0.9.0）

### 实测事实：蒙版坐标在原图空间

- Lightroom 的蒙版坐标（ReferencePoint、Gesture Dabs、CorrectionReferenceX/Y）归一化到**未裁切的原图**；
  导出（LrExportSession）的 JPEG 是**裁切后画面**。所以整组裁切后必须双向换算。
- 验证方法：取带裁切+蒙版的图（IMG_20261130_162229.jpg），把蒙版点按原图坐标画到原图上 →
  点正好落在主体（天线）上且有点落在绿色裁切框之外，证明存的是原图坐标而不是裁切坐标。
- 裁切几何模型与 Auto-Align 里经 93 张 LR 裁切样本验证的模型相同（decodeCropFields / encodeCropFields）。

### 换算实现（core.lua 顶部）

- `_dimsOf(photo)`、`_cropGeom(ds,W,H)`、`_cropOf(photo)`、`_toDisplay(g,x,y)`、`_fromDisplay(g,u,v)`、`_convertStrokes(strokes,g)`
- 公式：X=(R-L)/2·W，Y=(B-T)/2·H，p=X·cos a+Y·sin a，q=−X·sin a+Y·cos a；
  显示裁切是 2p×2q、中心 ((L+R)/2·W,(T+B)/2·H)、角度 a；
  原图→显示：dx=(px-cx)c+(py-cy)s，dy=−(px-cx)s+(py-cy)c，u=(dx+p)/2p，v=(dy+q)/2q；反向为逆变换。
- 裁切为整幅（字段 0,0,1,1 且角度 0）或字段缺失 → 视为未裁切，恒等映射。
- **exportFrames**：参考帧的 refpoint.txt 坐标 + bbox 由原图坐标转成**参考帧裁切画面**坐标（SAM 提示用在导出帧上）。
- **writeHints**：目标帧的 hints 由裁切坐标转回原图坐标。
- **writeSeeds / writePaint / writeObjectSync**：paint.txt 的笔画（及 objectSync 的 hints）先转回原图坐标，
  再写进 Gesture / ReferencePoint / CorrectionReferenceX/Y。
- 参考帧自身的 ReferencePoint 本来就是原图坐标，所以与转换后的 hint 相减得到的 delta 一致。

### 进度条

- `OneClick.lua` 开头创建 `LrProgressScope { title = '蒙版同步' }`，立即 `setPortionComplete(0.02)`（一小段）；
  结束时 `setPortionComplete(1)` + `done()`（无论成功或出错）。
- `core.PROGRESS = progress`；`_progress(v)` 钩子在四个 `updateAISettings` 块之前设为 0.75、之后设为 1。
- 不显示任何数字；翻译/字幕 None。若 LrProgressScope 不存在则静默跳过。

### 测试

- 新增 `tests/sim_crop.js`：无裁切→nil；直边裁切的角点/中心映射；带 6.5° 旋转的 1000 点往返误差 3.3e-16；
  显示中心映射=裁切中心 → `CROP OK`
- 既有 `sim_writehints / sim_writepaint / sim_writeSeeds / sim_writeObjectSync` 全过
- luaparse Lua 5.1 全部文件 OK
- 实机（裁切组）由用户测试

## 裁切偏移的真正原因（v0.9.x 实机修好）

- 根因：`_cropOf()` 里用了**裸 `pcall(function() return photo:getDevelopSettings() end)`**。在 Lightroom
  插件沙箱里这个 pcall 失败（ok=false），`_cropOf` 于是**对每张照片都静默返回 nil** →
  所有裁切换算被跳过（`geo=no`），写回的还是裁切画面坐标 → 蒙版整体偏移；参考帧同样被写，所以也偏移。
- 修复：改成 `LrTasks.pcall(...)`。日志确认 `cropOf: L=0.116347 T=0.141414 R=0.950962 B=0.976029
  A=0 W=5568 H=3712` → `seed geo ... yes`。
- 顺带改：`writeSeeds` / `_seedFromSource` 的 `ReferencePoint` 改成用 tracker hints 的**质心**
  （蒙版内部点），不再用 SAM 笔迹第一个 dab（蒙版边缘，LR 的对象识别容易认到旁边枝叶）。
- 实机验证（1685 组，先用 右键→元数据→从文件中读取元数据 还原初始态）：
  run 后日志 `AI update: ok in 6.9s | computed 6, pending 0`；
  修改照片里 1685 与 1686 的红色叠加都贴合整只鸟。
- 还原初始状态的方法：图库选中整组 → 右键 → 元数据 → 从文件中读取元数据。
