# lrmask — Lightroom 连拍蒙版提示工具

版本 **0.1.0**

解决什么问题：Lightroom 把对象蒙版同步到连拍的一组照片时，复制的是"提示指令"而不是算好的像素，
主体一动，识别就落到别处。本工具为每帧算出正确的提示点，写回蒙版，再由 LR 本地重算。

## 组成

- `lr-mask-pilot.lrplugin/` — Lightroom 插件（Lua）
- `lr-mask-tools/` — SAM 2.1 追踪、GPU 安装脚本、命令行工具（Python）

## 在 Lightroom 里

图库 → 增效工具：

| 菜单 | 作用 |
| --- | --- |
| 0 One-Click: track + write + update | 导出帧 → 追踪 → 写提示 → 触发 AI 重算（推荐） |
| 1 Export JPG frames (1600px) | 只导出帧与参考提示点 |
| 2 Write Hint (existing hints.txt) | 用手工编辑的 hints.txt 写入 |
| 3 Read Masks | 只读，导出激活照片的蒙版结构 |
| 4 Update AI | 单独触发 AI 重算 |
| 9 Self-test | 自检：模块加载、路径、选中状态 |

## 关键事实（实测）

- 对象蒙版：`What="Mask/Image"`、`MaskSubType=0`、`ReferencePoint`、`Gesture.Dabs`
- 子类型：0=对象、1=主体、2=天空
- 改提示点必须**整道蒙版所有组件一起平移**（`Mask/Paint` 手工涂抹、渐变几何都要跟着动）
- AI 重算必须在**独立的写事务**里调 `catalog:updateAISettings()`（不传参 = 当前选中照片）
- `photo:requestJpegThumbnail` 会对部分照片返回纯白图，导出必须走 `LrExportSession`
- 插件目录名必须以 `.lrplugin` 结尾；菜单文件是点击时执行的脚本，不能 `return function`

## 环境

- venv：`lr-mask-tools/.venv`（torch 2.7.0+cu126、SAM 2.1 base_plus、rawpy、opencv）
- 权重：`lr-mask-tools/ckpt/sam2.1_hiera_base_plus.pt`（不纳入 git）
- GPU：RTX 4060 8GB，292 ms/帧（CPU 4755 ms/帧）
- 重装环境：`lr-mask-tools/装GPU.ps1`

## 已知限制

- 个别帧 LR 自身识别不出主体（如只圈到鸟肚子），光给提示点解决不了
- 复杂背景（枝叶、飞鸟）成功率低于干净背景
