# CS:GO Legacy Bot Skin Plugin — 开发文档

- 插件名：`Bot Random Weapon Skins`
- 当前版本：`1.5.1`
- 游戏：CS:GO Legacy（旧版 CS:GO，不是 CS2）
- 平台：Windows 专用服务器 / Windows 客户端本地服务器
- 开发语言：SourcePawn
- 运行时：SourceMod 1.11+ / MetaMod:Source
- 源码：`scripting/bot_random_skins.sp`
- 发布包：`dist/csgo-bot-skins.zip`

---

## 1. 项目目标

为本地 CS:GO Legacy 服务器中的每个参与者（bot 和本地玩家）生成一套固定的随机外观：

- 枪械皮肤、磨损、模板 seed
- 随机刀型、刀皮肤、磨损、模板
- 随机手套模型、手套皮肤、磨损、模板
- bot 对应阵营的探员模型（按概率）
- bot 在 USP-S/P2000、M4A4/M4A1-S 中选择偏好型号
- 玩家出生强制使用 USP-S（可配置）

外观在一个地图内固定，不随回合重新随机；死亡重生后继续使用同一套。

---

## 2. 运行环境

### 必需组件

```text
MetaMod:Source
SourceMod 1.11 或更高
CS:GO Legacy 专用服务器或本地 listen server
```

### 重要 SourceMod 配置

`addons/sourcemod/configs/core.cfg`：

```text
"FollowCSGOServerGuidelines"    "no"
```

必须关闭该选项，否则 SourceMod 会阻止：

```text
m_iItemIDLow
```

并产生：

```text
Cannot set m_iItemIDLow with "FollowCSGOServerGuidelines" option enabled.
```

### 刀具相关

插件会自动尝试设置：

```text
mp_drop_knife_enable 1
```

用于本地刀具掉落/拾取。玩家也可以使用：

```text
sm_botskins_pickup
```

强制拾取附近地面刀。

---

## 3. 文件结构

```text
csgo-bot-skins/
├─ README.md                         用户安装/命令文档
├─ DEVELOPMENT.md                    本开发文档
├─ LICENSE                           MIT
├─ build.ps1                         本地编译脚本
├─ scripting/
│  └─ bot_random_skins.sp            插件源码
├─ plugins/
│  └─ bot_random_skins.smx           编译产物
├─ configs/
│  └─ bot_random_skins.cfg           武器/刀皮肤 ID 配置
├─ cfg/sourcemod/
│  └─ bot_random_skins.cfg           ConVar 默认配置
└─ dist/
   └─ csgo-bot-skins.zip             可直接安装的发布包
```

压缩包内结构：

```text
csgo/
├─ addons/sourcemod/plugins/bot_random_skins.smx
├─ addons/sourcemod/configs/bot_random_skins.cfg
├─ addons/sourcemod/scripting/bot_random_skins.sp
└─ cfg/sourcemod/bot_random_skins.cfg
```

---

## 4. 核心数据结构

### 4.1 皮肤列表

```text
StringMap g_hSkins
```

结构：

```text
weapon classname -> ArrayList of paint kit ids
```

例如：

```text
weapon_ak47 -> [282, 44, 180, ...]
weapon_deagle -> [37, 61, 185, ...]
weapon_knife_karambit -> [5, 12, 38, ...]
```

每种武器只从自己的 classname 列表抽取皮肤，避免跨武器错配。

### 4.2 每客户端固定 loadout

```text
bool  g_bAssigned[MAXPLAYERS + 1]
bool  g_bBotProfile[MAXPLAYERS + 1]

int   g_iPaint[MAXPLAYERS + 1][MAX_WEAPON_CLASSES]
float g_fWear[MAXPLAYERS + 1][MAX_WEAPON_CLASSES]
int   g_iSeed[MAXPLAYERS + 1][MAX_WEAPON_CLASSES]
bool  g_bStatTrak[MAXPLAYERS + 1][MAX_WEAPON_CLASSES]
int   g_iKills[MAXPLAYERS + 1][MAX_WEAPON_CLASSES]
```

刀：

```text
int   g_iKnifeDef[MAXPLAYERS + 1]
char  g_KnifeClass[MAXPLAYERS + 1][64]
int   g_iKnifePaint[MAXPLAYERS + 1]
float g_fKnifeWear[MAXPLAYERS + 1]
int   g_iKnifeSeed[MAXPLAYERS + 1]
bool  g_bKnifeStatTrak[MAXPLAYERS + 1]
int   g_iKnifeKills[MAXPLAYERS + 1]
```

手套：

```text
int   g_iGloveModel[MAXPLAYERS + 1]
int   g_iGloveSkin[MAXPLAYERS + 1]
float g_fGloveWear[MAXPLAYERS + 1]
int   g_iGloveSeed[MAXPLAYERS + 1]
```

探员：

```text
char  g_AgentModel[MAXPLAYERS + 1][PLATFORM_MAX_PATH]
bool  g_bAgentRolled[MAXPLAYERS + 1]
```

### 4.3 武器实体缓存

用于 bot 武器掉落、被玩家拾取时恢复 fallback 数据：

```text
g_iCacheRef[weapon index]
g_iCachePaint
g_fCacheWear
g_iCacheSeed
g_bCacheStatTrak
g_iCacheKills
```

通过 `EntIndexToEntRef` 检查实体索引是否被复用。

---

## 5. 生命周期与应用管线

### 5.1 插件启动

`OnPluginStart`：

1. 初始化 `StringMap`
2. 创建全部 ConVar
3. `AutoExecConfig(true, "bot_random_skins")`
4. 注册事件
5. 注册命令
6. `LoadSkins()`

### 5.2 地图开始

`OnMapStart`：

- 重置 `m_iItemIDHigh`
- 清空武器缓存
- 清空应用队列
- 预缓存全部探员模型
- 设置 `mp_drop_knife_enable`
- 清除所有客户端 loadout

`OnConfigsExecuted`：

- 对已经在游戏中的客户端补分配 loadout
- 为主 client 挂 `WeaponEquip` hook

### 5.3 客户端连接 / bot_add

`OnClientPutInServer`：

- 清理旧 profile
- 重置队列/hook 状态
- 挂 `SDKHook(client, SDKHook_WeaponEquip, ...)`（刀，装备前）与 `SDKHook(client, SDKHook_WeaponEquipPost, ...)`（皮肤，装备后同帧）
- 如果是 bot 且允许处理：立即 `AssignLoadout`
- 0.75 秒后 `Timer_EnsureBotLoadout` 兜底

`OnEntityCreated` 检测到 `player` 实体时也会启动一个 0.75 秒的 bot 兜底检查。  
两者都有 `g_bAssigned` 检查，不会重复随机。

### 5.4 回合开始

`Event_RoundStart`：

1. 遍历所有可处理客户端
2. 如果客户端**存活**：直接跳过，不刷新武器/刀
3. 如果未分配 loadout：分配
4. 加入应用队列

这个逻辑保证：

- 存活玩家保留上一回合武器
- 死亡玩家/新回合出生玩家会重新应用原 loadout
- 不会在回合开始同一帧刷全部玩家

### 5.5 出生

`Event_PlayerSpawn`：

- 如果未分配：`AssignLoadout`
- 如果是 bot：`AssignAgentIfNeeded`
- `QueueLoadoutApplication`

队列：

```text
每 0.10 秒处理一个客户端
```

处理内容：

1. `EnsurePlayerUSP`
2. `ApplyLoadoutToClient(client, false)`
3. `ApplyGloves`
4. `ApplyAgentModel`

队列避免整队同时写大量网络属性。

### 5.6 购买与装备

- `CCSPlayer::GiveNamedItem`：实验性 DHooks pre/post（`sm_botskins_gni 1` 开启；1.4.2 默认关闭，避免竞技模式崩溃）
- `item_purchase`：DHooks 不可用时的备用路径；0.05 秒后按 classname 找武器，失败每 0.15 秒重试
- `weapon_* SpawnPost`：0.10 秒检查 owner，最多重试 5 次
- `SDKHook_WeaponEquip`（client，装备前）：只写刀的 `m_iItemDefinitionIndex`，必须早于绘制
- `SDKHook_WeaponEquipPost`（client，装备后同帧）：写枪械 fallback 皮肤；晚一帧写客户端已经建好模型，会出现“服务器有皮肤、画面无涂装”
- 回合开始 5 秒：只补无涂装/无效 paint 的武器
- 回合开始 20 秒：再做一次强制扫描，覆盖经济模式后段购买的武器

5 秒/20 秒补皮的设计目的：

- 原生购买菜单不能预览自定义皮肤，购买后需要等武器进入 `m_hMyWeapons`
- 5 秒扫描发生在购买窗口前段，20 秒扫描负责后段购买和重复购买
- 只有 5 秒扫描保留“已有有效皮肤不覆盖”；20 秒扫描强制套用当前参与者皮肤

应用时会再次检查武器当前 classname，并从对应皮肤列表取皮肤。

### 5.7 存活玩家/回合切换

`Event_RoundStart` 对存活玩家跳过刷新。  
购买新武器、拾取新武器仍会正常应用；只有“回合开始刷新”被禁止。

---

## 6. 武器皮肤写入

核心函数：

```text
ApplySkin()
ApplyProfileToWeapon()
```

写入字段：

| 字段 | 用途 |
|---|---|
| `m_iItemIDLow` | fallback 物品 ID 低位，固定 `-1` |
| `m_iItemIDHigh` | fallback 物品 ID 高位，固定 `0` |
| `m_iAccountID` | 固定 `0`，避免客户端查找不存在的库存物品 |
| `m_bInitialized` | 固定 `1`，让武器成为完整物品 |
| `m_nFallbackPaintKit` | 皮肤 ID |
| `m_flFallbackWear` | 磨损 |
| `m_nFallbackSeed` | 模板 seed |
| `m_nFallbackStatTrak` | 默认 `-1`；StatTrak 概率为 0 时强制 `-1` |
| `m_iEntityQuality` | 默认枪 `0`、刀 `3`；只有 StatTrak 时枪为 `9` |
| `m_hOwnerEntity` | 当前拥有者 |
| `m_hPrevOwner` | `-1` |

不再修改 `m_hWeaponWorldModel`。在 CS:GO Legacy 上改它会导致观察者丢失第三人称手臂/枪模型。

---

## 7. 刀具系统

### 7.1 随机刀型

当前随机池 16 种：

```text
bayonet
classic
flip
karambit
m9 bayonet
huntsman
falchion
bowie
butterfly
shadow daggers
paracord
ursus
navaja
stiletto
talon
skeleton
```

因客户端材质兼容问题，以下三种暂不进入随机池：

```text
knife_gut
knife_outdoor
knife_canis
```

配置文件中仍保留它们的皮肤列表，方便后续恢复。

### 7.2 刀皮肤应用

插件**不重建刀实体**，始终保留引擎给的原生 `weapon_knife` / `weapon_knife_t`，只写入外观字段：

1. 把 `m_iItemDefinitionIndex` 改成随机刀型（500/503/505/.../525）
2. 写入合成物品 ID、皮肤、磨损、模板、品质、`m_bInitialized = 1`
3. `WeaponEquip` hook 里在刀被绘制前同步执行一次，保证出生第一次拿刀就是随机刀型

客户端根据物品定义索引选择模型（`items_game.txt` 的 `model_player` / `model_world`），HUD 名称也来自物品定义，所以原生刀实体也能显示随机刀型和皮肤。

> 1.2.16 及以前的做法是删除默认刀再 `GivePlayerItem` 一个 `weapon_knife_*`。CS:GO 不会把它放进背包，而是掉在玩家脚下，导致“出生生成刀后无法装备和拾取”。1.2.17 改为就地写物品定义索引后问题消失。

### 7.3 刀具掉落

`Event_PlayerDeath` 使用 `EventHookMode_Pre`：

- 获取 bot 当前刀
- 读取外观数据
- 在 bot 死亡位置创建一个独立地面刀实体
- 复制外观
- 移除 bot 原来的刀

这样不依赖休闲模式原生刀掉落。

### 7.4 刀具拾取

两条路径：

1. `OnPlayerRunCmd` 检测 `IN_USE`，扫描 200 单位内地面刀
2. `sm_botskins_pickup` 扫描 300 单位内地面刀

拾取时：

- 删除玩家当前刀
- `GivePlayerItem` **原生刀类**（`weapon_knife` / `weapon_knife_t`），保证进入刀槽
- 复制刀型/皮肤/磨损/模板/StatTrak/品质
- 生成新的合成物品 ID
- 延迟 0.05 秒装备新刀（等客户端收到新实体）
- 删除地面刀实体

---

## 8. 手套系统

使用 `wearable_item`。

刷新流程：

1. 枚举并删除 `m_hMyWearables` 全部元素中引用的旧 wearable
2. 扫描并删除该玩家其他残留的 `wearable_item`（Prop_Data/Prop_Send 的 owner、parent、move-parent）
3. 清空所有 `m_hMyWearables` 元素，并设置 `m_nBody = 1`
4. 创建新的 `wearable_item`
5. 写入模型、皮肤、磨损、模板
6. 设置 parent / owner / move parent 并生成实体

这样即使原始手套只通过数组句柄或 move-parent 关联玩家，也会在新手套生成前清理。

---

## 9. 探员模型

- 只对 bot 生效
- 根据阵营选择 T / CT 模型列表
- 概率由 `sm_botskins_agent_chance` 控制，默认 30%
- `OnMapStart` 预缓存
- 出生队列中 `SetEntityModel`
- 已分配过的 bot 使用 `g_bAgentRolled` 防止每回合反复重摇

---

## 10. bot 武器型号与玩家 USP

### bot 型号

每个 bot 在 loadout 中确定：

```text
USP-S（61） / P2000（32）
M4A4（16） / M4A1-S（60）
```

购买/装备到对应槽位时，如果型号不一致且武器未带皮肤：

- 删除当前武器
- 给予偏好型号
- 应用对应 classname 的皮肤

### 玩家初始 USP

ConVar：

```text
sm_botskins_player_usp 1
```

玩家出生时：

- 如果副武器是 `weapon_hkp2000`
- 且没有皮肤/物品 ID
- 替换为 `weapon_usp_silencer`
- 应用玩家 loadout 中 USP-S 的皮肤

---

## 11. 接管 bot

检测：

```text
m_bIsControllingBot == 1
```

接管时：

- `ApplyKnifeProfile` 直接返回，**不换刀**
- 不替换武器型号
- 不覆盖已有枪皮肤
- 不使用玩家自己的 loadout 覆盖 bot
- 如果当前 profile 仍标记为 bot profile，可继续补齐 bot 自己的外观

> 该功能依赖控制插件设置 `m_bIsControllingBot`。  
> 如果控制插件使用其他属性/命令，需要单独适配。

---

## 12. 命令

| 命令 | 权限 | 说明 |
|---|---|---|
| `sm_botskins` | `ADMFLAG_GENERIC` | 重随所有参与者或指定目标 |
| `sm_botskins_all` | `ADMFLAG_GENERIC` | 一键开启全部功能并应用 |
| `sm_botskins_all 0` | `ADMFLAG_GENERIC` | 关闭全部功能 |
| `sm_botskins_bot_check` | `ADMFLAG_GENERIC` | 给未安排皮肤的 bot 补 loadout/皮肤 |
| `sm_botskins_reload` | `ADMFLAG_ROOT` | 重新读取皮肤配置 |
| `sm_botskins_inspect [name]` | 所有人 | 查看当前武器数据 |
| `sm_botskins_pickup` | 所有人 | 拾取 300 单位内最近地面刀 |
| `!swap` / `sm_swap` | 所有人 | 玩家切换自己的音乐盒，提示显示音乐盒名称；服务端控制台用 `swap <玩家>` 指定目标 |
| `sm_botskins_debug [0\|1]` | 所有人 | 切换自己的检视/调试对话栏输出（默认关闭）；服务器控制台打印完整状态 |

---

## 13. ConVar

| ConVar | 默认 | 说明 |
|---|---|---|
| `sm_botskins_enabled` | `1` | 总开关 |
| `sm_botskins_gni` | `0` | 实验性 DHooks GiveNamedItem 分支；默认关闭 |
| `sm_botskins_players` | `1` | 是否处理玩家 |
| `sm_botskins_knives` | `1` | 是否随机刀 |
| `sm_botskins_gloves` | `1` | 是否随机手套 |
| `sm_botskins_bot_weapon_choice` | `1` | bot 偏好武器型号 |
| `sm_botskins_player_usp` | `1` | 玩家初始强制 USP-S |
| `sm_botskins_agent_chance` | `30.0` | bot 探员模型概率 |
| `sm_botskins_stattrak_chance` | `0.0` | StatTrak 概率；默认 0，初始/生成/购买武器都不带 StatTrak |
| `sm_botskins_stattrak_min_kills` | `0` | 最小击杀数 |
| `sm_botskins_stattrak_max_kills` | `250` | 最大击杀数 |
| `sm_botskins_notify` | `1` | 管理员命令回复 |
| `sm_botskins_inspect_skin` | `0` | 检视键套用皮肤（默认关闭，`TryApplySkinOnInspect` 入口处检查） |

### 磨损档位

磨损按固定区间加权，不再使用 min/max 均匀随机：

| 档位 | 区间 | 权重 |
|---|---|---:|
| 崭新出厂 | `[0, 0.07)` | 5 |
| 略有磨损 | `[0.07, 0.15)` | 5 |
| 久经沙场 | `[0.15, 0.38)` | 5 |
| 破损不堪 | `[0.38, 0.45)` | 3 |
| 战痕累累 | `[0.45, 1)` | 2 |

区间内随机生成具体磨损值。

---

## 13.1 皮肤池模式

- `sm_botskins_skin_mode 1`（默认）：每个 classname 只使用自己的列表。
- `sm_botskins_skin_mode 2`：枪/刀使用全局武器模板并集；手套使用全部手套模板并集。
- 全局并集在 `BuildGlobalSkinPools()` 中构建，自动去重。
- 修改模式后需要 `sm_botskins` 重随 loadout。

---

## 14. 配置格式

文件：

```text
addons/sourcemod/configs/bot_random_skins.cfg
```

格式：

```text
"BotRandomSkins"
{
    "weapon_ak47"
    {
        "skins" "14 44 72 122 170 180 226 282 300 302"
    }

    "weapon_knife_karambit"
    {
        "skins" "5 12 38 40 42 43 44 59 72 77"
    }
}
```

当前配置包含：

- 34 类枪械
- 19 类刀具（随机池实际使用 16 类）
- 枪械/刀具 paint kit ID
- 手套模型与 48 个手套皮肤内置于插件，不需要写进配置

修改配置后：

```text
sm_botskins_reload
sm_botskins
```

`sm_botskins_reload` 只重新读取配置并清空当前 loadout；下一次出生/重随处重新分配。

---

## 15. 性能设计

已移除的旧逻辑：

- 每 5 秒扫描所有 bot
- 每回合多次全量扫描
- `item_purchase` 全局定时器
- `WeaponEquipPost` 重复回调
- 同帧应用全队

当前策略：

- 每个客户端地图内只随机一次
- 出生使用 0.10 秒队列错峰
- 回合开始存活玩家直接跳过
- 购买只处理购买者
- 装备只处理单把武器
- 刀/手套/探员跟随队列处理
- 无周期全局扫描

---

## 16. 编译

需要 SourceMod 自带的 `spcomp64.exe`。

示例：

```bat
spcomp64.exe -i "addons/sourcemod/scripting/include" ^
  -o "addons/sourcemod/plugins/bot_random_skins.smx" ^
  "addons/sourcemod/scripting/bot_random_skins.sp"
```

项目内 `build.ps1`：

```powershell
$env:SOURCEMOD_DIR = "C:\...\addons\sourcemod"
.\build.ps1
```

编译版本记录：

```text
SourcePawn Compiler 1.11.0.6970
```

当前 `.smx` 使用 SourceMod 1.11 编译器构建，目标运行时为 1.11+。

---

## 17. 已知限制/排查

### 控制台显示 `C:\DeepSeek\...`

这是 SourcePawn 编译时写入的调试源码路径，不是服务器实际访问该目录。

### `Hook type not valid for this type of entity`

已通过以下方式修复：

- `WeaponEquip` 挂到 client，不挂 weapon entity
- 不再使用 `WeaponEquipPost`
- 不直接依赖实体创建时挂武器 hook

### 刀具材质错误

如果出现：

```text
Failed to set custom material for 'knife_xxx'
```

说明该刀型/皮肤在当前客户端模型上不兼容。  
当前随机池已排除：

```text
knife_gut
knife_outdoor
knife_canis
```

### bot 没有皮肤

依次检查：

```text
sm_botskins_enabled 1
sm_botskins_bot_check
sm_botskins_inspect <bot>
```

并确认 `FollowCSGOServerGuidelines` 已设为 `no`。

### 刀无法拾取

1. 确认 `mp_drop_knife_enable` 为 `1`
2. 杀死 bot 后查看控制台是否有 `[BotSkins] Dropped ...`
3. 按 E 或执行 `sm_botskins_pickup`
4. 如果命令返回找不到刀，说明地面刀实体未生成/已被清理

### 接管 bot 仍被覆盖

确认控制插件是否设置 `m_bIsControllingBot`。  
如果不设置，需要针对该控制插件增加检测逻辑。

### `cs_bot_patrol_route_waypoint`

这是 bot 导航实体日志，与本插件无关。

---

## 18. 版本记录

| 版本 | 主要内容 |
|---|---|
| 1.0.0 | 初版：bot 随机武器皮肤、磨损、模板、掉落保留 |
| 1.1.0 | 固定每地图 loadout；玩家支持；随机刀；移除全局周期扫描 |
| 1.2.0 | bot_add 处理、bot 型号选择、手套、探员、性能改善 |
| 1.2.1 | `sm_botskins_all` 一键开启 |
| 1.2.x | 刀具材质过滤、刀拾取、bot 控制保留、第三人称同步等修复 |
| 1.2.9 | 接管 bot 时完全跳过换刀 |
| 1.2.10 | 按完整 classname 精确匹配皮肤列表 |
| 1.2.11 | 排除会触发材质错误的三种刀 |
| 1.2.12 | 回合开始存活玩家不刷新武器 |
| 1.2.13 | bot 死亡生成独立地面刀实体 |
| 1.2.14 | `sm_botskins_pickup`、掉刀兜底、拾取范围扩大 |
| 1.2.15 | 手套刷新时彻底删除旧模型并延迟加载新模型 |
| 1.2.16 | 替换枪械实体后延迟重新装备，并设置 `m_bInitialized` |
| 1.2.17 | 刀改为就地写 `m_iItemDefinitionIndex`，不再 `GivePlayerItem` 刀实体，修复出生后刀无法装备/拾取 |
| 1.2.18 | 购买/装备延迟应用；T Glock 延迟补皮肤；接管 bot 时重新应用 bot profile；README 增加 `-insecure` 启动项说明 |
| 1.3.0 | 增加皮肤模式 1（本武器列表）/ 2（全局模板池） |
| 1.3.1 | `item_purchase` 后按 classname 补皮并重试 |
| 1.3.2 | `IsBotController` 只读 `Prop_Send`，避免普通玩家被误判 |
| 1.3.3 | fallback 物品 ID 改为 low=-1/high=0/account=0；bot 阵营模型切换；清理旧手套实体 |
| 1.3.4 | `weapon_* SpawnPost` 覆盖所有枪械与 bot 购买路径 |
| 1.3.5 | 初始手枪 0.75 秒强制补皮 |
| 1.3.6 | 重复购买同一武器强制重写皮肤 |
| 1.3.7 | StatTrak 默认值 0.0，写入时强制清除残留 StatTrak |
| 1.3.8 | 增加 20 秒晚期扫描，覆盖经济模式后段购买 |
| 1.3.10 | 清理未使用的类索引/物品高位/手套 pending/世界模型同步代码，合并重复扫描；20 秒强制扫描保留玩家拾取的 bot 武器皮肤 |
| 1.3.11 | 磨损改为 5:5:5:3:2 区间加权，移除 min/max wear ConVar |
| 1.4.0 | 新增 DHooks `CCSPlayer::GiveNamedItem` pre/post 分支 |
| 1.4.2 | 默认关闭 GNI 分支修复竞技闪退；探员模型只应用于 bot/接管 bot，避免普通玩家选人后被强制换模型 |
| 1.4.5 | 恢复 `swap` 音乐盒切换、检视键补皮、原始手套清理 |
| 1.4.6 | 检视键改为监听 `+lookatweapon`；音乐盒写入后读回校验；手套按 `m_hMyWearables` 数组逐个清理 |
| 1.4.7 | 写皮肤后重选武器刷新模型；出生 0.75 秒二次清理引擎手套 |
| 1.4.8 | 检视键改用被控机器人 `m_iControlledBotEntIndex`；检视输出改为 `sm_botskins_debug` 开关（默认关）；音乐盒显示名称 |
| 1.4.9 | 恢复出生 0.75 秒把 P2000 换成 USP-S 并套用 USP 皮肤 |
| 1.4.10 | 新增 `sm_botskins_inspect_skin`，检视键补皮默认关闭 |
| 1.4.11 | 皮肤改为装备后同帧写入（`WeaponEquipPost`），刀仍在装备前写；去掉写皮肤时的重选刷新；重选刷新只对本地玩家；换枪后补选武器避免 bot 空手 |
| 1.5.0 | 音乐盒收录全部有名称的 CS:GO 条目；`!swap <编号>` 定点切换；新增 `!swaplist` 分页菜单列出编号与中文名称 |
| 1.5.1 | 修正音乐盒表：`items_game.txt` 的 `music_definitions` 分 5 个块，原先只解析了第一块，实际为编号 3–70 共 68 个 |

---

## 19. 测试清单

### 基础

```text
sm plugins list
```

确认版本为 `1.4.2`。

### 购买

购买一把没有皮肤的武器，执行：

```text
sm_botskins_inspect
```

确认 `paint > 0`。

### bot_add

```text
bot_add
sm_botskins_bot_check
sm_botskins_inspect <bot>
```

确认 bot 有武器/刀皮肤。

### 存活回合

保留武器存活到下一回合，确认回合开始没有刷新。

### 刀具

杀死 bot，确认控制台出现 `[BotSkins] Dropped ...`，按 E 或执行：

```text
sm_botskins_pickup
```

### 出生后刀具装备

出生后确认手里拿的是插件生成的刀（HUD 名称应为随机刀型而不是“匕首”），并能正常按 `1` / `2` / `3` 切换；`sm_botskins_inspect` 时应先按 `3`，确认 `def` 在 500–525 之间且 `paint > 0`。刀不应掉在脚下。

### 手套

```text
sm_botskins
```

确认旧手套模型先消失，再出现新模型和皮肤。

### 接管 bot

接管前后执行：

```text
sm_botskins_inspect
```

确认刀型/皮肤/磨损/模板不变化。

---

## 20. 相关文件

- [README](README.md)
- [源码](scripting/bot_random_skins.sp)
- [皮肤配置](configs/bot_random_skins.cfg)
- [ConVar 配置](cfg/sourcemod/bot_random_skins.cfg)
- [发布包](dist/csgo-bot-skins.zip)
