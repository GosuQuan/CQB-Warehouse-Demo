# CQB Warehouse Demo

**Godot 4.7 + 第一人称室内仓库 CQB 枪战 Demo** —— 场景全部由代码生成，素材许可干净，每个机制都有无头自动化断言。

[仓库](https://github.com/GosuQuan/CQB-Warehouse-Demo) · [技术方案](docs/技术方案.md) · [架构设计](docs/架构设计.md) · [素材许可](game/assets/CREDITS.md) · MIT

![腰射视角](docs/images/hipfire.png)

> 一间 48m × 30m 的旧仓库。货架阵列、集装箱、值班室。七个武装守卫在巡逻。你有一把装了消音器的步枪，和一个会自己回正的后坐力模型。

---

## 目录

- [这是什么](#这是什么)
- [特性](#特性)
- [快速开始](#快速开始)
- [操作](#操作)
- [截图](#截图)
- [项目结构](#项目结构)
- [文档](#文档)
- [技术栈与实测性能](#技术栈与实测性能)
- [许可与致谢](#许可与致谢)
- [已知限制](#已知限制)

---

## 这是什么

一个**可运行、可验证、可复现**的第一人称 CQB 枪战原型。

不是"场景摆好了能走两下"的演示，而是把"拟真枪战"拆成六个层面逐层压实：扫描级 PBR 材质、体积光与动态阴影、带骨骼动画与布娃娃死亡的拟人敌人、可分解的枪械手感模型、按材质区分的弹着反馈、带空间混响的实录音效。

它的特别之处在于**每一个机制都有对应的自动化断言**——"探头回位不能抽帧"这种主观反馈，被翻译成"单帧滚转增量 < 0.08 rad"的回归测试，跑在无头模式里。

## 特性

**场景与画面**

- 48m × 30m × 9m 的钢结构仓库，**几何、碰撞、灯光、道具摆放 100% 由代码生成**
- Poly Haven CC0 扫描级 PBR 贴图 + 世界坐标三平面映射，大表面无重复感
- 环境光（常量色近似天光）+ 天窗体积光柱 + 24 盏吊灯（4 盏投影），个别灯闪烁
- 碰撞层语义化分离：**视觉缝隙即真实弹道**——能瞄到的缝，子弹就穿得过去

**战斗**

- 第一人称步枪：程序化建模的枪身 + 手臂，全息瞄具，机瞄/腰射两套散布
- 后坐力模型可分解：镜头上跳 + 水平随机 + 连发递增 + 停火只回正 70%
- 消音器 **V 键可摘装**：摘下是真实步枪声 + 枪口焰 + 敌人听得更远，装回是闷响 + 听距打折
- **Q/E 歪头**：只滚转镜头和枪（0–12° 可调），**准心绝不偏移**——不偏航、不横移、不放大视野
- 换弹分卸匣/插匣/上膛三阶段；F 检视武器 2.8s，可被开火打断

**敌人**

- 视锥 110° / 42m 视距，射线遮挡检测，发现进度随距离、玩家移动、暴露时长变化
- 四态状态机：巡逻 → 警觉 → 交火 → 搜索，会找掩体、换位、点射
- 命中部位倍率（头 ×4 / 躯干 ×1 / 四肢 ×0.7），受击骨骼抖动，血雾
- 死亡切布娃娃物理，继承子弹冲量；手臂 IK 持枪

**反馈与音效**

- 枪口焰 + 瞬间点光源、曳光、抛壳物理、弹孔贴花、按材质区分的火花/碎屑/血雾
- **全部真实录音**（非合成）：开火、消音枪声、换弹机械音、脚步、四种材质弹着、弹壳落地、跳弹呼啸
- 单一 AudioStreamPlayer 池 + 仓库混响总线，敌人枪声随距离衰减

**工程**

- 全部场景由代码生成 → 关卡可版本化、可复现、可被测试直接驱动
- 功能探针 / 自动试玩 / 性能基准三种无头验证形态
- 设置面板（Tab）：画质三档预设、渲染缩放、阴影、雾、SSAO、反射探针、帧率上限、手感参数，即时生效并持久化

## 快速开始

### 前置

- [Godot 4.7.2](https://godotengine.org/download)（标准版，非 .NET；本项目使用免安装版）
- Python 3.9+（仅用于抓取素材，需要 `numpy`）
- Windows 10/11（其他平台理论可用，未验证）

### 三步跑起来

```bash
# 1) 克隆
git clone https://github.com/GosuQuan/CQB-Warehouse-Demo.git
cd CQB-Warehouse-Demo

# 2) 拉取第三方素材（约 330MB，Poly Haven CC0 + three.js Soldier）
#    仓库本身不含大素材，靠这一步复现；已存在的文件会跳过
python tools/fetch_assets.py

# 3) 启动
Godot_v4.7.2-stable_win64.exe --path game
```

Windows 下也可以直接双击 `启动游戏.bat`（前提是 Godot 免安装版放在仓库根目录的 `engine/` 文件夹）。

> 首次启动时 Godot 会自动导入全部资源（约 1–2 分钟，期间有进度条）。导入产物在 `game/.godot/`，已被 `.gitignore` 排除，不需要入库。

这条路径已在真机上完整跑通（全新克隆 → 拉素材 91s → 资源导入 25s → 功能探针 36/36 通过 → 自动试玩 7/7 敌人清除、17.9s、末血 100）：

### 素材拉取说明

`tools/fetch_assets.py` 会下载：

| 类别 | 内容 | 体积 | 许可 |
| --- | --- | --- | --- |
| 道具模型 | 38 个 Poly Haven glTF | ~100MB | CC0 |
| PBR 贴图 | 18 组 2K/1K 贴图 | ~212MB | CC0 |
| HDRI | 2 张 2K 环境光（已抓取，当前版本未接入，预留） | ~13MB | CC0 |
| 敌人模型 | three.js Soldier.glb | ~7MB | three.js MIT / Mixamo 条款 |

**音效与特效贴图已随仓库提供**（`game/assets/audio/` 5MB、`game/assets/fx/` 0.4MB），不需要额外下载。

脚本支持按需拉取：

```bash
python tools/fetch_assets.py --help
python tools/fetch_assets.py --only models textures
python tools/fetch_assets.py --only enemy manifest
```

`--only manifest` 会重新生成 `game/assets/models/props/manifest.json`（世界坐标包围盒、三角面数、节点名）与 `soldier_info.json`（骨骼表、动画表），并重写 `game/assets/CREDITS.md`。

## 操作

| 键位 | 动作 |
| --- | --- |
| `W A S D` | 移动 |
| `Shift` | 冲刺 |
| `Ctrl` / `C` | 下蹲 |
| `Space` | 跳跃 |
| 鼠标左键 | 开火 |
| 鼠标右键 | 机瞄 |
| `R` | 换弹 |
| `B` | 切换全自动 / 单发 |
| `F` | 检视武器 |
| `V` | 摘下 / 装回消音器 |
| `Q` / `E` | 歪头（按住） |
| `Tab` | 设置面板 |
| `Esc` | 释放鼠标 |
| `F11` | 全屏 |

## 截图

| 机瞄 | 歪头（右） | 检视武器 |
| --- | --- | --- |
| ![机瞄](docs/images/ads.png) | ![歪头](docs/images/lean-right.png) | ![检视](docs/images/inspect.png) |

| 歪头（左） | 设置面板 |
| --- | --- |
| ![歪头左](docs/images/lean-left.png) | ![设置](docs/images/settings.png) |

## 项目结构

```
CQB-Warehouse-Demo/
├─ game/                     Godot 项目根（project.godot 在这）
│  ├─ main.tscn / main.gd    根装配器 + 各运行模式入口
│  ├─ scripts/               16 个 GDScript 模块（见 docs/架构设计.md）
│  └─ assets/                音频、特效贴图、素材目录（模型/贴图/HDRI 需拉取）
├─ tools/                    素材抓取、音频构建、自动化探针脚本
├─ docs/
│  ├─ 技术方案.md             玩法目标、拟真度策略、调参表、逐版本变更记录
│  ├─ 架构设计.md             分层模型、模块职责、数据流、核心机制、可测试性设计
│  └─ images/                README 与文档用图
├─ 启动游戏.bat               Windows 一键启动
└─ .gitignore
```

## 文档

| 文档 | 内容 |
| --- | --- |
| [技术方案.md](docs/技术方案.md) | 目标与验收标准、技术选型、六层拟真度策略、场景设计、全部手感参数表、性能预算、素材许可、**v1.1–v1.6 逐版本变更与实测结论** |
| [架构设计.md](docs/架构设计.md) | 六层依赖模型、16 个模块的职责与接口、启动装配序列、一次射击的完整数据流、碰撞层分离/相机帧率/歪头/后坐/音频总线等核心机制设计、可测试性设计、扩展点、技术债 |
| [CREDITS.md](game/assets/CREDITS.md) | 全部第三方素材的来源与许可 |

### 开发者：三种自动化验证

```bash
# 功能探针：36 项机制断言（缝隙穿透/歪头结构/检视/消音器/设置面板）
godot --headless --path game --script tools/_feat_probe.gd

# 自动试玩：机器人跑完整关，输出清剿数/开火数/受伤数/末血/帧率
godot --path game --audio-driver Dummy -- --autotest

# 性能基准：关垂直同步，逐档位输出中位帧时间与绘制调用数
godot --path game -- --bench
godot --path game -- --fpsprobe
```

非 `play` 模式会自动静音 Master 总线，**跑测不会出声，也不会留下残余进程**。

## 技术栈与实测性能

| 项 | 选择 |
| --- | --- |
| 引擎 | Godot 4.7.2 Stable（标准版） |
| 渲染 | Forward+ / Vulkan 1.4 |
| 脚本 | GDScript |
| 场景构建 | 全部代码生成 |
| 寻路 | AStarGrid2D 网格（0.5m） |
| 音频 | 真实录音（OpenGameArt / Mixkit） |

实测（RX 9070 / 1920×1017 / 144Hz）：

| 指标 | 结果 |
| --- | --- |
| 稳态帧率 | **144–145 FPS**（贴着刷新率） |
| 15 秒平均 | 142.1 FPS，1% low 160 FPS，>20ms 的帧 2/2132 |
| 三档画质中位帧时间 | 低 1.85ms / 中 2.22ms / 高 2.38ms（预算 6.94ms） |
| 自动试玩 | 7/7 敌人清除，18.0s，开火 40 发，末血 100 |
| 运行期脚本错误 | 0 条（退出时 Godot 会打印资源未释放提示，属引擎退出期清理信息） |

## 许可与致谢

**代码**：MIT（见 [LICENSE](LICENSE)）。**第三方素材**：各自独立许可，汇总见 [game/assets/CREDITS.md](game/assets/CREDITS.md) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

**素材**：仓库内音频与特效贴图随代码分发，各自带独立许可，清单见 [game/assets/CREDITS.md](game/assets/CREDITS.md)。需要特别署名的是：

> Sounds (c) by Michel Baradari — apollo-music.de

| 素材 | 来源 | 许可 |
| --- | --- | --- |
| 道具模型 / PBR 贴图 / HDRI | [Poly Haven](https://polyhaven.com/) | CC0 1.0 |
| 士兵模型与动画 | [three.js 示例仓库](https://github.com/mrdoob/three.js/tree/dev/examples/models/gltf) 的 Soldier.glb（源自 Mixamo） | three.js 仓库 MIT；Mixamo 条款适用于模型本身 |
| 步枪开火、弹壳落地、跳弹呼啸 | OpenGameArt《Chaingun, pistol, rifle, shotgun shots》 | CC BY 3.0，**需署名** |
| 四种材质弹着 | OpenGameArt《Impact》（qubodupImpact） | CC0 |
| 消音枪声 | OpenGameArt《Hollywood-style pistol silencer sound effect》 | CC0 |
| 换弹机械音 | OpenGameArt《Gun Reload Sound Effects》 | CC0 |
| 脚步声 | [Mixkit](https://mixkit.co/free-sound-effects/) | Mixkit Sound Effects Free License |
| 枪械模型、手臂、特效贴图 | 本项目程序化生成 | 自有 |

## 已知限制

如实说明，不藏着：

- **角色表现力有限**：敌人只有一个 Mixamo 士兵模型，靠色调与装备件区分；没有表情、口型、手指动画；瞄准/换弹/受击靠骨骼叠加，动作丰富度不高。
- **枪械是程序化建模**：整体比例与工业感做得到，近看细节不如美术手工高模。
- **音效没有分层混音**：还没按"第一人称近场 / 中距 / 远处"分档做增益与滤波；UI 提示音仍是合成音。
- **AI 深度有限**：状态机 + 网格寻路，没有小队协同与包抄，掩体点是预设的。
- **性能未在低端机验证**：仅在本机 RX 9070 上测过。
- **单机单人**：没有联机、存档、关卡编辑器。

---

*本仓库是技术验证性质的 Demo，不是完整产品。目标是证明"Godot + 全代码生成场景 + 自动化断言"这条路线能撑起一个手感可信的第一人称枪战原型。*
