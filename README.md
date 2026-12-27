# Gemini Noir — Garmin Venu 4 (41mm & 45mm) Watch Face

ZipZipPipe 设定 Gemini 猫娘同款 **Garmin Venu 4（原生适配 41mm `390×390` 与 45mm `454×454` AMOLED）** 主页表盘，包含 **6 场景自动切换（5 时段作息 + 充电专属充能模式）**、**上班打卡精准秒数**、**心率与压力实时联动动效**、**睡眠模式自动省电精简**，以及**矢量极简防烧屏息屏（AOD）猫猫**。

<p align="center">
  <img src="docs/preview-5-scenes.png" width="100%" alt="Gemini Noir 5-Period Catgirl Watch Face Scenes" />
</p>

<p align="center">
  <img src="docs/preview-charging.gif" width="240" alt="Gemini Noir 20 FPS Charging Mode" />
  &nbsp;&nbsp;&nbsp;
  <img src="docs/preview-aod.png" width="240" alt="Gemini Noir AMOLED Always-On Display" />
</p>

---

## ✨ 核心特性

- **双尺寸原生高清适配 & 像素级对齐排版**：同时支持 **Venu 4 41mm**（`venu441mm` · `390×390`）与 **Venu 4 45mm**（`venu445mm` · `454×454`），采用 Venu 4 原生矢量字体（`BionicBold` / `BionicMedium` / `NotoSansSCMedium`）自适应比例缩放，顶部 12 点刻度、星期日期与时间冒号严格中轴对齐，大小时间与实时秒数基线平齐，底部温度/心率配备暗夜胶囊底托确保在亮色立绘上清晰锐利。
- **上班打卡精准秒数**：大号 `HH:MM` 右侧基线对齐显示实时秒数 `SS`，外圈附带 7 颗拖尾星光流星以 **20 FPS** 顺时针丝滑扫秒。
- **6 场景全天陪伴自动切换**（运行时懒加载仅驻留当前 1 张背景图，省内存）：
  - 🌅 **起床时段**（你设定起床时间后的 2.5 小时内）：披星空针织衫伸懒腰的晨光猫猫
  - ☀️ **日常办公**：经典原版星空猫猫
  - 🍜 **干饭时段**（`11:30–13:29` / `18:00–19:29`）：举筷吃拉面的元气干饭猫猫
  - ✨ **下班放松**（`19:30` 至就寝前）：捧星光热饮杯的暮紫放松猫猫
  - 🌙 **睡眠模式**（自动联动佳明 `UserProfile` 就寝/起床时间与手动睡眠/勿扰模式）：裹星空被子抱金星枕熟睡猫猫
  - ⚡ **充电专属模式**（插电后按返回键切回表盘自动触发，拔线瞬间恢复当前作息时段）：手捧星光能量晶核的充能猫猫 + 20 FPS 电光薄荷青流光充能进度弧与能量光球（充满 `100%` 自动切换满电暖金双星光环；充电息屏 AOD 同步精简显示 `⚡ 电量%`）
- **睡眠模式专属省电精简**：进入睡眠模式后**自动隐藏步数、步数进度弧并停止压力传感器轮询与压力表情**，仅保留时间、星期日期、温度与静息心率，更省电、夜间更清爽。
- **20 FPS 实时传感器联动动效（仅亮屏运行，息屏自动停表省电）**：
  - **时间**：稳固静态猫娘立绘（不抖眼）+ 外圈 7 颗星光拖尾流星连续扫秒 + 两侧四角星丝滑呼吸闪烁；
  - **心率**：按真实心率 BPM 驱动「扑通-扑通」双峰心跳弧扩张与胶囊内宝石红爱心同步跳动（≥ 105 bpm 切宝石红运动光环）；
  - **压力**（非睡眠时段）：0–25 薄荷治愈星光 `✦` / 26–50 星光紫蓝 / 51–75 琥珀金 + 擦汗水滴 `💧` / 76–100 宝石红 + 炸毛青筋 `💢`。
- **AMOLED 矢量极简息屏（AOD）**：纯黑镂空单线条猫娘（保留左红右金异色瞳环），仅约 **6.5% 亮起像素**，每分钟整体微偏移像素防烧屏。

---

## 📦 直接下载安装到手表（免编译，推荐）

前往本仓库右侧 **[Releases (`v1.2.0`)](https://github.com/EaterL/gemini-noir-venu4-watchface/releases/latest)** 按手表尺寸下载对应的 `.prg` 文件：
- **Venu 4 (41mm)**：`GeminiNoir-venu441mm.prg`
- **Venu 4 (45mm)**：`GeminiNoir-venu445mm.prg`

### USB 侧载步骤
1. 用佳明充电数据线将 **Venu 4** 连接到电脑。
2. 打开手表盘符 → **`内部存储\GARMIN\APPS\`**，将下载好的 `.prg` 复制进去。
3. 拔掉数据线，长按手表表盘划到末尾选中 **Gemini Noir**。

### ⚙️ 推荐配套设置

#### 1. 开启息屏常亮（AOD 矢量单线条猫猫）
开启后，抬腕结束约 8～10 秒自动切到低功耗纯黑镂空单线条猫猫（自动停掉 20 FPS 定时器省电，每分钟微偏移防烧屏）：
- **手表端**：按右上键（或长按右下键）→ **设置（Settings）** → **显示与亮度（Display & Brightness）** → 打开 **屏幕常亮（Always On Display）**。
- **手机端**：打开 **Garmin Connect** → 右上角点进 **Venu 4** → **显示与亮度**（或 **系统 → 显示**）→ 打开 **屏幕常亮**。
- *提示：若开启了睡眠模式、省电模式，或摘下手表未检测到心率，系统会自动熄屏以保护屏幕与续航。*

#### 2. 设置并切换睡眠模式（自动/手动切到睡觉猫猫）
进入睡眠模式后，表盘会自动切换到熟睡猫猫，隐藏步数/步数弧并停止压力传感器轮询：
- **① 保留自定义表盘（必设）**：手表端打开 **设置 → 专注模式（Focus Modes）→ 睡眠（Sleep）→ 表盘 → 设为「不更改（Don't Change）」**（否则进入睡眠会被系统强行换回佳明默认极简黑白表盘）。
- **② 定时自动切换**：在 **设置 → 专注模式 → 睡眠 → 日程（Schedule）**（或在手机 Garmin Connect App 中）设置每日就寝与起床时间，表盘会自动读取 `UserProfile` 时间表，到点切入睡觉猫猫、起床后 2.5 小时内自动切到早安伸懒腰猫猫。
- **③ 手动随时切换**：在手表快捷控制菜单中手动开启 **睡眠模式（Sleep Mode）** 或 **勿扰模式（Do Not Disturb）**，表盘也会立即切到睡觉猫猫，关闭后恢复当前时段画面。

---

## 🛠️ 本地从源码编译（开发者）

需安装 **JDK 21** 与 **Garmin Connect IQ SDK**（含 `venu441mm` / `venu445mm` 机型包）：

```powershell
# 编译 41mm
powershell -ExecutionPolicy Bypass -File .\build.ps1 -Device venu441mm

# 编译 45mm
powershell -ExecutionPolicy Bypass -File .\build.ps1 -Device venu445mm
```

---

## 🔗 同系列桌面主题
配套的 Antigravity 深色极简桌面主题插件（同款壁纸 + 对话框自主巡逻桌宠）：[EaterL/gemini-noir](https://github.com/EaterL/gemini-noir)

## © 版权与署名说明
角色原设灵感来源于画师 **ZipZipPipe** 创作的 AI 拟人角色 **Gemini 娘**，角色原始设计与版权归原作者 **ZipZipPipe** 所有；本项目为个人非商业同人表盘美化作品，仅供交流学习，请勿用于任何商业用途。
