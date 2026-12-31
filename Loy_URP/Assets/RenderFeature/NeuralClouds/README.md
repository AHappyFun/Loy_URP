# Neural Clouds（URP 复刻）

复刻 Kyle McDonald 的 [neural-clouds](https://github.com/kylemcdonald/neural-clouds)（MIT）。
独立的 RendererFeature，**不修改** `Assets/RenderFeature/UnityVolumetricCloudsURP` 里的现有体积云。

## 目录

| 文件 | 说明 |
|---|---|
| `NeuralCloudsRenderFeature.cs` | 独立 RenderGraph Feature，只在场景中存在激活的 `NeuralCloudsTimeline` 时才画（全局开关 `NeuralCloudsState.active`） |
| `NeuralCloudsTimeline.cs` | 复刻 `flight.js` 的 30s 相机路径与光照预设，写入共享状态，同步 Unity 相机 |
| `NeuralCloudsResources.cs` | 加载 5 个 3D 体积 `.bytes`、生成 256² noiseMap、生成海面太阳阴影 RT（`sun.glsl`） |
| `NeuralCloudsState.cs` | 相机/太阳/时间共享状态 |
| `NeuralClouds.shader` | 主射线步进 + 神经网络间接光 + sky/water/aerial + 时间累积；Pass 1 为简化 finish |
| `NeuralCloudsSun.shader` | 海面太阳可见度追踪（对应原 `sun.glsl`） |
| `NeuralCloudsNetwork.hlsl` | 194 参数 MLP（12→8→8→2），由 `network.glsl` 自动转换并数值校验 |
| `Resources/NeuralClouds/*.bytes` | `cloud` 384×128×384 R8、`detail` 96³ R8、`probes0/1` 与 `shape` 192×64×192 RGBA8 |
| `NeuralCloudsDemo.unity` | 演示场景（仅相机 + `NeuralCloudsTimeline`） |
| `Editor/NeuralCloudsCapture.cs` | 开发用：进 Play、渲染一帧到 PNG、退出 |

## 使用

1. 打开 `Assets/RenderFeature/NeuralClouds/NeuralCloudsDemo.unity`。
2. 选中 `Neural Clouds Camera`，调 `NeuralCloudsTimeline.time`（0–30s）或勾 `Play`。
   - 默认 `time = 12.5`（原 `Light scattering` 镜头）。
   - 相机、太阳、dusk/warmth 全部由组件驱动；不需要场景灯。
3. 特性已加到 `Assets/Settings/Outdoor_Renderer.asset`（`alwaysActive = false`，只在有 `NeuralCloudsTimeline` 时渲染，不影响现有场景）和 `Assets/Settings/Indoor_Renderer.asset`（`alwaysActive = true`，无 Timeline 时用默认白天太阳 + 当前相机的 transform 渲染，任意使用 Indoor 管线的场景都能直接看到）。
   - 只替换天空像素（depth == far）；场景几何体保持原样，不会被云覆盖。
   - `cloudsOnly = true`（Indoor 已开）：只画云层，天空/海面继续用场景原有的天空盒；云按 `scene * T + cloud` 预乘合成到天空像素上。
   - `cloudsOnly = false`（原版完整效果）：天空、太阳圆盘、卷云、程序化海面都由本 shader 绘制（原 neural-clouds 全屏风格）。
4. **自由视角**：渲染用的是当前实际渲染相机的 transform + FOV（Game 视图的相机、Scene 视图的环绕相机、脚本驱动的相机都跟随）。
   - 想手动转相机看云：把 `NeuralCloudsTimeline.driveCamera` 取消勾选，Timeline 就不再接管相机位置/旋转/FOV，只保留太阳/时间/灯光参数；或在 Scene 视图里直接环绕。
   - 勾选 `driveCamera` 时每帧由时间线路径重置相机。

## 与原版差异 / 限制

- **自定义太阳（dawn / 移动日落）未实现**：原版需要运行时烘焙 `sunVolume` / `sunBlur` 3D 纹理。
  这两个镜头的相机路径照常走，但太阳回落到预烘焙的 probes0/1 标准太阳（外观不同）。
- finish 只保留了对比度锐化、暗角、颗粒；**bloom / 太阳眩光**（依赖 mip 链的 luminous 通道）未做。
- 未移植自适应分辨率、UI、参考路径追踪对比。
- 时序累积可正常工作（当前帧历史重投影），静止帧收敛后接近原版。
- sRGB：原版直接输出显示空间值；Unity 线性管线下 finish 里做了 sRGB→Linear 反变换，保持同样观感。

## 参考数据获取

```
git clone https://github.com/kylemcdonald/neural-clouds.git
# release v1.0.0 neural-clouds-assets.zip -> data/volumes
```
