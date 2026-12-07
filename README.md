# CS:GO Legacy 本地玩家 / Bot 随机饰品插件

适用于 **CS:GO Legacy**（旧版 CS:GO，非 CS2）的 SourceMod 插件。当前版本 **1.4.11**。

## 1. 项目用途

在每张地图开局时，为服务器上的每个参与者（bot 和本地玩家）确定一套固定外观，本局内不再变化，重生后继续沿用：

- 随机刀型 + 刀皮肤 + 磨损 + 模板
- 每类枪械各自的皮肤、磨损、模板（默认不带 StatTrak）
- 随机手套模型 + 皮肤
- 随机音乐盒
- bot 的阵营探员模型（按概率）
- bot 在 USP-S / P2000、M4A4 / M4A1-S 中选择偏好型号
- 本地玩家的初始手枪强制为 USP-S，并套用 USP-S 皮肤
- bot 死亡掉落带原外观的刀，玩家可用 `+use` 或 `sm_botskins_pickup` 拾取

皮肤在武器装备的同一帧写入，所以客户端能正常渲染；已带皮肤的武器不会被覆盖，玩家也可以保留捡到的 bot 武器外观。

## 2. 初始依赖

| 依赖 | 说明 |
|---|---|
| CS:GO Legacy | App 730 专用服务器，或 App 4465480 独立客户端；**不支持 CS2** |
| MetaMod:Source | 必装 |
| SourceMod 1.11 或更高 | 插件编译于 1.11.0.6970；DHooks 已随 SourceMod 提供 |

安装步骤：

1. 把 MetaMod:Source 与 SourceMod 解压到 `csgo/`，确认存在 `csgo/addons/metamod/` 与 `csgo/addons/sourcemod/`。

2. 编辑 `addons/sourcemod/configs/core.cfg`：

```text
"FollowCSGOServerGuidelines"    "no"
```

该项为 `yes` 时 SourceMod 会阻止写入 `m_iItemIDLow`，武器皮肤不会生效。

3. 复制插件文件到 `csgo/`：

```text
csgo/addons/sourcemod/plugins/bot_random_skins.smx
csgo/addons/sourcemod/configs/bot_random_skins.cfg
csgo/cfg/sourcemod/bot_random_skins.cfg        （可选，首次运行会自动生成）
```

4. 用客户端开本地房间时，需要给 CS:GO Legacy 加启动项：

```text
-insecure -console -condebug
```

不加 `-insecure` 时 SourceMod 不会被加载（`sm version` 会提示 Unknown command）。

编译（可选，需要 SourceMod 自带编译器）：

```powershell
$env:SOURCEMOD_DIR = "C:\...\csgo\addons\sourcemod"
.\build.ps1
```

编译目标为 `plugins/bot_random_skins.smx`，需要 `spcomp64.exe` 或 `spcomp.exe`。

## 3. 指令与介绍

### 管理员指令

| 指令 | 权限 | 说明 |
|---|---|---|
| `sm_botskins` | `ADMFLAG_GENERIC` | 重随所有参与者的 loadout |
| `sm_botskins <name>` | `ADMFLAG_GENERIC` | 只重随指定 bot 或玩家 |
| `sm_botskins_all [1\|0]` | `ADMFLAG_GENERIC` | 一键开启/关闭玩家随机、手套、刀、型号选择 |
| `sm_botskins_bot_check` | `ADMFLAG_GENERIC` | 给还没有皮肤配置的 bot 补 loadout |
| `sm_botskins_reload` | `ADMFLAG_ROOT` | 重新读取 `configs/bot_random_skins.cfg` |

### 玩家指令

| 指令 | 权限 | 说明 |
|---|---|---|
| `sm_botskins_inspect [name]` | 所有人 | 显示自己或指定目标当前武器的 def / paint / wear / seed / item ID |
| `sm_botskins_debug [0\|1]` | 所有人 | 切换自己的调试输出，默认关闭；开启后显示版本状态与检视键结果 |
| `sm_botskins_pickup` | 所有人 | 拾取 300 单位内最近的地面刀 |
| `!swap` / `sm_swap` | 所有人 | 随机换成另一个音乐盒，提示中显示音乐盒名称 |
| `!swap <编号>` / `sm_swap <编号>` | 所有人 | 切换到指定编号的音乐盒，例如 `!swap 31` |
| `!swaplist` / `sm_swaplist` | 所有人 | 打开音乐盒列表：分页显示全部 68 个音乐盒的编号与中文名称，选中即切换 |

服务器控制台可用 `swap <玩家> [编号]` 指定目标切换音乐盒；不写编号时为随机。

音乐盒编号来自 CS:GO Legacy 自带的 `items_game.txt`（共 5 个 `music_definitions` 块）与 `csgo_schinese.txt`：编号 `3–70` 共 **68 个**，全部有中文名称。`1`（`valve_cs2_01`）和 `2`（`valve_csgo_02`）在所有语言资源里都没有显示名，因此未收录。

### ConVar

写在 `cfg/sourcemod/bot_random_skins.cfg`，默认值如下：

| ConVar | 默认 | 说明 |
|---|---|---|
| `sm_botskins_enabled` | `1` | 总开关 |
| `sm_botskins_skin_mode` | `1` | `1` 只用武器自己的皮肤列表；`2` 使用全局模板池 |
| `sm_botskins_players` | `1` | 是否也处理本地玩家 |
| `sm_botskins_knives` | `1` | 是否随机刀型与刀皮肤 |
| `sm_botskins_gloves` | `1` | 是否随机手套 |
| `sm_botskins_music` | `1` | 是否随机音乐盒 |
| `sm_botskins_bot_weapon_choice` | `1` | bot 是否在 USP-S/P2000、M4A4/M4A1-S 中选择偏好型号 |
| `sm_botskins_player_usp` | `1` | 本地玩家初始手枪强制为 USP-S |
| `sm_botskins_agent_chance` | `30.0` | bot 获得阵营探员模型的概率（百分比） |
| `sm_botskins_stattrak_chance` | `0.0` | StatTrak 概率，`0` 表示全部不带 |
| `sm_botskins_stattrak_min_kills` | `0` | StatTrak 最小击杀数 |
| `sm_botskins_stattrak_max_kills` | `250` | StatTrak 最大击杀数 |
| `sm_botskins_notify` | `1` | 管理员重随后是否回复提示 |
| `sm_botskins_inspect_skin` | `0` | 检视键是否为未带皮肤的武器套用已分配皮肤，默认关闭 |
| `sm_botskins_gni` | `0` | 实验性 DHooks `GiveNamedItem` 分支，默认关闭 |

### 皮肤配置

`configs/bot_random_skins.cfg` 按武器 classname 列出可用皮肤 ID，例如：

```text
"weapon_m4a1"
{
    "skins"    "8 16 17 101 155 ..."
}
```

缺少该文件时插件使用内置备用列表。
