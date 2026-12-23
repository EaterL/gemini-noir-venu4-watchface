# Gemini Noir — Garmin Venu 4 (41mm & 45mm) Watch Face

ZipZipPipe 设定 Gemini 猫娘同款 **Garmin Venu 4（原生适配 41mm `390×390` 与 45mm `454×454` AMOLED）** 主页表盘，包含 **5 时段自动作息换图**、**上班打卡精准秒数**、**心率与压力实时联动动效**、**睡眠模式自动省电精简**，以及**矢量极简防烧屏息屏（AOD）猫猫**。

<p align="center">
  <img src="docs/preview-5-scenes.png" width="100%" alt="Gemini Noir 5-Period Catgirl Watch Face Scenes" />
</p>

<p align="center">
  <img src="docs/preview-aod.png" width="240" alt="Gemini Noir AMOLED Always-On Display" />
</p>

---

## ✨ 核心特性

- **双尺寸原生高清适配**：同时支持 **Venu 4 41mm**（`venu441mm` · `390×390`）与 **Venu 4 45mm**（`venu445mm` · `454×454`），两套独立分辨率资源原生渲染不拉伸。
- **上班打卡精准秒数**：大号 `HH:MM` 右侧高亮显示实时秒数 `SS`，外圈附带一颗星光流星秒点顺时针绕圈滑动。
- **5 时段全天陪伴自动切换**（运行时懒加载仅驻留当前 1 张背景图，省内存）：
  - 🌅 **起床时段**（你设定起床时间后的 2.5 小时内）：披星空针织衫伸懒腰的晨光猫猫
  - ☀️ **日常办公**：经典原版星空猫猫
  - 🍜 **干饭时段**（`11:30–13:29` / `18:00–19:29`）：举筷吃拉面的元气干饭猫猫
  - ✨ **下班放松**（`19:30` 至就寝前）：捧星光热饮杯的暮紫放松猫猫
  - 🌙 **睡眠模式**（自动联动佳明 `UserProfile` 就寝/起床时间与手动睡眠/勿扰模式）：裹星空被子抱金星枕熟睡猫猫
- **睡眠模式专属省电精简**：进入睡眠模式后**自动隐藏步数、步数进度弧并停止压力传感器轮询与压力表情**，仅保留时间、星期日期、温度与静息心率，更省电、夜间更清爽。
- **实时传感器联动动效**：
  - **时间**：猫猫轻柔呼吸浮沉 + 四角星交替闪烁；
  - **心率**：宝石红爱心随心率跳动、猫猫两侧星光脉冲弧同步扩张（≥ 105 bpm 切宝石红运动光环）；
  - **压力**（非睡眠时段）：0–25 薄荷治愈星光 `✦` / 26–50 星光紫蓝 / 51–75 琥珀金 + 擦汗水滴 `💧` / 76–100 宝石红 + 炸毛青筋 `💢`。
- **AMOLED 矢量极简息屏（AOD）**：纯黑镂空单线条猫娘（保留左红右金异色瞳环），仅约 **6.5% 亮起像素**，每分钟整体微偏移像素防烧屏。

---

## 📦 直接下载安装到手表（免编译，推荐）

前往本仓库右侧 **[Releases (`v1.0.0`)](https://github.com/EaterL/gemini-noir-venu4-watchface/releases/latest)** 按手表尺寸下载对应的 `.prg` 文件：
- **Venu 4 (41mm)**：`GeminiNoir-venu441mm.prg`
- **Venu 4 (45mm)**：`GeminiNoir-venu445mm.prg`

### USB 侧载步骤
1. 用佳明充电数据线将 **Venu 4** 连接到电脑。
2. 打开手表盘符 → **`内部存储\GARMIN\APPS\`**，将下载好的 `.prg` 复制进去。
3. 拔掉数据线，长按手表表盘划到末尾选中 **Gemini Noir**。

### 推荐配套设置：让睡眠模式自动切到睡觉猫猫
在手表上打开 **设置 → 系统（或专注模式）→ 睡眠模式 → 表盘 → 设为「不更改（Don't Change）」**。这样开启睡眠模式后睡眠监测与勿扰照常生效，同时表盘会自动切到无步数/无压力的省电睡觉猫猫！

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
