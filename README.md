# CS:GO Legacy 本地玩家/Bot 随机武器、刀和手套插件

一个 SourceMod 插件：在每张地图开局时，为本地服务器里的每个参与者（bot **以及本地玩家**）确定一套固定的随机外观：

- 一把随机刀（刀型 + 皮肤 + 磨损 + 模板）
- 每类枪械的一套固定皮肤、磨损和模板

这套外观在当前地图内**不会随回合变化**，机器人/玩家重生后仍然使用同一套。机器人死亡掉落的武器，本地玩家可以捡起并保留外观。

适用于 **CS:GO Legacy（旧版 CS:GO / App 730 专用服务器或 App 4465480 独立版客户端）**，不适用于 CS2。

开发架构、完整流程和版本记录见 [DEVELOPMENT.md](DEVELOPMENT.md)。

---

## 功能

- **每张地图只随机一次**：参与者首次出生时确定完整 loadout，之后只应用、不重随。
- **bot 和本地玩家都处理**：由 `sm_botskins_players` 控制是否包含玩家。
- **随机刀**：随机刀型（19 种常规刀型）+ 对应皮肤的磨损和模板。
- **随机手套**：随机手套模型 + 皮肤 + 磨损 + 模板。
- **随机音乐盒**：每个参与者地图内随机一个音乐盒（`sm_botskins_music`，默认开启）；玩家可用 `!swap` / `sm_swap` 换成另一个音乐盒（提示中显示音乐盒名称），服务器控制台可用 `swap <玩家>` 指定目标。
- **随机探员模型**：bot 有概率获得与当前阵营匹配的探员模型（`sm_botskins_agent_chance`，默认 30%）。
- **随机枪械皮肤**：每类枪械独立随机皮肤、磨损、模板；默认不带 StatTrak。
- **bot 武器型号选择**：bot 会在 USP-S/P2000、M4A4/M4A1-S 中确定一个偏好型号；购买到对应槽位时优先使用该型号并应用对应皮肤。
- **玩家初始 USP-S**：`sm_botskins_player_usp 1` 时，玩家出生会被强制换成 USP-S 消音版并应用皮肤。
- 机器人购买/捡枪时应用其固定 loadout；玩家购买/捡枪时应用玩家自己的固定 loadout。
- 玩家按检视键时（默认关闭，需 `sm_botskins_inspect_skin 1` 启用），如果当前武器还没有可见的皮肤，则应用已分配给该武器类型的皮肤。皮肤在装备时写入，不再通过切换当前武器刷新。
- 玩家正在控制机器人时，检视键使用**被控制机器人**（`m_iControlledBotEntIndex`）的配置和当前武器。
- 检视键的对话栏结果默认隐藏，执行 `sm_botskins_debug` 开启后才显示。
- 客户端只在武器被部署时读取皮肤数据，所以服务器端写入后会临时切换当前武器（约 0.1 秒）以刷新第一人称模型。
- **回合开始 5 秒补皮**：扫描双方所有玩家和 bot 当前手持武器，只把仍为“无涂装”或皮肤 ID 不属于该武器列表的武器，改成该参与者已分配的同武器皮肤；已有有效皮肤不覆盖。
- **回合开始 20 秒补皮**：经济模式后段购买的主武器在 5 秒扫描之后才出现；20 秒时再做一次单向扫描，强制套用当前参与者的皮肤。
- **GiveNamedItem 预挂钩（1.4.2）**：通过 SourceMod 自带 DHooks 挂钩 `CCSPlayer::GiveNamedItem`。pre-hook 捕获本次武器请求，post-hook 在武器实体返回后、装备前立即写入 fallback 皮肤，覆盖购买菜单、bot 购买和商店给予的武器。
- **所有武器生成补皮**：监听 `weapon_*` 实体的 `SpawnPost`，0.10 秒后检查 owner；owner 未设置时最多重试 5 次，总窗口约 0.85 秒。DHooks 不可用时仍走这条备用路径。
- 观察者视角不再改 `m_hWeaponWorldModel`，避免观察时丢失手臂/手套/枪模型。
- 手套刷新会枚举并删除 `m_hMyWearables` 的全部 wearable 句柄，再按 owner/parent/move-parent（Prop_Data 与 Prop_Send）清理残留实体，最后创建新模型并刷新第一人称模型。
- 新生成的 `wearable_item` 会在 0.05 / 0.3 / 1 / 2 秒检查一次；属于参与者但不是本插件创建的手套会被删除，避免引擎原始手套与新手套叠加。
- bot 切换阵营时会重新按当前阵营选择探员模型；没有抽中探员时恢复该阵营默认模型，不会保留上一阵营模型。
- 皮肤写入使用成熟武器皮肤插件的 fallback 方式：`m_iItemIDLow=-1`、`m_iItemIDHigh=0`、`m_iAccountID=0`，避免客户端去查不存在的物品而忽略 fallback 皮肤。
- 注意：CS:GO 原生购买菜单只显示原版武器图标，不能预览自定义皮肤；购买成功后插件会在 `item_purchase` 后 0.05 秒应用皮肤，失败则每 0.15 秒重试，最多 3 次；回合开始 5 秒后再做一次兜底扫描，只补无涂装或皮肤 ID 不属于该武器列表的武器。
- 本地玩家捡起机器人掉落武器时，优先保留机器人武器的原有外观。
- 使用合成物品 ID（`m_iItemIDHigh` / `m_iItemIDLow`）标记武器，掉落物保留外观数据。
- **性能设计**：移除了旧版每 5 秒循环扫描所有机器人的定时器；主要处理发生在出生/购买/装备的单客户端或单武器路径。每回合只在开始后 5 秒和 20 秒各做一次全量兜底扫描。
- 自带 34 类枪械（1145 条皮肤记录）+ 19 类刀具（496 条记录）的皮肤 ID 表；去重后全局池约 1075 个枪/刀模板。缺失配置文件时也有内置备用表。

---

## 安装

### 0. 客户端本地房间必须加启动项

如果使用 **CS:GO Legacy 客户端**开本地房间，而不是专用服务器，必须在 Steam 中给 **CS:GO Legacy** 加启动项：

```text
-insecure -console -condebug
```

不加 `-insecure` 时，常见结果是：

```text
] meta version
Unknown command: meta

] sm version
Unknown command: sm
```

这表示 MetaMod/SourceMod 没有被引擎加载，和本插件无关。  
加完后要完全退出 Steam 和游戏，再重新启动本地房间。

### 1. 先安装 MetaMod:Source 和 SourceMod

插件依赖：

- [MetaMod:Source](https://www.sourcemm.net/)
- [SourceMod 1.11 / 1.12 / 1.13](https://www.sourcemod.net/downloads.php)

把 MetaMod 和 SourceMod 解压到 CS:GO 的 `csgo` 目录，确认：

```text
csgo/addons/metamod/
csgo/addons/sourcemod/
```

常见目录示例（以实际安装位置为准）：

```text
C:\Program Files (x86)\Steam\steamapps\common\csgo legacy\csgo\
C:\steamcmd\steamapps\common\Counter-Strike Global Offensive Beta - Dedicated Server\csgo\
```

启动服务器后，控制台应能看到 SourceMod 已加载：

```text
sm version
sm plugins list
```

### 1.5 重要：关闭 FollowCSGOServerGuidelines

SourceMod 的 CS:GO 兼容模式默认会阻止插件设置 `m_iItemIDLow`，本插件需要用它来给掉落武器写入合成物品 ID。

编辑：

```text
csgo/addons/sourcemod/configs/core.cfg
```

找到：

```text
"FollowCSGOServerGuidelines"    "yes"
```

改成：

```text
"FollowCSGOServerGuidelines"    "no"
```

保存后重启服务器或切换地图。

也可以在服务器控制台临时执行：

```text
sm config FollowCSGOServerGuidelines no
```

然后确认：

```text
sm config FollowCSGOServerGuidelines
```

应返回：

```text
[SM] Config option "FollowCSGOServerGuidelines" is set to "no".
```

> 如果不改这一项，控制台会出现类似错误：  
> `Cannot set m_iItemIDLow with "FollowCSGOServerGuidelines" option enabled.`  
> 此时插件不会报崩溃，但武器皮肤不会被写入。

### 2. 复制插件文件

将本包的 `package/csgo/` 内容合并到 CS:GO 的 `csgo/` 目录，最终结构：

```text
csgo/
├─ addons/
│  └─ sourcemod/
│     ├─ plugins/
│     │  └─ bot_random_skins.smx
│     └─ configs/
│        └─ bot_random_skins.cfg
└─ cfg/
   └─ sourcemod/
      └─ bot_random_skins.cfg
```

也可以只复制这两个文件：

- `addons/sourcemod/plugins/bot_random_skins.smx`
- `addons/sourcemod/configs/bot_random_skins.cfg`

`cfg/sourcemod/bot_random_skins.cfg` 是可选默认配置；插件首次运行也会自动生成。

### 3. 启动本地服务器

专用服务器示例：

```bat
srcds.exe -game csgo -console -usercon +game_type 0 +game_mode 1 +map de_dust2 +sv_lan 1
```

或者使用 CS:GO Legacy 客户端开本地房间。若在客户端本地服务器加载 SourceMod，通常需要加启动参数：

```text
-insecure -console
```

> `-insecure` 会关闭 VAC 安全验证，只建议用于本地/私人服务器。

### 4. 验证

控制台执行：

```text
sm plugins list
```

应能看到：

```text
Bot Random Weapon Skins 1.4.2
```

一键开启全部功能（等价于把四个 ConVar 设为 `1`，并立即应用当前参与者）：

```text
sm_botskins_all
```

也可以显式写：

```text
sm_botskins_all 1
```

关闭全部功能：

```text
sm_botskins_all 0
```

检查 bot 是否已经安排皮肤：

```text
sm_botskins_bot_check
```

该命令会扫描所有 bot，对没有 loadout 的 bot 生成一套，并补齐尚未写入皮肤的武器/刀/手套；已经完整的 bot 不会被重新随机。

添加机器人：

```text
bot_add
bot_add_ct
```

每次 `bot_add` 新加入的 bot 都会得到一套新的固定 loadout；之后同一地图内不会随回合重随。

等机器人出生/买枪后观察，或强制重随一次：

```text
sm_botskins
```

本地玩家查看自己当前手持武器的数据：

```text
sm_botskins_inspect
```

---

## 命令

| 命令 | 权限 | 说明 |
|---|---|---|
| `sm_botskins_all` | `ADMFLAG_GENERIC`（b） | 一键开启玩家随机、手套、刀、bot 武器型号选择，并立即应用 |
| `sm_botskins_all 0` | `ADMFLAG_GENERIC`（b） | 一键关闭以上四项（不会移除已经生成的外观） |
| `sm_botskins_bot_check` | `ADMFLAG_GENERIC`（b） | 检查所有 bot，给未分配 skin 的 bot 分配 loadout，并补齐缺失的皮肤 |
| `sm_botskins` | `ADMFLAG_GENERIC`（b） | 重新随机所有参与者（bot + 玩家）的 loadout |
| `sm_botskins <name>` | `ADMFLAG_GENERIC`（b） | 只重随指定 bot 或玩家 |
| `sm_botskins_inspect [name]` | 所有人 | 显示自己或指定参与者当前武器的 def / paint / wear / seed / item ID |
| `sm_botskins_pickup` | 所有人 | 拾取 300 单位内最近的地面刀，作为 E 拾取失败时的备用方式 |
| `!swap` / `sm_swap` | 所有人 | 玩家切换自己的音乐盒；服务端控制台用 `swap <玩家>` 指定目标 |
| `sm_botskins_reload` | `ADMFLAG_ROOT`（z） | 重新读取皮肤配置，下一次出生重新分配 |
| `sm_botskins_debug [0\|1]` | 所有人 | 切换自己的调试输出（默认关闭）。开启后检视键的结果会显示在对话栏，并打印一次插件版本与状态；服务器控制台执行则直接打印状态 |

本地单机测试时，可以把 SteamID 写入：

```text
csgo/addons/sourcemod/configs/admins_simple.ini
```

例如：

```text
"STEAM_1:0:12345678" "99:z"
```

或者直接在服务器控制台执行命令（服务器控制台默认拥有 root 权限）。

---

## 控制变量

配置文件：`cfg/sourcemod/bot_random_skins.cfg`

| ConVar | 默认值 | 说明 |
|---|---|---|
| `sm_botskins_enabled` | `1` | `0` 关闭自动 loadout；`1` 开启 |
| `sm_botskins_skin_mode` | `1` | `1` 只用武器自己的列表；`2` 使用全局皮肤模板池 |
| `sm_botskins_gni` | `0` | 实验性 DHooks GiveNamedItem 分支；默认关闭以防竞技模式崩溃 |
| `sm_botskins_players` | `1` | 是否也处理本地玩家，`0` 只处理 bot |
| `sm_botskins_knives` | `1` | 是否随机刀型和刀皮肤 |
| `sm_botskins_gloves` | `1` | 是否随机手套 |
| `sm_botskins_music` | `1` | 是否随机音乐盒 |
| `sm_botskins_bot_weapon_choice` | `1` | bot 是否在 USP-S/P2000、M4A4/M4A1-S 中选择偏好型号 |
| `sm_botskins_player_usp` | `1` | 强制玩家出生时使用 USP-S 消音版，替换 P2000 |
| `sm_botskins_agent_chance` | `30.0` | bot 获得对应阵营探员模型的概率（百分比，`0` 关闭） |
| `sm_botskins_stattrak_chance` | `0.0` | StatTrak 概率；默认 0，初始/生成/购买武器都不带 StatTrak |
| `sm_botskins_stattrak_min_kills` | `0` | StatTrak 最小击杀数 |
| `sm_botskins_stattrak_max_kills` | `250` | StatTrak 最大击杀数 |
| `sm_botskins_notify` | `1` | 管理员重随后是否回复提示 |
| `sm_botskins_inspect_skin` | `0` | 检视键是否为手上未带皮肤的武器套用已分配皮肤；默认关闭，设为 `1` 才启用 |

> `sm_botskins` 重随会立刻生成新 loadout；正常游戏过程中不会因为回合切换而重随。

运行时也可以直接改：

```text
sm_botskins_enabled 1
sm_botskins_stattrak_chance 0
```

### 磨损档位

磨损不再用 min/max 均匀随机，而是固定区间加权：

| 档位 | 区间 | 权重 |
|---|---|---:|
| 崭新出厂 | `[0, 0.07)` | 5 |
| 略有磨损 | `[0.07, 0.15)` | 5 |
| 久经沙场 | `[0.15, 0.38)` | 5 |
| 破损不堪 | `[0.38, 0.45)` | 3 |
| 战痕累累 | `[0.45, 1)` | 2 |

即每 20 次约：

```text
崭新 5 次 / 略磨 5 次 / 久经 5 次 / 破损 3 次 / 战痕 2 次
```

区间内仍随机生成具体磨损值。

---

## 皮肤模式

```text
sm_botskins_skin_mode 1
```

默认模式，严格按武器自己的列表：

- M4A4 只使用 M4A4 皮肤
- M4A1-S 只使用 M4A1-S 皮肤
- USP-S 只使用 USP-S 皮肤
- P2000 只使用 P2000 皮肤
- 刀只使用对应刀型的皮肤
- 手套只使用对应手套模型的皮肤

```text
sm_botskins_skin_mode 2
```

全局模板模式：

- 枪械和刀具从全部枪/刀模板中随机
- 手套从全部手套模板中随机
- 允许出现跨型号皮肤，例如 M4A4 使用 AK-47 的模板

修改模式后执行：

```text
sm_botskins
```

重新分配 loadout。模式 1 为默认值。

---

## 初始手枪

初始手枪不是购买菜单给的，而是引擎在 `player_spawn` 时直接创建：

- T：`weapon_glock`
- CT：`weapon_usp_silencer` 或 `weapon_hkp2000`

插件会在出生后 0.75 秒再次检查副武器槽，并强制应用该参与者已分配的手枪皮肤。  
因此 T 方 Glock 和 CT 方 USP/P2000 都会走同一条补皮路径，不依赖购买菜单。

默认 `sm_botskins_stattrak_chance 0.0`：初始手枪、生成武器和购买武器都不会带 StatTrak。

## GiveNamedItem 分支（1.4.2，默认关闭）

> 1.4.0 的 DHooks 分支在部分 CS:GO Legacy 竞技模式服务器上会导致崩溃。
> 1.4.2 默认关闭该分支，使用原有 `item_purchase` / `SpawnPost` / 5 秒 / 20 秒路径。
> 需要测试时再开启：`sm_botskins_gni 1`。
>
> 1.4.2 同时修复了普通玩家被套用 bot 默认探员模型的问题；现在探员模型只作用于 bot/接管中的 bot。

该实验分支使用 SourceMod 自带的 DHooks，不再只依赖购买后的重试。

```text
CCSPlayer::GiveNamedItem
→ pre-hook 捕获 classname
→ 原函数创建武器实体
→ post-hook 立即写入 fallback 皮肤
→ 客户端装备前已完成
```

使用的 gamedata：

```text
sdktools.games -> Offsets -> GiveNamedItem
```

CS:GO Windows 当前偏移为 `458`，SourceMod 的 `sdktools.games/engine.csgo.txt` 已包含。

说明：

- 这是**实体创建后、装备前**写入，不是修改购买菜单图标。
- 不修改 `CEconItemView` 内存，因为合成随机皮肤没有稳定的 CEconItemView 属性偏移；强行改内存容易导致崩溃。
- 如果 DHooks 加载失败，插件会自动回退到原来的 `item_purchase` + `SpawnPost` + 5/20 秒扫描路径。

### 是否需要安装 PTaH

v1.4.2 使用的是 **SourceMod 自带 DHooks**，不是 PTaH。

所以当前版本：

```text
PTaH 不是必需依赖
```

必须存在的是 SourceMod 自带的：

```text
addons/sourcemod/extensions/dhooks.ext.dll
addons/sourcemod/gamedata/sdktools.games/engine.csgo.txt
```

验证：

```text
sm_botskins_debug
```

显示：

```text
gni=1
```

就说明 DHooks 的 `GiveNamedItem` 已加载。

如果你希望后续使用 **PTaH 的 CEconItemView pre-hook**，才需要安装：

```text
addons/sourcemod/extensions/PTaH.ext.2.csgo.dll
addons/sourcemod/gamedata/PTaH.games.txt
addons/sourcemod/scripting/include/PTaH.inc
```

下载：

- [PTaH Releases](https://github.com/komashchenko/PTaH/releases)

安装后重启服务器，用：

```text
sm exts list
```

确认 PTaH 已加载。

但要注意：PTaH 的 `GiveNamedItemPre` 只能修改传入的 `CEconItemView`；购买菜单很多情况下传入的是 `NULL`，无法在实体创建前写 fallback。因此 v1.4.2 仍保留 DHooks post 路径作为主实现。

## 购买流程

CS:GO 原生购买菜单的工作方式：

1. 菜单只显示武器原版图标
2. 点击购买后，服务器创建 `weapon_*` 实体
3. 服务端触发 `item_purchase`
4. 插件读取事件里的 classname
5. 在玩家 `m_hMyWeapons` 中找到该武器
6. 写入 fallback 皮肤、磨损、模板和物品 ID

所以：

- 购买菜单里不可能预览随机皮肤
- 购买后皮肤是由插件在武器实体上写入的
- 如果购买本身成功但武器没有皮肤，问题在实体写入/属性，不在菜单

如果要做“带皮肤预览”的购买界面，只能做独立的 `sm_shop` 菜单或自定义 Scaleform/HTML 购买界面，不能改原生购买菜单。

### 为什么经济模式后面买的主武器会没皮肤

CS:GO 在重复购买同一种武器时，可能不会创建全新实体，而是复用/续用已有武器实体。  
如果旧实体上还留着上一轮的 `m_nFallbackPaintKit`，旧的“只补无涂装”逻辑会认为它已经有皮肤而跳过。

当前购买路径会强制应用：

- `item_purchase` 找到购买武器后强制写入当前参与者的皮肤
- `weapon_* SpawnPost` 对 bot 创建的武器也强制应用
- owner 还没设置时最多重试 5 次，总窗口约 0.85 秒
- 5 秒/20 秒兜底仍然保留

这样前两次购买和之后重复购买同一种主武器都会重新套用该参与者自己的皮肤。

已对照成熟武器皮肤插件（Franug Weapon Paints 等）确认：

- 购买后原生武器确实是无涂装实体
- 不需要改购买菜单
- 关键是写入 `m_iItemIDLow = -1`、`m_iItemIDHigh = 0`、`m_iAccountID = 0`
- 之前使用自增的高位 item ID，会让客户端找不到对应物品，从而忽略 fallback 皮肤；这是“paint 有值但游戏里无皮肤”的原因之一

---

## 皮肤配置

文件：`addons/sourcemod/configs/bot_random_skins.cfg`

格式：

```text
"BotRandomSkins"
{
    "weapon_ak47"
    {
        "skins" "282 44 180 302 474 600 639 675 801"
    }

    "weapon_awp"
    {
        "skins" "344 279 475 259 51 446 640 838"
    }
}
```

- 每个节名是武器的 entity classname。
- `skins` 是一组空格分隔的 CS:GO paint kit ID。
- 随机时会从该武器**自己的 classname 列表**里抽一个，不会把 AK 的皮肤套到 AWP 上，也不会把枪皮套到刀上。
- 应用皮肤前会按当前武器的完整 classname 重新查找对应列表，不依赖缓存索引，避免换枪/换型号时拿错列表。
- 写入前会再次检查该 paint ID 是否真的在当前武器自己的列表中；不在则从同一个列表重新抽一个。补充皮肤也不会跨列表。
- 已包含 34 类常用枪械，包括 AK-47、M4A4、M4A1-S、AWP、沙鹰、格洛克、USP-S、P250、MP9、Galil、SG553、AUG、FAMAS、SSG08、SCAR-20、G3SG1、M249、Negev、霰弹枪和微冲等。
- 还包含 19 类刀具的刀皮肤列表；插件会随机选择刀型，再从对应刀型的列表抽皮肤。
- 手套的模型和 48 个皮肤 ID 内置在插件中，不需要在 `bot_random_skins.cfg` 里配置。
- 想减少某些皮肤，直接从列表删除对应 ID；想增加就加入合法 paint kit ID。

修改配置后执行：

```text
sm_botskins_reload
sm_botskins
```

不需要重新编译插件。

---

## 工作原理（简要）

首次出生时，插件为该参与者随机生成一份 loadout 并保存在内存中：

- 每个枪械 class 对应一个皮肤 ID、磨损、seed、StatTrak 数据
- 一个随机刀型定义索引（`m_iItemDefinitionIndex`）和对应刀皮肤数据

同一张地图内重生不会重新随机，只是再次应用这份数据。

写入武器时设置：

```text
m_iItemIDLow        = -1
m_iItemIDHigh       = 0
m_iAccountID        = 0
m_bInitialized      = 1
m_nFallbackPaintKit = 皮肤 ID
m_flFallbackWear    = 磨损
m_nFallbackSeed     = 模板
m_nFallbackStatTrak = -1（默认关闭；概率 >0 时才写入击杀数）
m_iEntityQuality    = 3（刀）/ 0（普通枪）/ 9（StatTrak 枪）
```

刀还会额外修改：

```text
m_iItemDefinitionIndex = 随机刀型（500/503/505/.../525）
```

手套使用 `wearable_item` 实体：

```text
m_iItemDefinitionIndex = 手套模型（5027/5030/.../5035）
m_nFallbackPaintKit    = 手套皮肤（10006...10064）
m_flFallbackWear       = 随机磨损
m_nFallbackSeed        = 随机模板
m_iItemIDLow           = 2048
```

刷新手套时会枚举删除 `m_hMyWearables` 中全部引用的 wearable，再清理其他残留手套实体并创建新模型；出生后 0.75 秒还会再应用一次，处理引擎延迟创建的原始手套。

bot 还会记录自己的偏好武器型号：

```text
USP-S（61） / P2000（32）
M4A4（16） / M4A1-S（60）
```

购买到对应槽位时，如果型号与偏好不一致，插件会替换成偏好型号并应用对应皮肤；已经带皮肤的掉落武器不会被替换。

这些是武器/饰品实体上的 fallback 外观字段。武器掉落时实体不会重建，所以本地玩家捡起后仍然读取同一组数据。

另外，插件会按武器实体引用缓存 bot 武器的数据；如果引擎在“bot → 玩家”转移时清空了 fallback 字段，玩家装备该武器时会自动恢复同一套皮肤、磨损和模板。

### 刀具不再重建实体（1.2.18）

以前插件会删掉默认 `weapon_knife` / `weapon_knife_t`，再 `GivePlayerItem` 一个 `weapon_knife_*`（例如 `weapon_knife_karambit`）。在 CS:GO 里这个新实体不会进入背包，而是**直接掉在玩家脚下**，于是出生后刀也拿不出来、按 `3` 没反应、地面刀也捡不起来。

现在改为**保留引擎给的原生刀实体**，只写入外观字段：

- `m_iItemDefinitionIndex` 改成随机刀型（500/503/505/.../525）；
- 客户端根据物品定义索引选择刀模型和皮肤（`items_game.txt` 里的 `model_player` / `model_world`），所以第一人称、第三人称和 HUD 名称都会变成对应刀型；
- `WeaponEquip` hook 里会在刀被绘制前同步写入索引，出生时第一次拿出刀就是随机刀型；
- 生命值/死亡掉落、`+use` 拾取都使用原生刀类（`weapon_knife` / `weapon_knife_t`），保证引擎一定把它放进刀槽。

枪械型号替换（USP-S / P2000、M4A4 / M4A1-S）仍然使用“删除旧实体 + 给新实体”，并保留延迟重新装备逻辑：

- 替换前记录被替换的武器是不是当前手持武器；
- 新实体创建后延迟 0.05 秒再装备，等客户端收到新实体；
- 被替换的是手持武器时强制装备替换后的实体；否则只在没有有效手持武器时才装备；
- 替换后如果参与者手上没有可用武器，会从主武器 / 副武器 / 刀里重新选一把装备，避免 bot 空手无法开火；
- 所有写入皮肤的武器都会设置 `m_bInitialized = 1`，是完整物品。

### 性能说明

旧版本的主要开销来自：

- 每 5 秒扫描所有 bot 的所有武器
- 每回合多个全量扫描定时器
- `WeaponEquip` 的 pre/post 两个回调重复执行

旧的循环扫描已移除，当前策略为：

- 每张地图只为每个参与者随机一次
- 回合开始时如果参与者本回合存活，完全跳过刷新，保留上一回合的武器和刀具
- 出生时只扫描该参与者自己的 `m_hMyWeapons`
- 装备时只处理被装备的那一把武器
- 全量扫描只保留每回合开始后 5 秒和 20 秒各一次
- 没有周期性全局循环扫描
- 购买路径只在 `item_purchase` 后做一次短重试
- 出生应用使用一个队列，每 0.10 秒处理一个客户端，避免整队同时写大量网络属性
- 手套在出生队列和出生后 0.75 秒二次检查时应用；手动重随也会刷新。每次创建前遍历并删除旧 wearable，避免引擎延迟生成的原始手套重叠

---

## 第三人称与刀具拾取

- 插件不再修改武器的 `m_hWeaponWorldModel`；在 CS:GO Legacy 上改它会导致观察者丢失第三人称手臂/枪模型。
- 玩家装备武器时同时挂两个 client hook：`WeaponEquip`（装备前，只用于刀，写入物品定义索引）和 `WeaponEquipPost`（装备后同帧写入皮肤）。皮肤必须在装备的同帧写完，晚一帧写入时客户端已经建好模型，会出现“服务器有皮肤、画面无涂装”。
- `WeaponEquip` 是 **client hook**，现在挂到玩家实体上，而不是武器实体；这解决了所有武器都报 `Hook type not valid for this type of entity` 的问题。
- 刀具不依赖武器 hook，出生队列会处理；玩家也可以用 `+use` 靠近地面刀具手动拾取。
- 插件会把 `mp_drop_knife_enable` 设为 `1`，并在 bot 死亡时创建一个带原外观的地面刀实体（不依赖游戏原生刀掉落）。
- 玩家靠近地面刀具按 `+use`（默认 E）即可手动拾取；CS:GO 原生刀拾取不可靠时使用这条路径。
- 如果 E 没有反应，使用 `sm_botskins_pickup` 拾取 300 单位内最近的地面刀。
- 玩家拾起已经带皮肤的 bot 刀时，优先保留该刀的原有皮肤和刀型，不会被玩家自己的 loadout 覆盖。

---

## 印花说明

当前版本 **未包含武器印花系统**。

CS:GO 的印花不是普通的 `m_nStickerID` netprop，而是写在武器的 `CEconItemView` 动态属性里；需要额外的 gamedata / SDKCall / 内存属性操作，普通 SourceMod 的 `SetEntProp` 无法安全实现。强行写入容易导致服务器崩溃或客户端材质错误。

音乐盒已经实现；印花如果需要，需要单独做扩展版本。

---

## 兼容性 / 限制

- 仅支持 **CS:GO**，不支持 CS2。
- 需要 SourceMod 1.11 或更高版本；包内 `.smx` 使用 SourceMod 1.11 编译器生成，向上兼容 1.12 / 1.13。
- 参与者必须实际持有武器才会被处理；不会凭空生成枪。
- 刀会修改刀型（`m_iItemDefinitionIndex`），请确认使用的 CS:GO Legacy 版本包含对应刀型；非常老的版本可能没有新刀。
- 手套使用 `wearable_item`；本地玩家通常可见。bot 的第三人称手套是否显示取决于模型/客户端，不影响 bot 的刀和武器皮肤。
- bot 武器型号替换只处理 USP-S/P2000 和 M4A4/M4A1-S；已经带皮肤的武器不会被替换。
- 玩家接管 bot（`m_bIsControllingBot`）时，插件完全跳过刀处理，不换刀；已有的武器/手套/探员外观也会保留。
- 正常出生/回合开始应用时也只补“没有皮肤”的武器；已经带皮肤的枪不会被重写。
- 刀皮肤不重建实体：插件直接修改原生刀实体的 `m_iItemDefinitionIndex`，请确认使用的 CS:GO Legacy 版本包含对应刀型。
- 为了避免部分客户端提示 `Failed to set custom material`，随机刀池暂时排除了 `knife_gut`、`knife_outdoor`、`knife_canis`，其余 16 种刀型正常参与随机。
- 电击枪、C4、投掷物不处理。
- 正常购买/捡枪时，如果武器已经带有皮肤，插件不会覆盖；重生时会强制应用该参与者自己的固定 loadout。
- 皮肤 ID 来自 CS:GO 物品数据；如果使用非常老的 CS:GO 版本，较新的 ID/刀型可能不存在，可从配置里删掉高编号。
- 本地服务器推荐使用专用服务器；官方匹配/受 VAC 保护的服务器不能加载此插件。

---

## 常见问题

### `sm plugins list` 里没有插件

依次检查：

1. MetaMod 是否加载：`meta list`
2. SourceMod 是否加载：`sm version`
3. `.smx` 是否在 `csgo/addons/sourcemod/plugins/`
4. 服务端位数与 SourceMod 版本是否匹配
5. 控制台是否有 SourceMod 报错（`addons/sourcemod/logs/`）

### 参与者武器还是默认皮肤

- 确认 `sm_botskins_enabled` 为 `1`
- 本地玩家不生效时确认 `sm_botskins_players` 为 `1`
- 刀不生效时确认 `sm_botskins_knives` 为 `1`
- 参与者要实际出生/买枪/捡枪；用 `sm_botskins` 强制重随
- 查看服务器控制台是否有 `[BotSkins]` 开头的错误
- 确认 `bot_random_skins.cfg` 在 `addons/sourcemod/configs/`
- 确认 `FollowCSGOServerGuidelines` 已设为 `no`

### 控制台堆栈显示 `C:\DeepSeek\...`

这是 SourcePawn 编译时写入的调试源码路径，不是服务器真的去访问该目录。  
不影响运行；如果不想看到该路径，可以在一台路径中立的机器上从源码重新编译，或编译前去掉调试信息。

### 出生后按 3 拿不出刀 / 无法切换到武器

1.2.18 起插件不再删除/重建刀实体，而是在引擎给的原生 `weapon_knife` / `weapon_knife_t` 上写入随机刀型的 `m_iItemDefinitionIndex`，刀始终留在刀槽里，不会掉到地上。如果仍然出现：

1. 确认 `sm plugins list` 显示 `Bot Random Weapon Skins 1.4.2` 或更高。
2. 执行 `sm_botskins` 强制重随一次，观察是否恢复。
3. 查看服务器控制台是否有以 `[BotSkins]` 开头的报错。

如果之前用旧版本测试过，地图上可能还留着旧的 `weapon_knife_*` 地面刀实体，换图后即可消失。

### 玩家捡起后皮肤消失

先执行 `sm_botskins_inspect` 查看当前武器的 `paint / wear / seed / item`：

- `paint=0`：说明武器 fallback 数据被清空，检查是否被其他皮肤插件覆盖。
- `paint>0` 但客户端还是默认：确认客户端是 CS:GO Legacy，而不是 CS2；并确认没有其他插件在捡起时重设武器属性。

本插件已对“捡起时 fallback 被清空”的情况做了恢复处理，但如果有其他插件同时修改同一把武器，仍可能被覆盖。

---

## 从源码编译

源码：

```text
addons/sourcemod/scripting/bot_random_skins.sp
```

使用 SourceMod 自带的编译器：

```bat
spcomp64.exe -i "addons/sourcemod/scripting/include" ^
  -o "addons/sourcemod/plugins/bot_random_skins.smx" ^
  "addons/sourcemod/scripting/bot_random_skins.sp"
```

---

## 文件说明

```text
addons/sourcemod/plugins/bot_random_skins.smx     编译好的插件
addons/sourcemod/configs/bot_random_skins.cfg     皮肤 ID 配置
addons/sourcemod/scripting/bot_random_skins.sp    源码
cfg/sourcemod/bot_random_skins.cfg                默认 ConVar 配置
DEVELOPMENT.md                                    开发文档（架构、流程、版本记录）
```

皮肤 ID 表参考 CS:GO 物品 schema 及公开的 kgns/weapons 配置整理；代码使用 MIT 许可。
