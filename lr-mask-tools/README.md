# lr-mask-tools

给 Lightroom 的"对象"蒙版算每帧提示点。配合插件 `..\lr-mask-pilot.lrplugin` 使用。

## 用法（唯一入口）

1. Lightroom：在参考帧上建一个**对象**蒙版
2. 选中整组 → 图库 → 增效工具 → **0 Export JPG frames (1600px)**
3. 双击 `run_group.cmd`，输入参考帧文件名（如 `测试DSC_0395.dng`）
4. Lightroom：选中整组（参考帧为主选）→ 增效工具 → **2 Write Hint**
5. 每张点一次蒙版面板的 **⚠ 更新 AI 设置**

或直接命令行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\run_group.ps1 -Ref "测试DSC_0395.dng"
```

## 文件

| 文件 | 作用 |
| --- | --- |
| `run_group.cmd` / `run_group.ps1` | 一键：读提示点 → 追踪 → 写 hints.txt |
| `ref_point.py` | 从目录只读副本取参考帧的对象蒙版提示点 |
| `track_frames.py` | SAM 2.1 追踪，输出"内部最远点"与置信度 |
| `track.py` | 旧版：直接解码 DNG（本机 DNG 为压缩格式，用不上，保留作参考） |
| `review/` | 每帧叠加红点，抽查用 |

## 输出

- `..\lr-mask-pilot.lrplugin\hints.txt`：`文件名 x y`，插件读它
- `..\lr-mask-pilot.lrplugin\hints.report.json`：每帧面积比、是否触边、置信度

## 环境

- `.venv`：torch 2.7.0 (CPU)、SAM 2.1 base_plus、rawpy、opencv、hydra
- `ckpt\sam2.1_hiera_base_plus.pt`：323,606,802 字节
- 推理约 2 秒/帧（CPU）；GPU 版 torch 因网络未安装

## 判定标准

脚本只给启发式（面积比、触边），**最终以 Lightroom 里更新 AI 后的视觉结果为准**。
复杂背景（枝叶、飞鸟）成功率低；干净背景（电线上的鸟）已验证通过。
