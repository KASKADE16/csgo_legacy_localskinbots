/**
 * bot_random_skins.sp
 *
 * CS:GO (legacy branch) / SourceMod 1.11+
 *
 * Each participant (bot and, optionally, human) receives one fixed random
 * loadout when they first spawn on a map:
 *   - one random knife model + knife finish
 *   - one random finish/wear/seed for every gun class
 *
 * The loadout is kept for the whole map and is applied again on every respawn,
 * so it does not reroll from round to round.  It is applied only when a weapon
 * is first seen, which avoids the old periodic "scan every bot every 5s" cost.
 *
 * Requires:
 *   addons/sourcemod/configs/bot_random_skins.cfg
 *   core.cfg: FollowCSGOServerGuidelines "no"
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <dhooks>

#define PLUGIN_VERSION      "1.5.1"
#define MAX_SKIN_IDS        256
#define MAX_WEAPON_CLASSES  64
#define MAX_WEAPON_DATA     2048
#define MAX_GLOVE_SKINS     8

public Plugin myinfo =
{
    name        = "Bot Random Weapon Skins",
    author      = "DeepSeek",
    description = "Fixed per-map random gun and knife loadouts for players and bots.",
    version     = PLUGIN_VERSION,
    url         = ""
};

StringMap g_hSkins;                 // classname -> ArrayList of paint kit ids
ArrayList g_hAllWeaponSkins;        // every gun/knife paint kit id (mode 2)
ArrayList g_hAllGloveSkins;         // every glove paint kit id (mode 2)
char      g_ClassNames[MAX_WEAPON_CLASSES][64];
int       g_ClassCount;

ConVar    g_cvEnabled;
ConVar    g_cvSkinMode;
ConVar    g_cvGNI;
ConVar    g_cvPlayers;
ConVar    g_cvKnives;
ConVar    g_cvGloves;
ConVar    g_cvMusic;
ConVar    g_cvBotWeaponChoice;
ConVar    g_cvPlayerUSP;
ConVar    g_cvAgentChance;
ConVar    g_cvDropKnife;
ConVar    g_cvStatTrakChance;
ConVar    g_cvStatTrakMinKills;
ConVar    g_cvStatTrakMaxKills;
ConVar    g_cvNotify;
ConVar    g_cvInspectSkin;

// Fixed per-client loadout, selected once per map.
bool  g_bAssigned[MAXPLAYERS + 1];
bool  g_bBotProfile[MAXPLAYERS + 1];
int   g_iPaint[MAXPLAYERS + 1][MAX_WEAPON_CLASSES];
float g_fWear[MAXPLAYERS + 1][MAX_WEAPON_CLASSES];
int   g_iSeed[MAXPLAYERS + 1][MAX_WEAPON_CLASSES];
bool  g_bStatTrak[MAXPLAYERS + 1][MAX_WEAPON_CLASSES];
int   g_iKills[MAXPLAYERS + 1][MAX_WEAPON_CLASSES];

int   g_iKnifeDef[MAXPLAYERS + 1];
int   g_iKnifePaint[MAXPLAYERS + 1];
float g_fKnifeWear[MAXPLAYERS + 1];
int   g_iKnifeSeed[MAXPLAYERS + 1];
bool  g_bKnifeStatTrak[MAXPLAYERS + 1];
int   g_iKnifeKills[MAXPLAYERS + 1];

int   g_iPistolChoice[MAXPLAYERS + 1];   // 61 = USP-S, 32 = P2000
int   g_iRifleChoice[MAXPLAYERS + 1];    // 16 = M4A4, 60 = M4A1-S
bool  g_bReplacing[MAXPLAYERS + 1];
bool  g_bEquipHooked[MAXPLAYERS + 1];
bool  g_bUsePressed[MAXPLAYERS + 1];
bool  g_bInspectPressed[MAXPLAYERS + 1];
float g_fLastInspectTime[MAXPLAYERS + 1];

// The client builds a weapon's viewmodel (and arms/glove) only when the weapon
// is deployed.  A finish written to a weapon that is already in hand is not
// shown until the weapon is re-deployed, so the plugin re-selects it after
// every write.  g_iShownRef records the entity whose current finish was
// re-deployed; it is cleared by every new write.
int   g_iShownRef[MAX_WEAPON_DATA];
bool  g_bRefreshPending[MAXPLAYERS + 1];
int   g_iOwnGloveRef[MAXPLAYERS + 1];

// Per-player inspect/debug chat output.  Off by default; sm_botskins_debug
// turns it on for the caller.
bool  g_bDebugOutput[MAXPLAYERS + 1];

// Gloves
int   g_iGloveModel[MAXPLAYERS + 1];     // index into g_iGloveModels
int   g_iGloveSkin[MAXPLAYERS + 1];
float g_fGloveWear[MAXPLAYERS + 1];
int   g_iGloveSeed[MAXPLAYERS + 1];

int   g_iMusicKit[MAXPLAYERS + 1];

// Optional faction agent model (bot only).
char  g_AgentModel[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
bool  g_bAgentRolled[MAXPLAYERS + 1];
int   g_iAgentTeam[MAXPLAYERS + 1];

// Staggered spawn application queue.  One client is processed per tick, so a
// full server spawning at once does not write every prop in the same frame.
ArrayList g_hApplyQueue;
bool      g_bQueued[MAXPLAYERS + 1];
Handle    g_hQueueTimer;

// DHooks CCSPlayer::GiveNamedItem.  The pre-hook marks the exact weapon
// request; the post-hook writes the finish as soon as the entity exists and
// before the client equips it.
DynamicHook g_hGNIPre;
DynamicHook g_hGNIPost;
int  g_iGNIPreHook[MAXPLAYERS + 1] = {-1, ...};
int  g_iGNIPostHook[MAXPLAYERS + 1] = {-1, ...};
bool g_bGNIReady;
bool g_bGNIRequest[MAXPLAYERS + 1];

// Bot-held weapon skin cache.  Used only if the engine clears fallback data
// while a dropped bot weapon is transferred to a human.
int   g_iCacheRef[MAX_WEAPON_DATA];
int   g_iCachePaint[MAX_WEAPON_DATA];
float g_fCacheWear[MAX_WEAPON_DATA];
int   g_iCacheSeed[MAX_WEAPON_DATA];
bool  g_bCacheStatTrak[MAX_WEAPON_DATA];
int   g_iCacheKills[MAX_WEAPON_DATA];

int   g_iKnifeDefs[] =
{
    500, 503, 505, 507, 508, 509, 512, 514,
    515, 516, 517, 519, 520, 522, 523, 525
};

char  g_KnifeClasses[][] =
{
    "weapon_bayonet",
    "weapon_knife_css",
    "weapon_knife_flip",
    "weapon_knife_karambit",
    "weapon_knife_m9_bayonet",
    "weapon_knife_tactical",
    "weapon_knife_falchion",
    "weapon_knife_survival_bowie",
    "weapon_knife_butterfly",
    "weapon_knife_push",
    "weapon_knife_cord",
    "weapon_knife_ursus",
    "weapon_knife_gypsy_jackknife",
    "weapon_knife_stiletto",
    "weapon_knife_widowmaker",
    "weapon_knife_skeleton"
};

int g_iGloveModels[] =
{
    5027, 5030, 5031, 5032, 5033, 5034, 5035
};

// 7 glove models, up to 8 finishes each.  Zero entries are unused.
int g_iGloveSkins[7][8] =
{
    {10006, 10007, 10008, 10039, 0, 0, 0, 0}, // Bloodhound
    {10018, 10019, 10037, 10038, 10045, 10046, 10047, 10048}, // Sport
    {10013, 10015, 10016, 10040, 10041, 10042, 10043, 10044}, // Driver
    {10009, 10010, 10021, 10036, 10053, 10054, 10055, 10056}, // Hand Wraps
    {10024, 10026, 10027, 10028, 10049, 10050, 10051, 10052}, // Moto
    {10030, 10033, 10034, 10035, 10061, 10062, 10063, 10064}, // Specialist
    {10057, 10058, 10059, 10060, 0, 0, 0, 0}  // Hydra
};

char g_AgentModelsCT[][] =
{
    "models/player/custom_player/legacy/ctm_st6.mdl",
    "models/player/custom_player/legacy/ctm_st6_variante.mdl",
    "models/player/custom_player/legacy/ctm_st6_variantg.mdl",
    "models/player/custom_player/legacy/ctm_st6_varianti.mdl",
    "models/player/custom_player/legacy/ctm_fbi.mdl",
    "models/player/custom_player/legacy/ctm_fbi_variantb.mdl",
    "models/player/custom_player/legacy/ctm_sas.mdl",
    "models/player/custom_player/legacy/ctm_gign.mdl"
};

char g_AgentModelsT[][] =
{
    "models/player/custom_player/legacy/tm_phoenix.mdl",
    "models/player/custom_player/legacy/tm_phoenix_variantf.mdl",
    "models/player/custom_player/legacy/tm_phoenix_variantg.mdl",
    "models/player/custom_player/legacy/tm_balkan_variantf.mdl",
    "models/player/custom_player/legacy/tm_balkan_variantg.mdl",
    "models/player/custom_player/legacy/tm_leet_variantf.mdl",
    "models/player/custom_player/legacy/tm_anarchist.mdl",
    "models/player/custom_player/legacy/tm_professional.mdl"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    if (GetEngineVersion() != Engine_CSGO)
    {
        strcopy(error, err_max, "This plugin only supports CS:GO.");
        return APLRes_Failure;
    }

    return APLRes_Success;
}

public void OnPluginStart()
{
    g_hSkins = new StringMap();
    g_hAllWeaponSkins = new ArrayList();
    g_hAllGloveSkins = new ArrayList();
    g_hApplyQueue = new ArrayList();

    g_cvEnabled = CreateConVar(
        "sm_botskins_enabled", "1",
        "0 = disable automatic loadouts, 1 = enable.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvSkinMode = CreateConVar(
        "sm_botskins_skin_mode", "1",
        "1 = only the weapon's own skin list, 2 = use the global skin pool.",
        FCVAR_NOTIFY, true, 1.0, true, 2.0);

    g_cvGNI = CreateConVar(
        "sm_botskins_gni", "0",
        "Enable the experimental DHooks GiveNamedItem branch (default 0).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvPlayers = CreateConVar(
        "sm_botskins_players", "1",
        "Include human players as well as bots.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvKnives = CreateConVar(
        "sm_botskins_knives", "1",
        "Give each participant a random knife model and finish.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvGloves = CreateConVar(
        "sm_botskins_gloves", "1",
        "Give each participant a random glove model and finish.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvMusic = CreateConVar(
        "sm_botskins_music", "1",
        "Give each participant a random music kit.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvBotWeaponChoice = CreateConVar(
        "sm_botskins_bot_weapon_choice", "1",
        "Let bots choose between USP-S/P2000 and M4A4/M4A1-S by preferred variant.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvPlayerUSP = CreateConVar(
        "sm_botskins_player_usp", "1",
        "Force human players to use USP-S as their starting pistol.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvAgentChance = CreateConVar(
        "sm_botskins_agent_chance", "30.0",
        "Percent chance that a bot receives a faction agent model (0-100).",
        FCVAR_NOTIFY, true, 0.0, true, 100.0);

    g_cvStatTrakChance = CreateConVar(
        "sm_botskins_stattrak_chance", "0.0",
        "Percent chance that a weapon is StatTrak (0-100).",
        FCVAR_NOTIFY, true, 0.0, true, 100.0);

    g_cvStatTrakMinKills = CreateConVar(
        "sm_botskins_stattrak_min_kills", "0",
        "Minimum random StatTrak kill count.",
        FCVAR_NOTIFY, true, 0.0, true, 999999.0);

    g_cvStatTrakMaxKills = CreateConVar(
        "sm_botskins_stattrak_max_kills", "250",
        "Maximum random StatTrak kill count.",
        FCVAR_NOTIFY, true, 0.0, true, 999999.0);

    g_cvNotify = CreateConVar(
        "sm_botskins_notify", "1",
        "Show a short reply after an admin reroll.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvInspectSkin = CreateConVar(
        "sm_botskins_inspect_skin", "0",
        "1 = the inspect key applies the assigned skin to an unskinned held weapon; 0 = disabled (default).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    AutoExecConfig(true, "bot_random_skins");

    g_cvDropKnife = FindConVar("mp_drop_knife_enable");
    if (g_cvDropKnife != null)
    {
        SetConVarInt(g_cvDropKnife, 1);
        SetConVarFlags(g_cvDropKnife, GetConVarFlags(g_cvDropKnife) & ~FCVAR_CHEAT);
    }

    HookEvent("player_spawn", Event_PlayerSpawn);
    HookEvent("player_death", Event_PlayerDeath, EventHookMode_Pre);
    HookEvent("round_start", Event_RoundStart);
    HookEvent("item_purchase", Event_ItemPurchase);
    HookEvent("player_team", Event_PlayerTeam);

    RegAdminCmd("sm_botskins", Command_Reroll, ADMFLAG_GENERIC,
        "Reroll fixed loadouts for all participants, or one: sm_botskins <name>");
    RegAdminCmd("sm_botskins_all", Command_All, ADMFLAG_GENERIC,
        "Enable/disable every bot-skin feature: sm_botskins_all [1|0]");
    RegAdminCmd("sm_botskins_bot_check", Command_BotCheck, ADMFLAG_GENERIC,
        "Assign/apply skins to every bot that is still missing a loadout.");
    RegAdminCmd("sm_botskins_reload", Command_Reload, ADMFLAG_ROOT,
        "Reload addons/sourcemod/configs/bot_random_skins.cfg");
    RegConsoleCmd("sm_botskins_inspect", Command_Inspect,
        "Print finish data on your weapon, or a target: sm_botskins_inspect <name>");
    RegConsoleCmd("swap", Command_SwapMusicKit,
        "Switch your assigned music kit, or one id: swap <id>; server console: swap <player> [id].");
    RegConsoleCmd("sm_swap", Command_SwapMusicKit,
        "Switch your assigned music kit, or one id: sm_swap <id>; server console: sm_swap <player> [id].");
    RegConsoleCmd("sm_botskins_swap", Command_SwapMusicKit,
        "Switch your assigned music kit, or one id: sm_botskins_swap <id>.");
    RegConsoleCmd("sm_swaplist", Command_SwapList,
        "List every music kit id with its name; pick one to switch to it.");
    RegConsoleCmd("sm_botskins_swaplist", Command_SwapList,
        "List every music kit id with its name; pick one to switch to it.");
    AddCommandListener(Command_InspectKey, "+lookatweapon");
    RegConsoleCmd("sm_botskins_pickup", Command_PickupKnife,
        "Pick up the nearest dropped knife within 300 units.");
    RegConsoleCmd("sm_botskins_debug", Command_Debug,
        "Print why skins are or are not being applied.");

    InitGiveNamedItemHooks();
    LoadSkins();
}

void InitGiveNamedItemHooks()
{
    if (!g_cvGNI.BoolValue)
    {
        LogMessage("[BotSkins] GiveNamedItem DHooks disabled; using fallback paths.");
        return;
    }

    Handle config = LoadGameConfigFile("sdktools.games");
    if (config == null)
    {
        LogError("[BotSkins] Could not load sdktools.games; GiveNamedItem hook disabled.");
        return;
    }

    int offset = GameConfGetOffset(config, "GiveNamedItem");
    if (offset == -1)
    {
        LogError("[BotSkins] GiveNamedItem offset missing; using fallback skin paths.");
        delete config;
        return;
    }

    g_hGNIPre = DHookCreate(offset, HookType_Entity, ReturnType_CBaseEntity,
        ThisPointer_CBaseEntity, OnGiveNamedItemPre);
    g_hGNIPost = DHookCreate(offset, HookType_Entity, ReturnType_CBaseEntity,
        ThisPointer_CBaseEntity, OnGiveNamedItemPost);

    if (g_hGNIPre == null || g_hGNIPost == null)
    {
        LogError("[BotSkins] DHookCreate GiveNamedItem failed; using fallback paths.");
        delete config;
        return;
    }

    DHookAddParam(g_hGNIPre, HookParamType_CharPtr, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPre, HookParamType_Int, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPre, HookParamType_Int, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPre, HookParamType_Bool, -1, DHookPass_ByVal);

    DHookAddParam(g_hGNIPost, HookParamType_CharPtr, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPost, HookParamType_Int, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPost, HookParamType_Int, -1, DHookPass_ByVal);
    DHookAddParam(g_hGNIPost, HookParamType_Bool, -1, DHookPass_ByVal);

    g_bGNIReady = true;
    delete config;
    LogMessage("[BotSkins] GiveNamedItem DHooks enabled.");
}

void HookGiveNamedItem(int client)
{
    if (!g_bGNIReady || client <= 0 || client > MaxClients)
    {
        return;
    }

    if (g_iGNIPreHook[client] == -1)
    {
        g_iGNIPreHook[client] = DHookEntity(g_hGNIPre, false, client);
    }
    if (g_iGNIPostHook[client] == -1)
    {
        g_iGNIPostHook[client] = DHookEntity(g_hGNIPost, true, client);
    }
}

public MRESReturn OnGiveNamedItemPre(int client, Handle hReturn, Handle hParams)
{
    if (!g_bGNIReady || client <= 0 || client > MaxClients)
    {
        return MRES_Ignored;
    }

    char classname[64];
    DHookGetParamString(hParams, 1, classname, sizeof(classname));

    // The exact weapon request is known before the entity exists.  The post
    // hook below completes the fallback write as soon as GiveNamedItem returns
    // the new entity, before it is equipped.
    if (StrContains(classname, "weapon_", false) == 0)
    {
        g_bGNIRequest[client] = true;
    }

    return MRES_Ignored;
}

public MRESReturn OnGiveNamedItemPost(int client, Handle hReturn, Handle hParams)
{
    if (!g_bGNIReady || client <= 0 || client > MaxClients)
    {
        return MRES_Ignored;
    }

    if (!g_bGNIRequest[client])
    {
        return MRES_Ignored;
    }
    g_bGNIRequest[client] = false;

    int weapon = view_as<int>(DHookGetReturn(hReturn));
    if (weapon <= MaxClients || !IsValidEntity(weapon) || !CanSkinClient(client))
    {
        return MRES_Ignored;
    }

    if (!g_bAssigned[client])
    {
        AssignLoadout(client);
    }

    ApplyProfileToWeapon(client, weapon, true);
    return MRES_Ignored;
}

public void OnMapStart()
{
    for (int i = 0; i < MAX_WEAPON_DATA; i++)
    {
        g_iCacheRef[i] = 0;
    }

    g_hApplyQueue.Clear();
    g_hQueueTimer = null;

    if (g_cvDropKnife != null)
    {
        SetConVarInt(g_cvDropKnife, 1);
    }

    for (int i = 0; i < sizeof(g_AgentModelsCT); i++)
    {
        PrecacheModel(g_AgentModelsCT[i], true);
    }
    for (int i = 0; i < sizeof(g_AgentModelsT); i++)
    {
        PrecacheModel(g_AgentModelsT[i], true);
    }

    for (int client = 1; client <= MaxClients; client++)
    {
        g_bQueued[client] = false;
        ClearClientProfile(client);
    }
}

public void OnConfigsExecuted()
{
    if (g_cvDropKnife != null)
    {
        SetConVarInt(g_cvDropKnife, 1);
    }

    // Assign once per map for clients that are already in game.  This does
    // not apply anything; the spawn/equip paths do that when weapons exist.
    for (int client = 1; client <= MaxClients; client++)
    {
        if (IsClientInGame(client))
        {
            HookWeaponEquip(client);
            HookGiveNamedItem(client);

            if (CanSkinClient(client) && !g_bAssigned[client])
            {
                AssignLoadout(client);
            }
        }
    }
}

public void OnClientPutInServer(int client)
{
    ClearClientProfile(client);
    g_bQueued[client] = false;
    g_bEquipHooked[client] = false;
    HookWeaponEquip(client);
    HookGiveNamedItem(client);

    // bot_add (or any bot connection) gets a fresh loadout immediately.  The
    // spawn path only applies it, so a re-added bot never keeps a stale set.
    if (IsFakeClient(client) && CanSkinClient(client))
    {
        AssignLoadout(client);
        CreateTimer(0.75, Timer_EnsureBotLoadout, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
    }
}

public void OnClientDisconnect(int client)
{
    ClearClientProfile(client);
    g_bDebugOutput[client] = false;
    g_bQueued[client] = false;
    g_bReplacing[client] = false;
    g_bEquipHooked[client] = false;
    g_bUsePressed[client] = false;
    g_bGNIRequest[client] = false;

    if (g_iGNIPreHook[client] != -1)
    {
        DHookRemoveHookID(g_iGNIPreHook[client]);
        g_iGNIPreHook[client] = -1;
    }
    if (g_iGNIPostHook[client] != -1)
    {
        DHookRemoveHookID(g_iGNIPostHook[client]);
        g_iGNIPostHook[client] = -1;
    }
}

public void OnPluginEnd()
{
    if (g_hSkins != null)
    {
        ClearSkinLists();
        delete g_hSkins;
        g_hSkins = null;
    }

    if (g_hApplyQueue != null)
    {
        delete g_hApplyQueue;
        g_hApplyQueue = null;
    }

    if (g_hAllWeaponSkins != null)
    {
        delete g_hAllWeaponSkins;
        g_hAllWeaponSkins = null;
    }

    if (g_hAllGloveSkins != null)
    {
        delete g_hAllGloveSkins;
        g_hAllGloveSkins = null;
    }

}

public void OnEntityCreated(int entity, const char[] classname)
{
    if (StrEqual(classname, "player", false) && entity > 0 && entity <= MaxClients)
    {
        // Covers bots added with bot_add even if player_spawn is late or does
        // not fire in a particular game mode.
        CreateTimer(0.75, Timer_EnsureBotSerial, GetClientSerial(entity), TIMER_FLAG_NO_MAPCHANGE);
        return;
    }

    // The engine's own glove can appear after the spawn queue has run.  Check
    // each new wearable a few times and remove any that belong to a participant
    // but were not created by this plugin.
    if (StrEqual(classname, "wearable_item", false))
    {
        ScheduleWearableCheck(EntIndexToEntRef(entity), 0);
        return;
    }

    // Catch every weapon creation, including bot buys and weapon classes that
    // do not fire item_purchase reliably.  SpawnPost is valid on weapons;
    // WeaponEquip is not a weapon hook.
    if (StrContains(classname, "weapon_", false) == 0
        && !StrEqual(classname, "weapon_c4", false)
        && !StrEqual(classname, "weapon_taser", false)
        && !StrEqual(classname, "weapon_healthshot", false))
    {
        SDKHook(entity, SDKHook_SpawnPost, OnWeaponSpawnPost);
    }
}

public void OnWeaponSpawnPost(int weapon)
{
    DataPack pack = new DataPack();
    pack.WriteCell(EntIndexToEntRef(weapon));
    pack.WriteCell(0);
    CreateTimer(0.10, Timer_ApplySpawnedWeapon, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ApplySpawnedWeapon(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int ref = view_as<int>(ReadPackCell(pack));
    int retry = view_as<int>(ReadPackCell(pack));
    delete pack;

    int weapon = EntRefToEntIndex(ref);
    if (weapon == INVALID_ENT_REFERENCE || !IsValidEntity(weapon))
    {
        return Plugin_Stop;
    }

    int owner = GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity");
    if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner))
    {
        if (retry < 5)
        {
            DataPack next = new DataPack();
            next.WriteCell(ref);
            next.WriteCell(retry + 1);
            CreateTimer(0.15, Timer_ApplySpawnedWeapon, next, TIMER_FLAG_NO_MAPCHANGE);
        }
        return Plugin_Stop;
    }

    if (!CanSkinClient(owner))
    {
        return Plugin_Stop;
    }

    if (!g_bAssigned[owner])
    {
        AssignLoadout(owner);
    }

    ApplyProfileToWeapon(owner, weapon, IsFakeClient(owner));
    return Plugin_Stop;
}

public Action OnWeaponEquip(int client, int weapon)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsValidEntity(weapon))
    {
        return Plugin_Continue;
    }

    if (!g_bAssigned[client] || g_bReplacing[client])
    {
        return Plugin_Continue;
    }

    // The knife keeps its native entity, so its random model is chosen by the
    // item definition index.  That has to be written before the weapon is
    // drawn, which only the pre-equip hook allows.
    char classname[64];
    if (GetEntityClassname(weapon, classname, sizeof(classname)) && IsKnifeClass(classname))
    {
        ApplyKnifeProfile(client, weapon, false);
    }

    return Plugin_Continue;
}

public void OnWeaponEquipPost(int client, int weapon)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsValidEntity(weapon))
    {
        return;
    }

    // Write the finish in the same frame as the equip.  A write made a tick
    // later reaches the client after its econ item view was built, so the
    // skin stays on the server but never appears on the model.
    if (!g_bAssigned[client] && CanSkinClient(client))
    {
        AssignLoadout(client);
    }

    if (!g_bAssigned[client] || g_bReplacing[client])
    {
        return;
    }

    char classname[64];
    if (!GetEntityClassname(weapon, classname, sizeof(classname)))
    {
        return;
    }

    // Knives were already handled by the pre-equip hook.
    if (IsKnifeClass(classname))
    {
        return;
    }

    // A bot pistol/rifle on the wrong variant is swapped by the deferred path.
    // Replacing a weapon inside its own equip hook is not safe, so only the
    // paint write waits for that path.
    if (BotVariantReplacementNeeded(client, weapon))
    {
        QueueDeferredWeaponEquip(client, weapon);
        return;
    }

    ApplyProfileToWeapon(client, weapon, false);
}

stock void QueueDeferredWeaponEquip(int client, int weapon)
{
    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(client));
    pack.WriteCell(EntIndexToEntRef(weapon));
    CreateTimer(0.01, Timer_DeferredWeaponEquip, pack, TIMER_FLAG_NO_MAPCHANGE);
}

stock bool BotVariantReplacementNeeded(int client, int weapon)
{
    if (!IsFakeClient(client) || !g_cvBotWeaponChoice.BoolValue || !g_bAssigned[client]
        || !IsValidEntity(weapon))
    {
        return false;
    }

    char classname[64];
    if (!GetEntityClassname(weapon, classname, sizeof(classname)))
    {
        return false;
    }

    int desired;
    if (StrEqual(classname, "weapon_usp_silencer", false)
        || StrEqual(classname, "weapon_hkp2000", false))
    {
        desired = g_iPistolChoice[client];
    }
    else if (StrEqual(classname, "weapon_m4a1", false)
        || StrEqual(classname, "weapon_m4a1_silencer", false))
    {
        desired = g_iRifleChoice[client];
    }
    else
    {
        return false;
    }

    if (desired <= 0 || GetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex") == desired)
    {
        return false;
    }

    // Same rule as TryReplaceBotVariant: only fresh, unskinned weapons swap.
    return GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit") == 0
        && GetEntProp(weapon, Prop_Send, "m_iItemIDHigh") <= 0;
}

public Action Timer_DeferredWeaponEquip(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int userid = view_as<int>(ReadPackCell(pack));
    int ref = view_as<int>(ReadPackCell(pack));
    delete pack;

    int client = GetClientOfUserId(userid);
    int weapon = EntRefToEntIndex(ref);

    if (client <= 0 || client > MaxClients || !IsClientInGame(client)
        || weapon == INVALID_ENT_REFERENCE || !IsValidEntity(weapon)
        || !g_bAssigned[client])
    {
        return Plugin_Stop;
    }

    // Let the spawn queue apply the whole set at once.
    if (g_bQueued[client])
    {
        return Plugin_Stop;
    }

    if (IsFakeClient(client) && g_cvBotWeaponChoice.BoolValue)
    {
        if (TryReplaceBotVariant(client, weapon, false))
        {
            return Plugin_Stop;
        }
    }

    ApplyProfileToWeapon(client, weapon, false);
    return Plugin_Stop;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || !IsClientInGame(client) || !IsFakeClient(client))
    {
        return;
    }

    int knife = GetPlayerWeaponSlot(client, CS_SLOT_KNIFE);
    if (knife == -1 || !IsValidEntity(knife))
    {
        return;
    }

    char classname[64];
    if (!GetEntityClassname(knife, classname, sizeof(classname)))
    {
        return;
    }

    float origin[3];
    GetClientAbsOrigin(client, origin);

    int drop = CreateEntityByName(classname);
    if (drop == -1)
    {
        drop = CreateEntityByName("weapon_knife");
    }

    if (drop == -1)
    {
        CS_DropWeapon(client, knife, true, true);
        return;
    }

    SetEntProp(drop, Prop_Send, "m_iItemDefinitionIndex",
        GetEntProp(knife, Prop_Send, "m_iItemDefinitionIndex"));
    SetEntProp(drop, Prop_Send, "m_nFallbackPaintKit",
        GetEntProp(knife, Prop_Send, "m_nFallbackPaintKit"));
    SetEntPropFloat(drop, Prop_Send, "m_flFallbackWear",
        GetEntPropFloat(knife, Prop_Send, "m_flFallbackWear"));
    SetEntProp(drop, Prop_Send, "m_nFallbackSeed",
        GetEntProp(knife, Prop_Send, "m_nFallbackSeed"));
    SetEntProp(drop, Prop_Send, "m_nFallbackStatTrak",
        GetEntProp(knife, Prop_Send, "m_nFallbackStatTrak"));
    SetEntProp(drop, Prop_Send, "m_iEntityQuality",
        GetEntProp(knife, Prop_Send, "m_iEntityQuality"));
    SetEntProp(drop, Prop_Send, "m_iItemIDLow", -1);
    SetEntProp(drop, Prop_Send, "m_iItemIDHigh", 0);
    SetEntProp(drop, Prop_Send, "m_iAccountID", 0);
    SetEntProp(drop, Prop_Send, "m_bInitialized", 1);
    SetEntPropEnt(drop, Prop_Send, "m_hOwnerEntity", -1);
    SetEntPropEnt(drop, Prop_Send, "m_hPrevOwner", -1);
    TeleportEntity(drop, origin, NULL_VECTOR, NULL_VECTOR);
    if (!DispatchSpawn(drop))
    {
        if (IsValidEntity(drop))
        {
            AcceptEntityInput(drop, "Kill");
        }
        CS_DropWeapon(client, knife, true, true);
        return;
    }

    LogMessage("[BotSkins] Dropped %s for bot %N at the death position.", classname, client);

    RemovePlayerItem(client, knife);
    if (IsValidEntity(knife))
    {
        AcceptEntityInput(knife, "Kill");
    }
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
    // One staggered pass at round start catches bots whose player_spawn event
    // was missed and reapplies the same fixed loadout.
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !CanSkinClient(i))
        {
            continue;
        }

        // A survivor keeps the exact weapons they had last round.  Do not
        // reapply a loadout or replace variants at round start.
        if (IsPlayerAlive(i))
        {
            continue;
        }

        if (!g_bAssigned[i])
        {
            AssignLoadout(i);
        }

        if (g_bAssigned[i])
        {
            QueueLoadoutApplication(i);
        }
    }

    // After freeze/buy time, fill only weapons that still have no finish.
    CreateTimer(5.0, Timer_ApplyMissingRoundSkins, _, TIMER_FLAG_NO_MAPCHANGE);
    CreateTimer(20.0, Timer_ApplyLateRoundSkins, _, TIMER_FLAG_NO_MAPCHANGE);
}

stock void ApplyRoundSkins(bool force)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !CanSkinClient(i))
        {
            continue;
        }

        if (!g_bAssigned[i])
        {
            AssignLoadout(i);
        }

        int count = GetEntPropArraySize(i, Prop_Send, "m_hMyWeapons");
        for (int j = 0; j < count; j++)
        {
            int weapon = GetEntPropEnt(i, Prop_Send, "m_hMyWeapons", j);
            if (weapon == -1 || !IsValidEntity(weapon))
            {
                continue;
            }

            // A human who picked up a bot's dropped, already-skinned weapon
            // keeps that bot finish; the forced late pass must not overwrite it.
            if (force && !IsFakeClient(i)
                && weapon >= 0 && weapon < MAX_WEAPON_DATA
                && g_iCacheRef[weapon] == EntIndexToEntRef(weapon)
                && g_iCachePaint[weapon] > 0)
            {
                continue;
            }

            ApplyProfileToWeapon(i, weapon, force);
        }

        if (!force)
        {
            // Glock-18 is the engine-created T starter pistol; force it even
            // during the non-forced 5-second pass.
            int pistol = GetPlayerWeaponSlot(i, CS_SLOT_SECONDARY);
            if (pistol != -1 && IsValidEntity(pistol))
            {
                char pistolClass[64];
                if (GetEntityClassname(pistol, pistolClass, sizeof(pistolClass))
                    && StrEqual(pistolClass, "weapon_glock", false))
                {
                    ApplyProfileToWeapon(i, pistol, true);
                }
            }
        }
    }
}

public Action Timer_ApplyLateRoundSkins(Handle timer, any data)
{
    ApplyRoundSkins(true);
    return Plugin_Stop;
}

public Action Timer_ApplyMissingRoundSkins(Handle timer, any data)
{
    ApplyRoundSkins(false);
    return Plugin_Stop;
}

public void Event_ItemPurchase(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || !IsClientInGame(client) || !CanSkinClient(client))
    {
        return;
    }

    char classname[64];
    event.GetString("weapon", classname, sizeof(classname), "");
    if (classname[0] == '\0')
    {
        return;
    }

    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(client));
    pack.WriteString(classname);
    pack.WriteCell(0);
    CreateTimer(0.05, Timer_ApplyPurchaseRetry, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ApplyPurchaseRetry(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int userid = view_as<int>(ReadPackCell(pack));
    char classname[64];
    ReadPackString(pack, classname, sizeof(classname));
    int retry = view_as<int>(ReadPackCell(pack));
    delete pack;

    int client = GetClientOfUserId(userid);
    if (client <= 0 || !IsClientInGame(client) || !CanSkinClient(client))
    {
        return Plugin_Stop;
    }

    if (!g_bAssigned[client])
    {
        AssignLoadout(client);
    }

    int weapon = -1;
    int count = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");
    for (int i = 0; i < count; i++)
    {
        int candidate = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
        if (candidate == -1 || !IsValidEntity(candidate))
        {
            continue;
        }

        char actual[64];
        if (GetEntityClassname(candidate, actual, sizeof(actual))
            && StrEqual(actual, classname, false))
        {
            weapon = candidate;
            break;
        }
    }

    if (weapon != -1)
    {
        // A repeated purchase can reuse an existing weapon entity whose old
        // paint is still valid for this class.  Force the purchase path so the
        // weapon always receives the buyer's assigned finish.
        ApplyProfileToWeapon(client, weapon, true);
        return Plugin_Stop;
    }

    if (retry < 3)
    {
        DataPack next = new DataPack();
        next.WriteCell(GetClientUserId(client));
        next.WriteString(classname);
        next.WriteCell(retry + 1);
        CreateTimer(0.15, Timer_ApplyPurchaseRetry, next, TIMER_FLAG_NO_MAPCHANGE);
    }

    return Plugin_Stop;
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || !IsClientInGame(client) || !IsFakeClient(client))
    {
        return;
    }

    g_bAgentRolled[client] = false;
    g_iAgentTeam[client] = 0;
    g_AgentModel[client][0] = '\0';

    CreateTimer(0.10, Timer_ApplyTeamAgent, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ApplyTeamAgent(Handle timer, any userid)
{
    int client = GetClientOfUserId(view_as<int>(userid));
    if (client <= 0 || !IsClientInGame(client) || !IsFakeClient(client))
    {
        return Plugin_Stop;
    }

    AssignAgentIfNeeded(client);
    if (IsPlayerAlive(client))
    {
        ApplyAgentModel(client);
    }

    return Plugin_Stop;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client <= 0 || !IsClientInGame(client) || !CanSkinClient(client))
    {
        return;
    }

    if (!g_bAssigned[client])
    {
        AssignLoadout(client);
    }

    if (IsFakeClient(client))
    {
        AssignAgentIfNeeded(client);
    }

    // Apply the same fixed loadout after every respawn.  The queue staggers
    // clients instead of writing every participant in one server frame.
    QueueLoadoutApplication(client);

    // Default pistols and native wearables can appear after the immediate
    // spawn queue.  Re-apply both after the engine has finished spawn setup.
    CreateTimer(0.75, Timer_EnsureSpawnLoadout, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_EnsureSpawnLoadout(Handle timer, any userid)
{
    int client = GetClientOfUserId(view_as<int>(userid));
    if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client)
        || !g_bAssigned[client] || !CanSkinClient(client))
    {
        return Plugin_Stop;
    }

    // A native glove may be created after the queued initial application.
    // Cleanup and recreate the assigned glove once the spawn has settled.
    ApplyGloves(client);

    // The engine creates the starter pistol after the spawn event.  This is the
    // first point where it exists, so the human's P2000 becomes USP-S here
    // before the USP-S finish is applied below.
    EnsurePlayerUSP(client);

    int pistol = GetPlayerWeaponSlot(client, CS_SLOT_SECONDARY);
    if (pistol == -1 || !IsValidEntity(pistol))
    {
        return Plugin_Stop;
    }

    // The engine-created default pistol is not a purchase.  Force the assigned
    // finish here so neither the player nor their bot teammates keep a plain
    // starter pistol.
    ApplyProfileToWeapon(client, pistol, true);

    return Plugin_Stop;
}

void QueueLoadoutApplication(int client)
{
    if (!g_bAssigned[client] || g_bQueued[client])
    {
        return;
    }

    g_bQueued[client] = true;
    g_hApplyQueue.Push(GetClientUserId(client));

    if (g_hQueueTimer == null)
    {
        g_hQueueTimer = CreateTimer(0.10, Timer_ProcessApplyQueue, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
    }
}

stock void EnsureBotLoadout(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)
        || !IsFakeClient(client) || !CanSkinClient(client))
    {
        return;
    }

    if (!g_bAssigned[client])
    {
        AssignLoadout(client);
    }

    AssignAgentIfNeeded(client);
    QueueLoadoutApplication(client);
}

public Action OnPlayerRunCmd(
    int client,
    int &buttons,
    int &impulse,
    float vel[3],
    float angles[3],
    int &weapon,
    int &subtype,
    int &cmdnum,
    int &tickcount,
    int &seed,
    int mouse[2])
{
    if (client <= 0 || client > MaxClients)
    {
        return Plugin_Continue;
    }

    if (!IsClientInGame(client) || IsFakeClient(client) || !IsPlayerAlive(client))
    {
        g_bUsePressed[client] = false;
        g_bInspectPressed[client] = false;
        return Plugin_Continue;
    }

    bool useDown = (buttons & IN_USE) != 0;
    if (useDown && !g_bUsePressed[client])
    {
        TryPickupKnife(client);
    }
    g_bUsePressed[client] = useDown;

    // CS:GO reports +lookatweapon (the inspect key) as IN_ATTACK3.
    bool inspectDown = (buttons & IN_ATTACK3) != 0;
    if (inspectDown && !g_bInspectPressed[client])
    {
        TryApplySkinOnInspect(client);
    }
    g_bInspectPressed[client] = inspectDown;

    return Plugin_Continue;
}

public Action Command_InspectKey(int client, const char[] command, int args)
{
    if (client > 0 && client <= MaxClients && IsClientInGame(client)
        && !IsFakeClient(client) && IsPlayerAlive(client))
    {
        // Some client builds send +lookatweapon as a command rather than
        // exposing it consistently through the IN_ATTACK3 button mask.
        TryApplySkinOnInspect(client);
    }

    return Plugin_Continue;
}

// Chat output for the inspect key.  Shown only to players who turned on
// sm_botskins_debug; everyone else gets no inspect messages.
stock void InspectChat(int client, const char[] format, any ...)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !g_bDebugOutput[client])
    {
        return;
    }

    char buffer[256];
    VFormat(buffer, sizeof(buffer), format, 3);
    PrintToChat(client, "%s", buffer);
}

stock void TryApplySkinOnInspect(int client)
{
    // Disabled by default (sm_botskins_inspect_skin 0).  Both the inspect-key
    // edge and the +lookatweapon listener come through here.
    if (!g_cvInspectSkin.BoolValue)
    {
        return;
    }

    float now = GetGameTime();
    if (g_fLastInspectTime[client] > 0.0 && now - g_fLastInspectTime[client] < 0.15)
    {
        return;
    }
    g_fLastInspectTime[client] = now;

    // A human who is driving a bot holds the bot's weapons.  Use the controlled
    // bot's profile and weapon in that case; the human's own profile is not used.
    int owner = client;
    if (IsBotController(client))
    {
        int bot = HasEntProp(client, Prop_Send, "m_iControlledBotEntIndex")
            ? GetEntProp(client, Prop_Send, "m_iControlledBotEntIndex") : 0;
        if (bot <= 0 || bot > MaxClients || !IsClientInGame(bot) || !IsFakeClient(bot))
        {
            InspectChat(client, "[BotSkins] Controlled bot not found (m_iControlledBotEntIndex=%d).", bot);
            return;
        }
        owner = bot;
    }

    if (!g_bAssigned[owner] || !CanSkinClient(owner))
    {
        InspectChat(client, "[BotSkins] No eligible assigned loadout for %N.", owner);
        return;
    }

    int weapon = GetEntPropEnt(owner, Prop_Send, "m_hActiveWeapon");
    if (weapon <= 0 || !IsValidEntity(weapon))
    {
        InspectChat(client, "[BotSkins] %N has no active weapon.", owner);
        return;
    }

    // A finish counts as already shown only when this plugin re-deployed the
    // weapon after writing it.  A paint id written earlier to a weapon in hand
    // can stay invisible, so that case is applied and refreshed again.
    int currentPaint = GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit");
    int ref = EntIndexToEntRef(weapon);
    if (currentPaint > 0 && weapon > 0 && weapon < MAX_WEAPON_DATA && g_iShownRef[weapon] == ref)
    {
        InspectChat(client, "[BotSkins] No change; %N's weapon already shows a skin (paint=%d).", owner, currentPaint);
        return;
    }

    char classname[64];
    GetEntityClassname(weapon, classname, sizeof(classname));
    if (ApplyProfileToWeapon(owner, weapon, true))
    {
        InspectChat(client, "[BotSkins] Applied %N's assigned skin to %s (entity %d).", owner, classname, weapon);
    }
    else
    {
        InspectChat(client, "[BotSkins] No assigned skin could be applied to %s (entity %d).", classname, weapon);
    }
}

stock void GetDefaultKnifeClass(int client, char[] classname, int maxlen)
{
    if (GetClientTeam(client) == CS_TEAM_T)
    {
        strcopy(classname, maxlen, "weapon_knife_t");
        return;
    }

    strcopy(classname, maxlen, "weapon_knife");
}

stock bool TryPickupKnife(int client, float maxDistance = 200.0)
{
    float eye[3];
    GetClientEyePosition(client, eye);

    int best = -1;
    float bestDistance = maxDistance;

    for (int ent = MaxClients + 1; ent < GetMaxEntities(); ent++)
    {
        if (!IsValidEntity(ent))
        {
            continue;
        }

        char classname[64];
        if (!GetEntityClassname(ent, classname, sizeof(classname))
            || !IsKnifeClass(classname))
        {
            continue;
        }

        int owner = GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity");
        if (owner > 0 && owner <= MaxClients && IsClientInGame(owner) && IsPlayerAlive(owner)
            && IsWeaponOwnedByClient(owner, ent))
        {
            continue;
        }

        float origin[3];
        GetEntPropVector(ent, Prop_Send, "m_vecOrigin", origin);
        float distance = GetVectorDistance(eye, origin);
        if (distance < bestDistance)
        {
            bestDistance = distance;
            best = ent;
        }
    }

    if (best == -1)
    {
        return false;
    }

    return PickupKnife(client, best);
}

stock bool PickupKnife(int client, int worldKnife)
{
    if (!IsValidEntity(worldKnife) || g_bReplacing[client])
    {
        return false;
    }

    char classname[64];
    if (!GetEntityClassname(worldKnife, classname, sizeof(classname))
        || !IsKnifeClass(classname))
    {
        return false;
    }

    g_bReplacing[client] = true;

    int current = GetPlayerWeaponSlot(client, CS_SLOT_KNIFE);
    if (current != -1)
    {
        if (RemovePlayerItem(client, current))
        {
            ClearRemovedWeaponState(client, current);
        }
        if (IsValidEntity(current))
        {
            AcceptEntityInput(current, "Kill");
        }
    }

    // Give the native knife class so the engine always puts it in the knife
    // slot; a custom weapon_knife_* entity is left on the ground instead.
    char baseClass[64];
    GetDefaultKnifeClass(client, baseClass, sizeof(baseClass));

    int newKnife = GivePlayerItem(client, baseClass);
    if (newKnife == -1 || !IsWeaponOwnedByClient(client, newKnife))
    {
        if (newKnife != -1 && IsValidEntity(newKnife))
        {
            LogMessage("[BotSkins] %N: %s was dropped instead of equipped.", client, baseClass);
            AcceptEntityInput(newKnife, "Kill");
        }
        g_bReplacing[client] = false;
        return false;
    }

    SetEntProp(newKnife, Prop_Send, "m_iItemDefinitionIndex",
        GetEntProp(worldKnife, Prop_Send, "m_iItemDefinitionIndex"));
    SetEntProp(newKnife, Prop_Send, "m_nFallbackPaintKit",
        GetEntProp(worldKnife, Prop_Send, "m_nFallbackPaintKit"));
    SetEntPropFloat(newKnife, Prop_Send, "m_flFallbackWear",
        GetEntPropFloat(worldKnife, Prop_Send, "m_flFallbackWear"));
    SetEntProp(newKnife, Prop_Send, "m_nFallbackSeed",
        GetEntProp(worldKnife, Prop_Send, "m_nFallbackSeed"));
    SetEntProp(newKnife, Prop_Send, "m_nFallbackStatTrak",
        GetEntProp(worldKnife, Prop_Send, "m_nFallbackStatTrak"));
    SetEntProp(newKnife, Prop_Send, "m_iEntityQuality",
        GetEntProp(worldKnife, Prop_Send, "m_iEntityQuality"));
    SetEntProp(newKnife, Prop_Send, "m_iItemIDLow", -1);
    SetEntProp(newKnife, Prop_Send, "m_iItemIDHigh", 0);
    SetEntProp(newKnife, Prop_Send, "m_iAccountID", 0);
    SetEntProp(newKnife, Prop_Send, "m_bInitialized", 1);
    SetEntPropEnt(newKnife, Prop_Send, "m_hOwnerEntity", client);
    SetEntPropEnt(newKnife, Prop_Send, "m_hPrevOwner", -1);

    RequestWeaponEquip(client, newKnife, true);

    if (IsValidEntity(worldKnife))
    {
        AcceptEntityInput(worldKnife, "Kill");
    }

    g_bReplacing[client] = false;
    return true;
}

public Action Timer_EnsureBotLoadout(Handle timer, any userid)
{
    EnsureBotLoadout(GetClientOfUserId(view_as<int>(userid)));
    return Plugin_Stop;
}

public Action Timer_EnsureBotSerial(Handle timer, any serial)
{
    EnsureBotLoadout(GetClientFromSerial(view_as<int>(serial)));
    return Plugin_Stop;
}

public Action Timer_ProcessApplyQueue(Handle timer, any data)
{
    if (g_hApplyQueue.Length == 0)
    {
        g_hQueueTimer = null;
        return Plugin_Stop;
    }

    int userid = view_as<int>(g_hApplyQueue.Get(0));
    g_hApplyQueue.Erase(0);

    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients)
    {
        return Plugin_Continue;
    }

    g_bQueued[client] = false;

    if (IsClientInGame(client) && g_bAssigned[client]
        && (!IsBotController(client) || g_bBotProfile[client]))
    {
        // Repair clients whose body group was left at 0 by an older glove
        // refresh; observers otherwise see a model without arms/gloves.
        SetEntProp(client, Prop_Send, "m_nBody", 1);
        // Preserve every finish that is already on the weapon.  This is what
        // keeps a taken-over bot's knife and gun skins intact; only unskinned
        // weapons receive the new loadout.
        EnsurePlayerUSP(client);
        ApplyLoadoutToClient(client, false);
        ApplyGloves(client);
        ApplyAgentModel(client);
        ApplyMusicKit(client);
    }

    return Plugin_Continue;
}

stock void HookWeaponEquip(int client)
{
    if (client <= 0 || client > MaxClients || g_bEquipHooked[client])
    {
        return;
    }

    // Both hooks are client hooks.  The pre-equip hook must write the knife
    // item definition before the weapon is drawn; the post-equip hook writes
    // the finish in the same frame as the equip.
    SDKHook(client, SDKHook_WeaponEquip, OnWeaponEquip);
    SDKHook(client, SDKHook_WeaponEquipPost, OnWeaponEquipPost);
    g_bEquipHooked[client] = true;
}

stock bool IsBotController(int client)
{
    if (client <= 0 || client > MaxClients)
    {
        return false;
    }

    // Use only the networked CCSPlayer field.  Reading a same-named server
    // data field can return a non-zero value for ordinary human players on
    // CS:GO Legacy and make the plugin skip all of their skins.
    if (HasEntProp(client, Prop_Send, "m_bIsControllingBot"))
    {
        return GetEntProp(client, Prop_Send, "m_bIsControllingBot") == 1;
    }

    return false;
}

stock bool CanSkinClient(int client)
{
    if (!g_cvEnabled.BoolValue)
    {
        return false;
    }

    // A human currently driving a bot must keep the bot's existing knife,
    // weapons, gloves and agent model.  Do not overwrite them with the
    // human's own loadout.
    if (IsBotController(client))
    {
        // If this is the bot's own profile, re-apply it after the engine gives
        // the new controller fresh weapons.  A human profile must not overwrite
        // the bot's existing appearance.
        return g_bBotProfile[client];
    }

    return IsFakeClient(client) || g_cvPlayers.BoolValue;
}

void ClearClientProfile(int client)
{
    if (client <= 0 || client > MaxClients)
    {
        return;
    }

    g_bAssigned[client] = false;
    g_bBotProfile[client] = false;

    for (int i = 0; i < MAX_WEAPON_CLASSES; i++)
    {
        g_iPaint[client][i] = 0;
        g_fWear[client][i] = 0.0;
        g_iSeed[client][i] = 0;
        g_bStatTrak[client][i] = false;
        g_iKills[client][i] = 0;
    }

    g_iKnifeDef[client] = 0;
    g_iKnifePaint[client] = 0;
    g_fKnifeWear[client] = 0.0;
    g_iKnifeSeed[client] = 0;
    g_bKnifeStatTrak[client] = false;
    g_iKnifeKills[client] = 0;

    g_iPistolChoice[client] = 0;
    g_iRifleChoice[client] = 0;
    g_bReplacing[client] = false;

    g_iGloveModel[client] = -1;
    g_iGloveSkin[client] = 0;
    g_fGloveWear[client] = 0.0;
    g_iGloveSeed[client] = 0;

    g_iMusicKit[client] = 0;

    g_AgentModel[client][0] = '\0';
    g_bAgentRolled[client] = false;
}

void AssignLoadout(int client)
{
    g_bAssigned[client] = true;
    g_bBotProfile[client] = IsFakeClient(client);

    for (int c = 0; c < g_ClassCount; c++)
    {
        g_iPaint[client][c] = 0;

        int selectedPaint = SelectPaintForClass(c);
        if (selectedPaint <= 0)
        {
            continue;
        }

        float wear;
        int seed;
        bool statTrak;
        int kills;
        RollSkin(wear, seed, statTrak, kills);

        g_iPaint[client][c] = selectedPaint;
        g_fWear[client][c] = wear;
        g_iSeed[client][c] = seed;
        g_bStatTrak[client][c] = statTrak;
        g_iKills[client][c] = kills;
    }

    // Preferred bot variants for the two CT loadout pairs.
    g_iPistolChoice[client] = GetRandomInt(0, 1) ? 61 : 32; // USP-S / P2000
    g_iRifleChoice[client] = GetRandomInt(0, 1) ? 16 : 60;  // M4A4 / M4A1-S

    // Gloves
    g_iGloveModel[client] = -1;
    g_iGloveSkin[client] = 0;
    g_fGloveWear[client] = 0.0;
    g_iGloveSeed[client] = 0;

    if (g_cvGloves.BoolValue)
    {
        int modelIndex = GetRandomInt(0, sizeof(g_iGloveModels) - 1);

        if (g_cvSkinMode.IntValue == 2 && g_hAllGloveSkins != null
            && g_hAllGloveSkins.Length > 0)
        {
            float wear;
            int seed;
            bool ignoredStatTrak;
            int ignoredKills;
            RollSkin(wear, seed, ignoredStatTrak, ignoredKills);

            g_iGloveModel[client] = modelIndex;
            g_iGloveSkin[client] = view_as<int>(g_hAllGloveSkins.Get(
                GetRandomInt(0, g_hAllGloveSkins.Length - 1)));
            g_fGloveWear[client] = wear;
            g_iGloveSeed[client] = seed;
        }
        else
        {
            int validSkins = 0;
            for (int i = 0; i < MAX_GLOVE_SKINS; i++)
            {
                if (g_iGloveSkins[modelIndex][i] > 0)
                {
                    validSkins++;
                }
            }

            if (validSkins > 0)
            {
                int pick = GetRandomInt(0, validSkins - 1);
                int seen = 0;

                for (int i = 0; i < MAX_GLOVE_SKINS; i++)
                {
                    if (g_iGloveSkins[modelIndex][i] <= 0)
                    {
                        continue;
                    }

                    if (seen == pick)
                    {
                        float wear;
                        int seed;
                        bool ignoredStatTrak;
                        int ignoredKills;
                        RollSkin(wear, seed, ignoredStatTrak, ignoredKills);

                        g_iGloveModel[client] = modelIndex;
                        g_iGloveSkin[client] = g_iGloveSkins[modelIndex][i];
                        g_fGloveWear[client] = wear;
                        g_iGloveSeed[client] = seed;
                        break;
                    }

                    seen++;
                }
            }
        }
    }

    g_iMusicKit[client] = 0;
    if (g_cvMusic.BoolValue)
    {
        // Music kit item definitions start at 3.  The exact available range
        // depends on the client build; an invalid id simply falls back.
        g_iMusicKit[client] = GetRandomMusicKitId(0);
    }

    g_AgentModel[client][0] = '\0';
    g_bAgentRolled[client] = false;
    g_iAgentTeam[client] = 0;

    g_iKnifeDef[client] = 0;
    g_iKnifePaint[client] = 0;

    if (!g_cvKnives.BoolValue)
    {
        AssignAgentIfNeeded(client);
        return;
    }

    int total = sizeof(g_iKnifeDefs);
    int start = GetRandomInt(0, total - 1);

    for (int n = 0; n < total; n++)
    {
        int idx = (start + n) % total;

        ArrayList skins;
        if (!g_hSkins.GetValue(g_KnifeClasses[idx], skins) || skins == null || skins.Length == 0)
        {
            continue;
        }

        int selectedPaint = SelectKnifePaint(g_KnifeClasses[idx]);
        if (selectedPaint <= 0)
        {
            continue;
        }

        float wear;
        int seed;
        bool statTrak;
        int kills;
        RollSkin(wear, seed, statTrak, kills);

        g_iKnifeDef[client] = g_iKnifeDefs[idx];
        g_iKnifePaint[client] = selectedPaint;
        g_fKnifeWear[client] = wear;
        g_iKnifeSeed[client] = seed;
        g_bKnifeStatTrak[client] = statTrak;
        g_iKnifeKills[client] = kills;
        break;
    }

    AssignAgentIfNeeded(client);
}

void AssignAgentIfNeeded(int client)
{
    if (!IsFakeClient(client))
    {
        return;
    }

    int team = GetClientTeam(client);
    if (team != CS_TEAM_CT && team != CS_TEAM_T)
    {
        return;
    }

    if (g_bAgentRolled[client] && g_iAgentTeam[client] == team)
    {
        return;
    }

    // Team switch: invalidate the old agent model before choosing the model
    // for the new team.
    if (g_iAgentTeam[client] != team)
    {
        g_AgentModel[client][0] = '\0';
    }

    g_bAgentRolled[client] = true;
    g_iAgentTeam[client] = team;

    if (g_cvAgentChance.FloatValue <= 0.0
        || GetRandomFloat(0.0, 100.0) >= g_cvAgentChance.FloatValue)
    {
        return;
    }

    if (team == CS_TEAM_CT)
    {
        int pick = GetRandomInt(0, sizeof(g_AgentModelsCT) - 1);
        strcopy(g_AgentModel[client], PLATFORM_MAX_PATH, g_AgentModelsCT[pick]);
    }
    else
    {
        int pick = GetRandomInt(0, sizeof(g_AgentModelsT) - 1);
        strcopy(g_AgentModel[client], PLATFORM_MAX_PATH, g_AgentModelsT[pick]);
    }
}

void RollSkin(float &wear, int &seed, bool &statTrak, int &kills)
{
    // Wear tiers: FN / MW / FT / WW / BS = 5:5:5:3:2 (total 20).
    int tier = GetRandomInt(1, 20);
    float wearMin;
    float wearMax;

    if (tier <= 5)
    {
        // Factory New: [0, 0.07)
        wearMin = 0.000001;
        wearMax = 0.069999;
    }
    else if (tier <= 10)
    {
        // Minimal Wear: [0.07, 0.15)
        wearMin = 0.070000;
        wearMax = 0.149999;
    }
    else if (tier <= 15)
    {
        // Field-Tested: [0.15, 0.38)
        wearMin = 0.150000;
        wearMax = 0.379999;
    }
    else if (tier <= 18)
    {
        // Well-Worn: [0.38, 0.45)
        wearMin = 0.380000;
        wearMax = 0.449999;
    }
    else
    {
        // Battle-Scarred: [0.45, 1)
        wearMin = 0.450000;
        wearMax = 0.999999;
    }

    wear = GetRandomFloat(wearMin, wearMax);
    seed = GetRandomInt(0, 1000);

    statTrak = false;
    float chance = g_cvStatTrakChance.FloatValue;
    if (chance > 0.0 && GetRandomFloat(0.0, 100.0) < chance)
    {
        statTrak = true;
    }

    int minKills = g_cvStatTrakMinKills.IntValue;
    int maxKills = g_cvStatTrakMaxKills.IntValue;
    if (maxKills < minKills)
    {
        int tmp = minKills;
        minKills = maxKills;
        maxKills = tmp;
    }

    kills = GetRandomInt(minKills, maxKills);
}

// After a weapon is removed or replaced, make sure the participant still holds
// something.  Without this a bot can stay empty-handed (no fire) while its
// other weapons are still in inventory.
stock void EnsureActiveWeapon(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
    {
        return;
    }

    if (HasUsableActiveWeapon(client))
    {
        return;
    }

    for (int slot = CS_SLOT_PRIMARY; slot <= CS_SLOT_KNIFE; slot++)
    {
        int weapon = GetPlayerWeaponSlot(client, slot);
        if (weapon != -1 && IsValidEntity(weapon) && IsWeaponOwnedByClient(client, weapon))
        {
            EquipPlayerWeapon(client, weapon);
            return;
        }
    }
}

stock void ClearRemovedWeaponState(int client, int weapon)
{
    // Removing the active weapon can leave a stale entry in m_hMyWeapons and a
    // dangling m_hActiveWeapon.  The next GivePlayerItem then refuses to put
    // the replacement in the inventory and drops it on the ground.
    int count = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");
    for (int i = 0; i < count; i++)
    {
        if (GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i) == weapon)
        {
            SetEntPropEnt(client, Prop_Send, "m_hMyWeapons", -1, i);
        }
    }

    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (active == weapon || active == -1 || !IsValidEntity(active))
    {
        SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", -1);
    }
}

stock bool HasUsableActiveWeapon(int client)
{
    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    return active != -1 && IsValidEntity(active) && IsWeaponOwnedByClient(client, active);
}

stock bool IsWeaponOwnedByClient(int client, int weapon)
{
    if (client <= 0 || client > MaxClients || !IsValidEntity(weapon))
    {
        return false;
    }

    int count = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");
    for (int i = 0; i < count; i++)
    {
        if (GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i) == weapon)
        {
            return true;
        }
    }

    return false;
}

stock void RequestWeaponEquip(int client, int weapon, bool wasActive)
{
    if (!IsValidEntity(weapon) || !IsWeaponOwnedByClient(client, weapon))
    {
        return;
    }

    // Removing the active weapon leaves a stale m_hActiveWeapon value, so the
    // replacement is never drawn and slot 1/2/3 stops working.
    if (!wasActive && HasUsableActiveWeapon(client))
    {
        return;
    }

    // Fix the server-side active weapon right away, then repeat it once the
    // client has actually received the new entity.
    if (IsPlayerAlive(client))
    {
        EquipPlayerWeapon(client, weapon);
    }

    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(client));
    pack.WriteCell(EntIndexToEntRef(weapon));
    pack.WriteCell(wasActive);
    CreateTimer(0.05, Timer_EquipReplacementWeapon, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_EquipReplacementWeapon(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int userid = view_as<int>(ReadPackCell(pack));
    int ref = view_as<int>(ReadPackCell(pack));
    bool wasActive = view_as<bool>(ReadPackCell(pack));
    delete pack;

    int client = GetClientOfUserId(userid);
    int weapon = EntRefToEntIndex(ref);

    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client)
        || weapon == INVALID_ENT_REFERENCE || !IsWeaponOwnedByClient(client, weapon))
    {
        return Plugin_Stop;
    }

    // A weapon that was not active must not steal the slot the participant
    // picked in the meantime.
    if (!wasActive && HasUsableActiveWeapon(client))
    {
        return Plugin_Stop;
    }

    EquipPlayerWeapon(client, weapon);
    return Plugin_Stop;
}

stock void EnsurePlayerUSP(int client)
{
    if (!g_cvPlayerUSP.BoolValue || IsFakeClient(client) || IsBotController(client)
        || !g_bAssigned[client] || g_bReplacing[client])
    {
        return;
    }

    int pistol = GetPlayerWeaponSlot(client, CS_SLOT_SECONDARY);
    if (pistol == -1 || !IsValidEntity(pistol))
    {
        return;
    }

    char classname[64];
    if (!GetEntityClassname(pistol, classname, sizeof(classname))
        || !StrEqual(classname, "weapon_hkp2000", false))
    {
        return;
    }

    // Human CT starter pistol must always be USP-S.  Do not skip a P2000 just
    // because the spawn-weapon hook already gave it a finish; bots and players
    // who are driving a bot are excluded by the checks above.
    bool wasActive = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon") == pistol;

    g_bReplacing[client] = true;

    bool removed = RemovePlayerItem(client, pistol);
    if (removed)
    {
        ClearRemovedWeaponState(client, pistol);
    }
    if (removed && IsValidEntity(pistol))
    {
        AcceptEntityInput(pistol, "Kill");
    }

    if (removed)
    {
        int newPistol = GivePlayerItem(client, "weapon_usp_silencer");
        if (newPistol != -1 && !IsWeaponOwnedByClient(client, newPistol))
        {
            LogMessage("[BotSkins] %N: weapon_usp_silencer was dropped instead of equipped.", client);
            if (IsValidEntity(newPistol))
            {
                AcceptEntityInput(newPistol, "Kill");
            }
            newPistol = -1;
        }

        if (newPistol != -1)
        {
            ApplyProfileToWeapon(client, newPistol, false);
            RequestWeaponEquip(client, newPistol, wasActive);
        }
        else
        {
            GivePlayerItem(client, "weapon_hkp2000");
            EnsureActiveWeapon(client);
        }
    }

    g_bReplacing[client] = false;
}

stock int ApplyLoadoutToClient(int client, bool force)
{
    if (IsBotController(client) && !g_bBotProfile[client])
    {
        return 0;
    }

    if (IsFakeClient(client) && g_cvBotWeaponChoice.BoolValue)
    {
        EnsurePreferredBotVariants(client, force);
    }

    int changed = 0;
    int count = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");

    for (int i = 0; i < count; i++)
    {
        int weapon = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
        if (weapon != -1 && IsValidEntity(weapon))
        {
            if (ApplyProfileToWeapon(client, weapon, force))
            {
                changed++;
            }
        }
    }

    return changed;
}

stock void EnsurePreferredBotVariants(int client, bool force)
{
    if (!g_bAssigned[client] || g_bReplacing[client])
    {
        return;
    }

    int pistol = GetPlayerWeaponSlot(client, CS_SLOT_SECONDARY);
    if (pistol != -1)
    {
        TryReplaceBotVariant(client, pistol, force);
    }

    int rifle = GetPlayerWeaponSlot(client, CS_SLOT_PRIMARY);
    if (rifle != -1)
    {
        TryReplaceBotVariant(client, rifle, force);
    }
}

stock bool TryReplaceBotVariant(int client, int weapon, bool force)
{
    if (!g_bAssigned[client] || !IsFakeClient(client) || !g_cvBotWeaponChoice.BoolValue
        || g_bReplacing[client] || !IsValidEntity(weapon))
    {
        return false;
    }

    char classname[64];
    if (!GetEntityClassname(weapon, classname, sizeof(classname)))
    {
        return false;
    }

    int desired;
    char desiredClass[64];

    if (StrEqual(classname, "weapon_usp_silencer", false)
        || StrEqual(classname, "weapon_hkp2000", false))
    {
        desired = g_iPistolChoice[client];
        strcopy(desiredClass, sizeof(desiredClass),
            desired == 61 ? "weapon_usp_silencer" : "weapon_hkp2000");
    }
    else if (StrEqual(classname, "weapon_m4a1", false)
        || StrEqual(classname, "weapon_m4a1_silencer", false))
    {
        desired = g_iRifleChoice[client];
        strcopy(desiredClass, sizeof(desiredClass),
            desired == 16 ? "weapon_m4a1" : "weapon_m4a1_silencer");
    }
    else
    {
        return false;
    }

    if (desired <= 0 || GetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex") == desired)
    {
        return false;
    }

    // Never replace a weapon that already has a finish (including a weapon
    // picked up from a player); only replace fresh/unskinned bot weapons.
    if (!force
        && (GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit") > 0
            || GetEntProp(weapon, Prop_Send, "m_iItemIDHigh") > 0))
    {
        return false;
    }

    bool wasActive = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon") == weapon;

    g_bReplacing[client] = true;

    bool removed = RemovePlayerItem(client, weapon);
    if (removed)
    {
        ClearRemovedWeaponState(client, weapon);
    }
    if (removed && IsValidEntity(weapon))
    {
        AcceptEntityInput(weapon, "Kill");
    }

    if (removed)
    {
        int newWeapon = GivePlayerItem(client, desiredClass);
        if (newWeapon != -1 && !IsWeaponOwnedByClient(client, newWeapon))
        {
            LogMessage("[BotSkins] %N: %s was dropped instead of equipped.", client, desiredClass);
            if (IsValidEntity(newWeapon))
            {
                AcceptEntityInput(newWeapon, "Kill");
            }
            newWeapon = -1;
        }

        if (newWeapon != -1)
        {
            ApplyProfileToWeapon(client, newWeapon, false);
            RequestWeaponEquip(client, newWeapon, wasActive);
        }
        else
        {
            // GivePlayerItem failed: restore the original class so the bot
            // does not end up empty-handed.
            GivePlayerItem(client, classname);
            EnsureActiveWeapon(client);
            g_bReplacing[client] = false;
            return false;
        }

        EnsureActiveWeapon(client);
    }

    g_bReplacing[client] = false;
    return removed;
}

stock int FindClassIndex(const char[] classname)
{
    for (int i = 0; i < g_ClassCount; i++)
    {
        if (StrEqual(g_ClassNames[i], classname, false))
        {
            return i;
        }
    }

    return -1;
}

stock bool PaintInClass(int classIndex, int paint)
{
    if (classIndex < 0 || paint <= 0)
    {
        return false;
    }

    ArrayList skins;
    if (!g_hSkins.GetValue(g_ClassNames[classIndex], skins) || skins == null)
    {
        return false;
    }

    for (int i = 0; i < skins.Length; i++)
    {
        if (view_as<int>(skins.Get(i)) == paint)
        {
            return true;
        }
    }

    return false;
}

stock int RandomPaintForClass(int classIndex)
{
    if (classIndex < 0)
    {
        return 0;
    }

    ArrayList skins;
    if (!g_hSkins.GetValue(g_ClassNames[classIndex], skins) || skins == null || skins.Length == 0)
    {
        return 0;
    }

    return view_as<int>(skins.Get(GetRandomInt(0, skins.Length - 1)));
}

stock int SelectPaintForClass(int classIndex)
{
    if (g_cvSkinMode.IntValue == 2 && g_hAllWeaponSkins != null
        && g_hAllWeaponSkins.Length > 0)
    {
        return view_as<int>(g_hAllWeaponSkins.Get(
            GetRandomInt(0, g_hAllWeaponSkins.Length - 1)));
    }

    return RandomPaintForClass(classIndex);
}

stock bool PaintInAllWeaponSkins(int paint)
{
    if (paint <= 0 || g_hAllWeaponSkins == null)
    {
        return false;
    }

    for (int i = 0; i < g_hAllWeaponSkins.Length; i++)
    {
        if (view_as<int>(g_hAllWeaponSkins.Get(i)) == paint)
        {
            return true;
        }
    }

    return false;
}

stock int SelectKnifePaint(const char[] classname)
{
    if (g_cvSkinMode.IntValue == 2 && g_hAllWeaponSkins != null
        && g_hAllWeaponSkins.Length > 0)
    {
        return view_as<int>(g_hAllWeaponSkins.Get(
            GetRandomInt(0, g_hAllWeaponSkins.Length - 1)));
    }

    ArrayList skins;
    if (!g_hSkins.GetValue(classname, skins) || skins == null || skins.Length == 0)
    {
        return 0;
    }

    return view_as<int>(skins.Get(GetRandomInt(0, skins.Length - 1)));
}

stock bool ApplyProfileToWeapon(int client, int weapon, bool force)
{
    if ((IsBotController(client) && !g_bBotProfile[client])
        || !g_bAssigned[client] || !IsValidEntity(weapon))
    {
        return false;
    }

    char classname[64];
    if (!GetEntityClassname(weapon, classname, sizeof(classname)))
    {
        return false;
    }

    if (IsKnifeClass(classname))
    {
        return ApplyKnifeProfile(client, weapon, force);
    }

    // Look up the class name directly.  This is deliberately not cached by an
    // index map: every paint id must come from this exact weapon class's list.
    int classIndex = FindClassIndex(classname);
    bool isGlock = StrEqual(classname, "weapon_glock", false);
    int paint = classIndex >= 0 ? g_iPaint[client][classIndex] : 0;

    bool profilePaintValid = (g_cvSkinMode.IntValue == 2)
        ? PaintInAllWeaponSkins(paint)
        : (classIndex >= 0 && PaintInClass(classIndex, paint));

    // If a profile is missing or stale, pick a replacement using the active
    // mode: mode 1 = exact class list, mode 2 = global weapon paint pool.
    if (!profilePaintValid)
    {
        int replacement = SelectPaintForClass(classIndex);
        if (replacement <= 0)
        {
            return false;
        }

        paint = replacement;
        if (classIndex >= 0)
        {
            g_iPaint[client][classIndex] = replacement;

            float wear;
            int seed;
            bool statTrak;
            int kills;
            RollSkin(wear, seed, statTrak, kills);
            g_fWear[client][classIndex] = wear;
            g_iSeed[client][classIndex] = seed;
            g_bStatTrak[client][classIndex] = statTrak;
            g_iKills[client][classIndex] = kills;
        }
    }

    // Defensive T Glock fallback, still mode-aware.
    if (paint <= 0 && isGlock)
    {
        if (classIndex >= 0)
        {
            paint = SelectPaintForClass(classIndex);
        }

        if (paint <= 0)
        {
            ArrayList glockSkins;
            if (g_hSkins.GetValue("weapon_glock", glockSkins) && glockSkins != null
                && glockSkins.Length > 0)
            {
                paint = view_as<int>(glockSkins.Get(GetRandomInt(0, glockSkins.Length - 1)));
            }
        }

        if (paint > 0 && classIndex >= 0)
        {
            g_iPaint[client][classIndex] = paint;
        }

        if (paint <= 0)
        {
            return false;
        }
    }

    if (paint <= 0)
    {
        return false;
    }

    int currentPaint = GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit");
    int currentItemID = GetEntProp(weapon, Prop_Send, "m_iItemIDHigh");

    // Never overwrite a valid finish that is already on the weapon.  If the
    // current paint id is not part of this weapon's list, treat it as invalid
    // and replace it with one from the correct list.
    bool currentPaintValid = (g_cvSkinMode.IntValue == 2)
        ? PaintInAllWeaponSkins(currentPaint)
        : (classIndex >= 0 && PaintInClass(classIndex, currentPaint));
    if (!force && currentPaint > 0 && currentPaintValid)
    {
        return false;
    }

    // If a bot weapon was dropped and the engine cleared its fallback data
    // during the transfer, put the bot's cached finish back.
    if (!force && currentPaint == 0 && !IsFakeClient(client)
        && weapon >= 0 && weapon < MAX_WEAPON_DATA
        && g_iCacheRef[weapon] == EntIndexToEntRef(weapon)
        && g_iCachePaint[weapon] > 0)
    {
        ApplySkin(
            weapon,
            client,
            g_iCachePaint[weapon],
            g_fCacheWear[weapon],
            g_iCacheSeed[weapon],
            g_bCacheStatTrak[weapon],
            g_iCacheKills[weapon],
            false,
            false);
        return true;
    }

    if (!force && currentPaint == paint && currentItemID > 0)
    {
        return false;
    }

    if (paint <= 0)
    {
        paint = 38; // Glock-18 | Fade, a safe legacy finish
    }

    float wear = classIndex >= 0 ? g_fWear[client][classIndex] : 0.05;
    int seed = classIndex >= 0 ? g_iSeed[client][classIndex] : 0;
    bool statTrak = classIndex >= 0 ? g_bStatTrak[client][classIndex] : false;
    int kills = classIndex >= 0 ? g_iKills[client][classIndex] : 0;

    ApplySkin(
        weapon,
        client,
        paint,
        wear,
        seed,
        statTrak,
        kills,
        false,
        IsFakeClient(client));

    return true;
}

stock void ApplyKnifePaint(int client, int weapon)
{
    SetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex", g_iKnifeDef[client]);
    ApplySkin(
        weapon,
        client,
        g_iKnifePaint[client],
        g_fKnifeWear[client],
        g_iKnifeSeed[client],
        g_bKnifeStatTrak[client],
        g_iKnifeKills[client],
        true,
        false);
}

stock bool ApplyKnifeProfile(int client, int weapon, bool force)
{
    // While a human is driving a bot, never reskin its knife.
    if (IsBotController(client))
    {
        return false;
    }

    int defIndex = g_iKnifeDef[client];
    int paint = g_iKnifePaint[client];

    if (defIndex <= 0 || paint <= 0 || !IsValidEntity(weapon))
    {
        return false;
    }

    int currentDef = GetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex");
    int currentPaint = GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit");
    int currentItemID = GetEntProp(weapon, Prop_Send, "m_iItemIDHigh");

    if (!force)
    {
        // Keep a knife that already has another finish (for example a bot
        // knife the player just picked up); spawn/reroll paths use force=true.
        if (currentPaint > 0 && (currentPaint != paint || currentDef != defIndex))
        {
            return false;
        }

        if (currentPaint == paint && currentItemID > 0 && currentDef == defIndex)
        {
            return false;
        }
    }

    // CS:GO keeps the native weapon_knife / weapon_knife_t entity in the knife
    // slot.  Giving a weapon_knife_* entity with GivePlayerItem leaves it on
    // the ground instead of equipping it, which is what made the generated
    // knife impossible to hold or pick up.  The client picks the knife model
    // and finish from the item definition index, so write it on the knife the
    // participant already owns.
    ApplyKnifePaint(client, weapon);
    return true;
}

stock void ApplyAgentModel(int client)
{
    if (!IsFakeClient(client) && !IsBotController(client))
    {
        return;
    }

    if ((IsBotController(client) && !g_bBotProfile[client]) || !IsPlayerAlive(client))
    {
        return;
    }

    if (g_AgentModel[client][0] == '\0')
    {
        // Clear a stale enemy-team model after a team switch.  Use the plain
        // team default instead of leaving the old agent model on the player.
        if (GetClientTeam(client) == CS_TEAM_CT)
        {
            SetEntityModel(client, g_AgentModelsCT[0]);
        }
        else if (GetClientTeam(client) == CS_TEAM_T)
        {
            SetEntityModel(client, g_AgentModelsT[0]);
        }
        return;
    }

    SetEntityModel(client, g_AgentModel[client]);
}

stock bool ApplyMusicKit(int client)
{
    if (!IsClientInGame(client) || !g_bAssigned[client] || !g_cvMusic.BoolValue
        || g_iMusicKit[client] <= 0 || (IsBotController(client) && !g_bBotProfile[client]))
    {
        return false;
    }

    if (!HasEntProp(client, Prop_Send, "m_unMusicID"))
    {
        return false;
    }

    // m_unMusicID is a 2-byte unsigned field on CCSPlayer.  It can be updated
    // while dead too, so a swap command does not silently defer to next spawn.
    SetEntProp(client, Prop_Send, "m_unMusicID", g_iMusicKit[client], 2);
    return GetEntProp(client, Prop_Send, "m_unMusicID", 2) == g_iMusicKit[client];
}

stock void RemoveClientGloveEntities(int client)
{
    // Capture the engine-tracked glove before clearing the handle.  Some
    // spawn-created wearables have no owner field, so the reference itself is
    // the most reliable way to find the original glove.
    if (HasEntProp(client, Prop_Send, "m_hMyWearables"))
    {
        // m_hMyWearables can be an array.  GetEntPropEnt defaults to element
        // zero, so enumerate and clear every handle rather than leaving an
        // original glove in a later slot.
        int wearableCount = GetEntPropArraySize(client, Prop_Send, "m_hMyWearables");
        if (wearableCount < 1)
        {
            wearableCount = 1;
        }

        for (int slot = 0; slot < wearableCount; slot++)
        {
            int tracked = GetEntPropEnt(client, Prop_Send, "m_hMyWearables", slot);
            if (tracked > MaxClients && IsValidEntity(tracked))
            {
                char trackedClass[64];
                if (GetEntityClassname(tracked, trackedClass, sizeof(trackedClass))
                    && StrEqual(trackedClass, "wearable_item", false))
                {
                    if (HasEntProp(tracked, Prop_Data, "m_hParent"))
                    {
                        SetEntPropEnt(tracked, Prop_Data, "m_hParent", -1);
                    }
                    if (HasEntProp(tracked, Prop_Data, "m_hMoveParent"))
                    {
                        SetEntPropEnt(tracked, Prop_Data, "m_hMoveParent", -1);
                    }
                    AcceptEntityInput(tracked, "Kill");
                    RemoveEntity(tracked);
                }
            }

            SetEntPropEnt(client, Prop_Send, "m_hMyWearables", -1, slot);
        }
    }

    for (int ent = MaxClients + 1; ent < GetMaxEntities(); ent++)
    {
        if (!IsValidEntity(ent))
        {
            continue;
        }

        char classname[64];
        if (!GetEntityClassname(ent, classname, sizeof(classname))
            || !StrEqual(classname, "wearable_item", false))
        {
            continue;
        }

        int owner = HasEntProp(ent, Prop_Data, "m_hOwnerEntity")
            ? GetEntPropEnt(ent, Prop_Data, "m_hOwnerEntity") : -1;
        int parent = HasEntProp(ent, Prop_Data, "m_hParent")
            ? GetEntPropEnt(ent, Prop_Data, "m_hParent") : -1;
        int moveParent = HasEntProp(ent, Prop_Data, "m_hMoveParent")
            ? GetEntPropEnt(ent, Prop_Data, "m_hMoveParent") : -1;
        int ownerSend = HasEntProp(ent, Prop_Send, "m_hOwnerEntity")
            ? GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") : -1;
        int parentSend = HasEntProp(ent, Prop_Send, "m_hParent")
            ? GetEntPropEnt(ent, Prop_Send, "m_hParent") : -1;
        int moveParentSend = HasEntProp(ent, Prop_Send, "m_hMoveParent")
            ? GetEntPropEnt(ent, Prop_Send, "m_hMoveParent") : -1;

        if (owner != client && parent != client && moveParent != client
            && ownerSend != client && parentSend != client && moveParentSend != client)
        {
            continue;
        }

        if (HasEntProp(ent, Prop_Data, "m_hParent"))
        {
            SetEntPropEnt(ent, Prop_Data, "m_hParent", -1);
        }
        if (HasEntProp(ent, Prop_Data, "m_hMoveParent"))
        {
            SetEntPropEnt(ent, Prop_Data, "m_hMoveParent", -1);
        }
        AcceptEntityInput(ent, "Kill");
        RemoveEntity(ent);
    }
}

// Only the local player's first-person arms depend on this refresh.  Bots are
// never refreshed: toggling a bot's active weapon left some bots empty-handed.
stock void RefreshActiveWeapon(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client)
        || IsFakeClient(client) || !IsPlayerAlive(client) || g_bRefreshPending[client])
    {
        return;
    }

    int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (weapon <= MaxClients || !IsValidEntity(weapon))
    {
        return;
    }

    // Clear the active weapon for one update, then select it again.  This is
    // the same refresh the gloves reference plugin uses to rebuild the arms.
    g_bRefreshPending[client] = true;
    DataPack pack = new DataPack();
    pack.WriteCell(GetClientUserId(client));
    pack.WriteCell(EntIndexToEntRef(weapon));
    SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", -1);
    CreateTimer(0.10, Timer_RestoreActiveWeapon, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_RestoreActiveWeapon(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int userid = ReadPackCell(pack);
    int ref = ReadPackCell(pack);
    delete pack;

    int client = GetClientOfUserId(userid);
    if (client <= 0 || client > MaxClients)
    {
        return Plugin_Stop;
    }

    g_bRefreshPending[client] = false;

    int weapon = EntRefToEntIndex(ref);
    if (weapon == INVALID_ENT_REFERENCE || !IsClientInGame(client) || !IsPlayerAlive(client))
    {
        return Plugin_Stop;
    }

    // If the player already switched to another weapon while the refresh was
    // pending, leave that choice alone.  Forcing the old weapon back here is
    // what left the first-person model stuck mid-switch.
    int current = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    if (current != -1 && current != weapon)
    {
        return Plugin_Stop;
    }

    SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);
    if (weapon > 0 && weapon < MAX_WEAPON_DATA)
    {
        g_iShownRef[weapon] = ref;
    }

    return Plugin_Stop;
}

stock void ScheduleWearableCheck(int ref, int stage)
{
    if (ref == INVALID_ENT_REFERENCE || stage > 3)
    {
        return;
    }

    float delay = 0.05;
    if (stage == 1)
    {
        delay = 0.30;
    }
    else if (stage == 2)
    {
        delay = 1.00;
    }
    else if (stage == 3)
    {
        delay = 2.00;
    }

    DataPack pack = new DataPack();
    pack.WriteCell(ref);
    pack.WriteCell(stage);
    CreateTimer(delay, Timer_CheckWearable, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_CheckWearable(Handle timer, DataPack pack)
{
    ResetPack(pack);
    int ref = ReadPackCell(pack);
    int stage = ReadPackCell(pack);
    delete pack;

    int ent = EntRefToEntIndex(ref);
    if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
    {
        return Plugin_Stop;
    }

    int owner = FindWearableOwner(ent);
    if (owner <= 0)
    {
        ScheduleWearableCheck(ref, stage + 1);
        return Plugin_Stop;
    }

    // Keep the glove this plugin just created.  Anything else attached to a
    // participant is the engine's glove and is removed.
    if (g_iOwnGloveRef[owner] == ref || !g_cvGloves.BoolValue || !CanSkinClient(owner))
    {
        return Plugin_Stop;
    }

    RemoveForeignGlove(owner, ent);
    RefreshActiveWeapon(owner);
    return Plugin_Stop;
}

stock int GetWearableClientLink(int ent, PropType type, const char[] prop)
{
    if (!HasEntProp(ent, type, prop))
    {
        return 0;
    }

    int value = GetEntPropEnt(ent, type, prop);
    if (value > 0 && value <= MaxClients && IsClientInGame(value))
    {
        return value;
    }

    return 0;
}

stock int FindWearableOwner(int ent)
{
    int owner = GetWearableClientLink(ent, Prop_Send, "m_hOwnerEntity");
    if (owner == 0)
    {
        owner = GetWearableClientLink(ent, Prop_Data, "m_hOwnerEntity");
    }
    if (owner == 0)
    {
        owner = GetWearableClientLink(ent, Prop_Send, "m_hParent");
    }
    if (owner == 0)
    {
        owner = GetWearableClientLink(ent, Prop_Data, "m_hParent");
    }
    if (owner == 0)
    {
        owner = GetWearableClientLink(ent, Prop_Data, "m_hMoveParent");
    }
    if (owner == 0)
    {
        owner = GetWearableClientLink(ent, Prop_Send, "m_hMoveParent");
    }

    return owner;
}

stock void RemoveForeignGlove(int client, int ent)
{
    int slots = GetEntPropArraySize(client, Prop_Send, "m_hMyWearables");
    if (slots < 1)
    {
        slots = 1;
    }

    for (int slot = 0; slot < slots; slot++)
    {
        if (GetEntPropEnt(client, Prop_Send, "m_hMyWearables", slot) == ent)
        {
            SetEntPropEnt(client, Prop_Send, "m_hMyWearables", -1, slot);
        }
    }

    if (HasEntProp(ent, Prop_Data, "m_hParent"))
    {
        SetEntPropEnt(ent, Prop_Data, "m_hParent", -1);
    }
    if (HasEntProp(ent, Prop_Data, "m_hMoveParent"))
    {
        SetEntPropEnt(ent, Prop_Data, "m_hMoveParent", -1);
    }
    AcceptEntityInput(ent, "Kill");
}

stock void ApplyGloves(int client)
{
    if (!g_bAssigned[client] || !g_cvGloves.BoolValue || !IsPlayerAlive(client)
        || (IsBotController(client) && !g_bBotProfile[client]))
    {
        return;
    }

    int modelIndex = g_iGloveModel[client];
    int skin = g_iGloveSkin[client];

    if (modelIndex < 0 || modelIndex >= sizeof(g_iGloveModels) || skin <= 0)
    {
        return;
    }

    // Remove every wearable owned by this client, not just the one currently
    // referenced by m_hMyWearables.  Orphaned glove entities are what leave a
    // second first-/third-person glove model stacked on the player.
    RemoveClientGloveEntities(client);

    SetEntProp(client, Prop_Send, "m_nBody", 1);

    int ent = CreateEntityByName("wearable_item");
    if (ent == -1)
    {
        return;
    }

    SetEntPropEnt(client, Prop_Send, "m_hMyWearables", ent);
    SetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex", g_iGloveModels[modelIndex]);
    SetEntProp(ent, Prop_Send, "m_nFallbackPaintKit", skin);
    SetEntPropFloat(ent, Prop_Send, "m_flFallbackWear", g_fGloveWear[client]);
    SetEntProp(ent, Prop_Send, "m_nFallbackSeed", g_iGloveSeed[client]);
    SetEntProp(ent, Prop_Send, "m_iItemIDLow", 2048);
    SetEntProp(ent, Prop_Send, "m_bInitialized", 1);
    SetEntPropEnt(ent, Prop_Data, "m_hParent", client);
    SetEntPropEnt(ent, Prop_Data, "m_hOwnerEntity", client);
    SetEntPropEnt(ent, Prop_Data, "m_hMoveParent", client);
    DispatchSpawn(ent);
    SetEntProp(client, Prop_Send, "m_nBody", 1);

    // Record this entity so the native-glove watcher leaves it alone, then
    // re-select the weapon so the first-person arms are rebuilt with it.
    g_iOwnGloveRef[client] = EntIndexToEntRef(ent);
    RefreshActiveWeapon(client);
}

stock void ApplySkin(
    int weapon,
    int client,
    int paint,
    float wear,
    int seed,
    bool statTrak,
    int kills,
    bool isKnife,
    bool cache)
{
    // Match the mature weapon-paint mods: a fallback finish uses item ID
    // low = -1 and item ID high = 0.  Writing a synthetic high id makes the
    // client try to resolve a non-existent inventory item and ignore the
    // fallback paint, which is why the weapon could show paint > 0 but no
    // skin in-game.
    SetEntProp(weapon, Prop_Send, "m_iItemIDLow", -1);
    SetEntProp(weapon, Prop_Send, "m_iItemIDHigh", 0);
    SetEntProp(weapon, Prop_Send, "m_iAccountID", 0);
    SetEntProp(weapon, Prop_Send, "m_bInitialized", 1);
    SetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity", client);
    SetEntPropEnt(weapon, Prop_Send, "m_hPrevOwner", -1);
    // Default is no StatTrak.  The ConVar can opt back in, but when it is 0
    // even a stale loadout cannot put StatTrak on an initial/purchased weapon.
    if (g_cvStatTrakChance.FloatValue <= 0.0)
    {
        statTrak = false;
    }

    SetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit", paint);
    SetEntPropFloat(weapon, Prop_Send, "m_flFallbackWear", wear);
    SetEntProp(weapon, Prop_Send, "m_nFallbackSeed", seed);
    SetEntProp(weapon, Prop_Send, "m_nFallbackStatTrak", statTrak ? kills : -1);

    if (isKnife)
    {
        SetEntProp(weapon, Prop_Send, "m_iEntityQuality", 3);
    }
    else
    {
        SetEntProp(weapon, Prop_Send, "m_iEntityQuality", statTrak ? 9 : 0);
    }

    // Do not mutate m_hWeaponWorldModel here.  On CS:GO Legacy it can make
    // the observed player lose the third-person weapon/arms model.
    if (cache)
    {
        CacheWeapon(weapon, paint, wear, seed, statTrak, kills);
    }

    // Clear the shown mark.  Writes now happen at equip time, so the weapon is
    // not re-selected here; re-selecting a weapon in hand caused the stuck
    // weapon-switch animation.
    if (weapon > 0 && weapon < MAX_WEAPON_DATA)
    {
        g_iShownRef[weapon] = 0;
    }
}

stock void CacheWeapon(int weapon, int paint, float wear, int seed, bool statTrak, int kills)
{
    if (weapon < 0 || weapon >= MAX_WEAPON_DATA)
    {
        return;
    }

    g_iCacheRef[weapon] = EntIndexToEntRef(weapon);
    g_iCachePaint[weapon] = paint;
    g_fCacheWear[weapon] = wear;
    g_iCacheSeed[weapon] = seed;
    g_bCacheStatTrak[weapon] = statTrak;
    g_iCacheKills[weapon] = kills;
}

public Action Command_BotCheck(int client, int args)
{
    int checked = 0;
    int newlyAssigned = 0;
    int weapons = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || !IsFakeClient(i) || IsBotController(i))
        {
            continue;
        }

        checked++;

        bool wasAssigned = g_bAssigned[i];
        if (!wasAssigned)
        {
            AssignLoadout(i);
            newlyAssigned++;
        }

        AssignAgentIfNeeded(i);
        weapons += ApplyLoadoutToClient(i, false);
        ApplyGloves(i);
        ApplyAgentModel(i);
        ApplyMusicKit(i);
    }

    ReplyToCommand(
        client,
        "[BotSkins] Bot check: %d bot(s), %d newly assigned, %d weapon(s) updated.",
        checked, newlyAssigned, weapons);

    return Plugin_Handled;
}

public Action Command_All(int client, int args)
{
    bool enable = true;

    if (args >= 1)
    {
        char arg[16];
        GetCmdArg(1, arg, sizeof(arg));
        enable = !(StrEqual(arg, "0", false)
            || StrEqual(arg, "off", false)
            || StrEqual(arg, "false", false));
    }

    SetConVarBool(g_cvEnabled, enable);
    SetConVarBool(g_cvPlayers, enable);
    SetConVarBool(g_cvGloves, enable);
    SetConVarBool(g_cvKnives, enable);
    SetConVarBool(g_cvBotWeaponChoice, enable);

    int participants = 0;
    int weapons = 0;

    if (enable)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (!IsClientInGame(i) || !CanSkinClient(i) || IsBotController(i))
            {
                continue;
            }

            AssignLoadout(i);
            AssignAgentIfNeeded(i);
            weapons += ApplyLoadoutToClient(i, true);
            ApplyGloves(i);
            ApplyAgentModel(i);
            ApplyMusicKit(i);
            participants++;
        }
    }

    ReplyToCommand(
        client,
        "[BotSkins] All features %s (players=%d, gloves=%d, knives=%d, bot_choice=%d). %d participant(s), %d weapon(s).",
        enable ? "enabled" : "disabled",
        g_cvPlayers.BoolValue,
        g_cvGloves.BoolValue,
        g_cvKnives.BoolValue,
        g_cvBotWeaponChoice.BoolValue,
        participants,
        weapons);

    return Plugin_Handled;
}

public Action Command_Reroll(int client, int args)
{
    int target = -1;

    if (args >= 1)
    {
        char pattern[64];
        GetCmdArg(1, pattern, sizeof(pattern));
        target = FindTarget(client, pattern, false, false);

        if (target == -1)
        {
            return Plugin_Handled;
        }
    }

    int participants = 0;
    int weapons = 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
        {
            continue;
        }

        if (target != -1 && i != target)
        {
            continue;
        }

        if (target == -1 && !CanSkinClient(i))
        {
            continue;
        }

        if (IsBotController(i))
        {
            continue;
        }

        AssignLoadout(i);
        AssignAgentIfNeeded(i);
        int changed = ApplyLoadoutToClient(i, true);
        ApplyGloves(i);
        ApplyAgentModel(i);
        ApplyMusicKit(i);
        participants++;
        weapons += changed;
    }

    if (g_cvNotify.BoolValue)
    {
        ReplyToCommand(client, "[BotSkins] Rerolled %d weapon(s) on %d participant(s).", weapons, participants);
    }

    return Plugin_Handled;
}

public Action Command_Debug(int client, int args)
{
    // Players toggle their own inspect/debug chat output here (default off).
    // The server console has no toggle and always prints the full state.
    if (client > 0 && client <= MaxClients && IsClientInGame(client))
    {
        bool enable = !g_bDebugOutput[client];
        if (args >= 1)
        {
            char arg[8];
            GetCmdArg(1, arg, sizeof(arg));
            enable = !(StrEqual(arg, "0") || StrEqual(arg, "off", false)
                || StrEqual(arg, "false", false));
        }

        g_bDebugOutput[client] = enable;
        ReplyToCommand(client, "[BotSkins] Debug output %s. Inspect-key messages are %s.",
            enable ? "ON" : "OFF", enable ? "shown in chat" : "hidden");
        if (!enable)
        {
            return Plugin_Handled;
        }
    }

    ReplyToCommand(client,
        "[BotSkins] v%s mode=%d gni=%d classes=%d global_weapons=%d global_gloves=%d",
        PLUGIN_VERSION,
        g_cvSkinMode.IntValue,
        g_bGNIReady ? 1 : 0,
        g_ClassCount,
        g_hAllWeaponSkins != null ? g_hAllWeaponSkins.Length : 0,
        g_hAllGloveSkins != null ? g_hAllGloveSkins.Length : 0);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
        {
            continue;
        }

        int weapon = GetEntPropEnt(i, Prop_Send, "m_hActiveWeapon");
        char classname[64] = "none";
        int classIndex = -1;
        int paint = 0;
        if (weapon != -1 && IsValidEntity(weapon))
        {
            GetEntityClassname(weapon, classname, sizeof(classname));
            classIndex = FindClassIndex(classname);
            paint = GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit");
        }

        int musicNet = HasEntProp(i, Prop_Send, "m_unMusicID")
            ? GetEntProp(i, Prop_Send, "m_unMusicID", 2) : -1;
        int wearable = HasEntProp(i, Prop_Send, "m_hMyWearables")
            ? GetEntPropEnt(i, Prop_Send, "m_hMyWearables") : -1;

        ReplyToCommand(
            client,
            "[BotSkins] #%d %N team=%d fake=%d assigned=%d botprofile=%d controlling=%d alive=%d active=%s classIndex=%d paint=%d music=%d/%d wearable=%d",
            i, i, GetClientTeam(i), IsFakeClient(i), g_bAssigned[i],
            g_bBotProfile[i], IsBotController(i), IsPlayerAlive(i),
            classname, classIndex, paint, g_iMusicKit[i], musicNet, wearable);
    }

    return Plugin_Handled;
}

public Action Command_PickupKnife(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
    {
        return Plugin_Handled;
    }

    if (TryPickupKnife(client, 300.0))
    {
        ReplyToCommand(client, "[BotSkins] Picked up the nearest knife.");
    }
    else
    {
        ReplyToCommand(client, "[BotSkins] No dropped knife found within 300 units.");
    }

    return Plugin_Handled;
}

// Music kit definition indices 3-70 are every kit CS:GO Legacy gives a name.
// The list is built from items_game.txt (which splits music_definitions over
// several blocks) matched against csgo_schinese.txt.
// 1 (valve_cs2_01) and 2 (valve_csgo_02) exist but have no localized name in
// any language file, so they cannot be listed.
#define MUSIC_KIT_FIRST_ID 3
#define MUSIC_KIT_COUNT    68

char g_MusicKitNames[MUSIC_KIT_COUNT][64] =
{
    "Daniel Sadowski - 深红突击",                  // 3
    "Noisia - 尖峰时刻",                          // 4
    "Robert Allaire - 叛乱",                      // 5
    "Sean Murray - A*D*8",                        // 6
    "Feed Me - 如日中天",                         // 7
    "Dren - 骷髅爆破",                            // 8
    "Austin Wintory - 沙漠之焰",                  // 9
    "Sasha - 地球末夜",                           // 10
    "Skog - 金属",                                // 11
    "Midnight Riders - 圣诞之欲",                 // 12
    "Matt Lange - 同型节奏",                      // 13
    "Mateo Messina - 无人之境",                   // 14
    "多名作曲家 - 迈阿密热线",                    // 15
    "Daniel Sadowski - 绝对统御",                 // 16
    "Damjan Mravunac - 塔罗斯的法则",             // 17
    "Proxy - 万夫莫敌包",                         // 18
    "Ki:Theory - 莫洛托夫烈火",                   // 19
    "Troels Folmann - 超爆话筒",                  // 20
    "Kelly Bailey - 有害物质环境",                // 21
    "Skog - II-爆头",                             // 22
    "Daniel Sadowski - 8 位音乐盒",               // 23
    "AWOLNATION - 就是我",                        // 24
    "Mord Fustang - 永恒之钻",                    // 25
    "Michael Bross - 大举入侵！",                 // 26
    "Ian Hultquist - 雄狮之口",                   // 27
    "New Beat Fund - 海绵手指",                   // 28
    "Beartooth - 令人发指",                       // 29
    "Lennie Moore - 爪哇哈瓦那放克乐",            // 30
    "Darude - CSGO 精彩时刻",                     // 31
    "Beartooth - 咄咄逼人",                       // 32
    "Blitz Kids - 有为青年",                      // 33
    "Hundredth - 冲破藩篱",                       // 34
    "Neck Deep - 人生何处不青山",                 // 35
    "Roam - 决心",                                // 36
    "Twin Atlantic - GLA",                        // 37
    "Skog - III-竞技场",                          // 38
    "The Verkkars - EZ4ENCE",                     // 39
    "《光环：士官长合集》",                        // 40
    "Scarlxrd: 疤王",                             // 41
    "《半衰期：爱莉克斯》，反叛者",                // 42
    "Austin Wintory - 巴克拉姆",                  // 43
    "Dren - 枪炮卷饼卡车",                        // 44
    "Daniel Sadowski - 巨龙之眼",                 // 45
    "Tree Adams 和 Ben Bromfield - M.U.D.D. 军团", // 46
    "Tim Huling - 新黑色电影",                    // 47
    "Sam Marshall - 大胆尝试",                    // 48
    "Matt Levine - 漂泊者",                       // 49
    "Amon Tobin - 尘归尘",                        // 50
    "Darren Korb，黑帝斯音乐盒",                  // 51
    "Neck Deep - 躺平青年",                       // 52
    "Scarlxrd - 电锯·追命",                       // 53
    "Austin Wintory - 咖啡拉花",                  // 54
    "Chipzel - 黄色魔法",                         // 55
    "Freaky DNA - 征服",                          // 56
    "Jesse Harlin - 战火星空",                    // 57
    "Laura Shigihara - 好好干，好好活",           // 58
    "Sarah Schachner - 蜂鸟",                     // 59
    "bbno$ - 你急了！",                           // 60
    "The Verkkars & n0thing - 闪光舞",            // 61
    "3kliksphilip - 追溯起源",                    // 62
    "Humanity's Last Breath - 虚空",              // 63
    "Juelz - 神枪手",                             // 64
    "Knock2 - 冲击星*",                           // 65
    "Meechy Darko - 哥特浮华",                    // 66
    "Sullivan King - 困兽",                       // 67
    "完美世界 - 花脸",                            // 68
    "Denzel Curry - 终极",                        // 69
    "CS:GO"                                       // 70
};

stock int FindMusicKitIndex(int id)
{
    if (id < MUSIC_KIT_FIRST_ID || id >= MUSIC_KIT_FIRST_ID + MUSIC_KIT_COUNT)
    {
        return -1;
    }

    return id - MUSIC_KIT_FIRST_ID;
}

stock void GetMusicKitName(int id, char[] buffer, int maxlen)
{
    if (id <= 0)
    {
        strcopy(buffer, maxlen, "未设置");
        return;
    }

    int index = FindMusicKitIndex(id);
    if (index < 0)
    {
        Format(buffer, maxlen, "未知音乐盒 #%d", id);
        return;
    }

    strcopy(buffer, maxlen, g_MusicKitNames[index]);
}

stock int GetRandomMusicKitId(int exclude)
{
    int id = MUSIC_KIT_FIRST_ID + GetRandomInt(0, MUSIC_KIT_COUNT - 1);
    if (exclude <= 0)
    {
        return id;
    }

    for (int tries = 0; tries < 8 && id == exclude; tries++)
    {
        id = MUSIC_KIT_FIRST_ID + GetRandomInt(0, MUSIC_KIT_COUNT - 1);
    }

    if (id == exclude)
    {
        id = MUSIC_KIT_FIRST_ID + ((exclude - MUSIC_KIT_FIRST_ID + 1) % MUSIC_KIT_COUNT);
    }

    return id;
}

stock void SwapTargetMusicKit(int issuer, int target, int kitId)
{
    if (!IsClientInGame(target) || !CanSkinClient(target)
        || !g_cvMusic.BoolValue || IsBotController(target))
    {
        ReplyToCommand(issuer, "[BotSkins] 该目标未启用音乐盒。");
        return;
    }

    if (!g_bAssigned[target])
    {
        AssignLoadout(target);
    }

    int nextKit = kitId;
    if (nextKit <= 0)
    {
        nextKit = GetRandomMusicKitId(g_iMusicKit[target]);
    }
    else if (FindMusicKitIndex(nextKit) < 0)
    {
        ReplyToCommand(issuer, "[BotSkins] 没有编号 %d 的音乐盒，用 !swaplist 查看可用编号。", nextKit);
        return;
    }

    g_iMusicKit[target] = nextKit;

    char kitName[64];
    GetMusicKitName(nextKit, kitName, sizeof(kitName));

    if (ApplyMusicKit(target))
    {
        ReplyToCommand(issuer, "[BotSkins] %N 的音乐盒已切换为 %s。", target, kitName);
    }
    else
    {
        ReplyToCommand(issuer, "[BotSkins] 已记录 %s，但 m_unMusicID 写入失败。", kitName);
    }
}

public Action Command_SwapMusicKit(int client, int args)
{
    int target = client;
    int kitId = 0;

    if (client == 0)
    {
        if (args < 1)
        {
            ReplyToCommand(client, "[BotSkins] 控制台用法：swap <玩家> [音乐盒编号]");
            return Plugin_Handled;
        }

        char pattern[64];
        GetCmdArg(1, pattern, sizeof(pattern));
        target = FindTarget(client, pattern, false, false);
        if (target == -1)
        {
            return Plugin_Handled;
        }

        if (args >= 2)
        {
            char buffer[16];
            GetCmdArg(2, buffer, sizeof(buffer));
            kitId = StringToInt(buffer);
        }
    }
    else
    {
        if (client < 0 || client > MaxClients || !IsClientInGame(client))
        {
            return Plugin_Handled;
        }

        if (args >= 1)
        {
            char buffer[16];
            GetCmdArg(1, buffer, sizeof(buffer));
            kitId = StringToInt(buffer);
        }
    }

    SwapTargetMusicKit(client, target, kitId);
    return Plugin_Handled;
}

public Action Command_SwapList(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        return Plugin_Handled;
    }

    if (!CanSkinClient(client) || !g_cvMusic.BoolValue)
    {
        ReplyToCommand(client, "[BotSkins] 音乐盒功能当前已关闭。");
        return Plugin_Handled;
    }

    Menu menu = new Menu(MenuHandler_MusicKitList);
    menu.SetTitle("音乐盒编号与名称（共 %d 个）", MUSIC_KIT_COUNT);

    char info[16];
    char display[96];
    for (int i = 0; i < MUSIC_KIT_COUNT; i++)
    {
        int kitId = MUSIC_KIT_FIRST_ID + i;
        IntToString(kitId, info, sizeof(info));
        Format(display, sizeof(display), "%d - %s", kitId, g_MusicKitNames[i]);
        menu.AddItem(info, display);
    }

    menu.ExitButton = true;
    menu.Display(client, MENU_TIME_FOREVER);

    char currentName[64];
    GetMusicKitName(g_iMusicKit[client], currentName, sizeof(currentName));
    PrintToChat(client, "[BotSkins] 共 %d 个音乐盒，当前：%s。选择一项即可切换。",
        MUSIC_KIT_COUNT, currentName);

    return Plugin_Handled;
}

public int MenuHandler_MusicKitList(Menu menu, MenuAction action, int client, int item)
{
    if (action == MenuAction_Select)
    {
        char info[16];
        menu.GetItem(item, info, sizeof(info));

        if (client > 0 && client <= MaxClients && IsClientInGame(client))
        {
            SwapTargetMusicKit(client, client, StringToInt(info));
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public Action Command_Inspect(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        return Plugin_Handled;
    }

    int target = client;
    if (args >= 1)
    {
        char pattern[64];
        GetCmdArg(1, pattern, sizeof(pattern));
        target = FindTarget(client, pattern, false, false);
        if (target == -1)
        {
            return Plugin_Handled;
        }
    }

    int weapon = GetEntPropEnt(target, Prop_Send, "m_hActiveWeapon");
    if (weapon <= 0 || !IsValidEntity(weapon))
    {
        ReplyToCommand(client, "[BotSkins] Target has no active weapon.");
        return Plugin_Handled;
    }

    char classname[64];
    GetEntityClassname(weapon, classname, sizeof(classname));

    int defIndex = GetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex");
    int paint = GetEntProp(weapon, Prop_Send, "m_nFallbackPaintKit");
    float wear = GetEntPropFloat(weapon, Prop_Send, "m_flFallbackWear");
    int seed = GetEntProp(weapon, Prop_Send, "m_nFallbackSeed");
    int itemHigh = GetEntProp(weapon, Prop_Send, "m_iItemIDHigh");
    int itemLow = GetEntProp(weapon, Prop_Send, "m_iItemIDLow");
    int quality = GetEntProp(weapon, Prop_Send, "m_iEntityQuality");

    ReplyToCommand(
        client,
        "[BotSkins] %N: %s def=%d paint=%d wear=%.6f seed=%d item=%d/%d quality=%d",
        target, classname, defIndex, paint, wear, seed, itemHigh, itemLow, quality);

    return Plugin_Handled;
}

public Action Command_Reload(int client, int args)
{
    LoadSkins();

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i))
        {
            ClearClientProfile(i);
        }
    }

    ReplyToCommand(client, "[BotSkins] Configuration reloaded; loadouts will be assigned on next spawn.");
    return Plugin_Handled;
}

void LoadSkins()
{
    ClearSkinLists();
    AddDefaultSkins();
    AddDefaultKnifeSkins();

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "configs/bot_random_skins.cfg");

    KeyValues kv = new KeyValues("BotRandomSkins");
    if (!kv.ImportFromFile(path))
    {
        LogError("[BotSkins] Could not load %s; using built-in fallback lists.", path);
        delete kv;
        BuildClassIndex();
        return;
    }

    if (!kv.GotoFirstSubKey(false))
    {
        LogError("[BotSkins] %s has no weapon sections; using built-in fallback lists.", path);
        delete kv;
        BuildClassIndex();
        return;
    }

    do
    {
        char classname[64];
        kv.GetSectionName(classname, sizeof(classname));

        char buffer[2048];
        kv.GetString("skins", buffer, sizeof(buffer), "");

        if (buffer[0] != '\0')
        {
            char tokens[MAX_SKIN_IDS][8];
            int tokenCount = ExplodeString(buffer, " ", tokens, sizeof(tokens), sizeof(tokens[]));

            ArrayList list = new ArrayList();
            for (int i = 0; i < tokenCount; i++)
            {
                int id = StringToInt(tokens[i]);
                if (id > 0)
                {
                    list.Push(id);
                }
            }

            if (list.Length == 0)
            {
                delete list;
            }
            else
            {
                ArrayList oldList;
                if (g_hSkins.GetValue(classname, oldList) && oldList != null)
                {
                    delete oldList;
                }

                g_hSkins.SetValue(classname, list);
            }
        }
    }
    while (kv.GotoNextKey(false));

    delete kv;
    BuildClassIndex();
    LogMessage("[BotSkins] Loaded %d gun class(es).", g_ClassCount);
}

void BuildClassIndex()
{
    g_ClassCount = 0;

    if (g_hSkins.Size == 0)
    {
        return;
    }

    StringMapSnapshot snapshot = g_hSkins.Snapshot();
    int count = snapshot.Length;

    for (int i = 0; i < count; i++)
    {
        char classname[64];
        snapshot.GetKey(i, classname, sizeof(classname));

        if (IsKnifeClass(classname))
        {
            continue;
        }

        if (g_ClassCount >= MAX_WEAPON_CLASSES)
        {
            LogError("[BotSkins] Too many weapon classes; ignoring extra classes.");
            break;
        }

        strcopy(g_ClassNames[g_ClassCount], sizeof(g_ClassNames[]), classname);
        g_ClassCount++;
    }

    delete snapshot;

    BuildGlobalSkinPools();
}

void BuildGlobalSkinPools()
{
    g_hAllWeaponSkins.Clear();
    g_hAllGloveSkins.Clear();

    StringMap seen = new StringMap();

    if (g_hSkins.Size > 0)
    {
        StringMapSnapshot snapshot = g_hSkins.Snapshot();
        for (int i = 0; i < snapshot.Length; i++)
        {
            char key[64];
            snapshot.GetKey(i, key, sizeof(key));

            ArrayList list;
            if (!g_hSkins.GetValue(key, list) || list == null)
            {
                continue;
            }

            for (int j = 0; j < list.Length; j++)
            {
                int paint = view_as<int>(list.Get(j));
                char id[16];
                IntToString(paint, id, sizeof(id));

                if (paint > 0 && !seen.ContainsKey(id))
                {
                    seen.SetValue(id, 1);
                    g_hAllWeaponSkins.Push(paint);
                }
            }
        }

        delete snapshot;
    }

    delete seen;

    // Gloves use a separate paint-kit namespace (10000+).
    StringMap gloveSeen = new StringMap();
    for (int model = 0; model < sizeof(g_iGloveModels); model++)
    {
        for (int i = 0; i < MAX_GLOVE_SKINS; i++)
        {
            int paint = g_iGloveSkins[model][i];
            if (paint <= 0)
            {
                continue;
            }

            char id[16];
            IntToString(paint, id, sizeof(id));
            if (!gloveSeen.ContainsKey(id))
            {
                gloveSeen.SetValue(id, 1);
                g_hAllGloveSkins.Push(paint);
            }
        }
    }

    delete gloveSeen;
}

void AddDefaultSkins()
{
    int ak47[]        = {14, 44, 72, 122, 170, 172, 180, 226, 282, 300};
    int m4a4[]        = {8, 16, 17, 101, 155, 164, 167, 176, 187, 215};
    int m4a1s[]       = {60, 77, 189, 217, 235, 254, 257, 301, 321, 326};
    int awp[]         = {30, 51, 72, 84, 174, 181, 212, 227, 251, 259};
    int deagle[]      = {17, 37, 40, 61, 90, 185, 231, 232, 237, 273};
    int glock[]       = {2, 3, 38, 40, 48, 84, 159, 208, 230, 278};
    int usp[]         = {25, 60, 183, 217, 221, 236, 277, 290, 313, 318};
    int p250[]        = {15, 27, 34, 77, 78, 99, 102, 125, 162, 164};
    int mp9[]         = {33, 39, 61, 100, 141, 148, 199, 262, 298, 329};
    int galil[]       = {76, 83, 101, 119, 192, 216, 235, 237, 241, 246};
    int sg556[]       = {28, 39, 61, 98, 101, 136, 186, 243, 247, 287};
    int aug[]         = {9, 10, 33, 46, 47, 73, 100, 110, 197, 246};

    AddSkinList("weapon_ak47", ak47, sizeof(ak47));
    AddSkinList("weapon_m4a1", m4a4, sizeof(m4a4));
    AddSkinList("weapon_m4a1_silencer", m4a1s, sizeof(m4a1s));
    AddSkinList("weapon_awp", awp, sizeof(awp));
    AddSkinList("weapon_deagle", deagle, sizeof(deagle));
    AddSkinList("weapon_glock", glock, sizeof(glock));
    AddSkinList("weapon_usp_silencer", usp, sizeof(usp));
    AddSkinList("weapon_p250", p250, sizeof(p250));
    AddSkinList("weapon_mp9", mp9, sizeof(mp9));
    AddSkinList("weapon_galilar", galil, sizeof(galil));
    AddSkinList("weapon_sg556", sg556, sizeof(sg556));
    AddSkinList("weapon_aug", aug, sizeof(aug));
}

void AddDefaultKnifeSkins()
{
    int common[] = {5, 12, 38, 40, 42, 43, 44, 59, 72, 77, 143, 175};

    AddSkinList("weapon_bayonet", common, sizeof(common));
    AddSkinList("weapon_knife_karambit", common, sizeof(common));
    AddSkinList("weapon_knife_m9_bayonet", common, sizeof(common));
    AddSkinList("weapon_knife_butterfly", common, sizeof(common));
    AddSkinList("weapon_knife_flip", common, sizeof(common));
}

void AddSkinList(const char[] classname, const int[] ids, int count)
{
    ArrayList list = new ArrayList();

    for (int i = 0; i < count; i++)
    {
        if (ids[i] > 0)
        {
            list.Push(ids[i]);
        }
    }

    if (list.Length == 0)
    {
        delete list;
        return;
    }

    ArrayList oldList;
    if (g_hSkins.GetValue(classname, oldList) && oldList != null)
    {
        delete oldList;
    }

    g_hSkins.SetValue(classname, list);
}

void ClearSkinLists()
{
    if (g_hSkins.Size > 0)
    {
        StringMapSnapshot snapshot = g_hSkins.Snapshot();
        int count = snapshot.Length;

        for (int i = 0; i < count; i++)
        {
            char key[64];
            snapshot.GetKey(i, key, sizeof(key));

            ArrayList list;
            if (g_hSkins.GetValue(key, list) && list != null)
            {
                delete list;
            }
        }

        delete snapshot;
        g_hSkins.Clear();
    }

    if (g_hAllWeaponSkins != null)
    {
        g_hAllWeaponSkins.Clear();
    }
    if (g_hAllGloveSkins != null)
    {
        g_hAllGloveSkins.Clear();
    }

    g_ClassCount = 0;
}

stock bool IsKnifeClass(const char[] classname)
{
    return StrContains(classname, "knife", false) != -1
        || StrContains(classname, "bayonet", false) != -1;
}


