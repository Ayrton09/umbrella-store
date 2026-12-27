#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <multicolors>
#undef REQUIRE_PLUGIN
#include <fnemotes>
#define REQUIRE_PLUGIN

#define US_CHAT_TAG " {green}[Umbrella Store]{default}"
#define OBS_MODE_NONE 0
#define OBS_MODE_DEATHCAM 1

#define EF_BONEMERGE 1
#define EF_BONEMERGE_FASTCULL 128
#define FSOLID_NOT_SOLID 4

#define VIEW_HEIGHT 64.0
#define MIRROR_CAMERA_HEIGHT 56.0
#define MIRROR_SEQUENCE "Idle_lower"
#define MIRROR_FALLBACK_MODEL "models/player/ct_urban.mdl"
#define MOVED_DISTANCE 1.0
#define MIRROR_CHECK_INTERVAL 0.1
#define TRAP_RANGE 128.0
#define TRAP_TICKS 3
#define MENU_NO_END -1.0

// Seconds: the client must be back in first person before its weapons are
// held back, and one update at low rates must fit in the time they are.
#define RESEND_DELAY 0.1
#define RESEND_TIME 0.2

#define MIRROR_STOP_BUTTONS (IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_JUMP | IN_DUCK | IN_ATTACK | IN_ATTACK2 | IN_RELOAD | IN_USE)

enum CameraMode
{
    Camera_FirstPerson = 0,
    Camera_ThirdPerson,
    Camera_Mirror
};

// What the player chose. The view itself can be off meanwhile (dead, dancing).
CameraMode g_CameraMode[MAXPLAYERS + 1];
bool g_bViewActive[MAXPLAYERS + 1];
float g_fResend[MAXPLAYERS + 1];

// The player held still by !mirror.
bool g_bMirror[MAXPLAYERS + 1];
int g_iMirrorProp[MAXPLAYERS + 1] = { INVALID_ENT_REFERENCE, ... };
int g_iMirrorEffects[MAXPLAYERS + 1];
int g_iMirrorHeld[MAXPLAYERS + 1];
int g_iMirrorHealth[MAXPLAYERS + 1];
int g_iMirrorGround[MAXPLAYERS + 1];
float g_vMirrorOrigin[MAXPLAYERS + 1][3];
float g_vMirrorGround[MAXPLAYERS + 1][3];
float g_vMirrorGroundAngles[MAXPLAYERS + 1][3];
float g_fMirrorCheck[MAXPLAYERS + 1];
int g_iMirrorCount = 0;
bool g_bTrap;

ConVar gCvarForceCamera;
ConVar gCvarClientPredict;
bool g_bSelectingWeapon[MAXPLAYERS + 1];
bool g_bSlotPanel[MAXPLAYERS + 1];
int g_iSlotWeapon[MAXPLAYERS + 1];
// Until when a menu of the game or of another extension is open, or MENU_NO_END.
float g_fOtherMenuEnd[MAXPLAYERS + 1];
bool g_bPredictOff[MAXPLAYERS + 1];
bool g_bPredictWeapons[MAXPLAYERS + 1];
ConVar gCvarCameraEnabled;
ConVar gCvarDisabledMaps;
ConVar gCvarAnnounceCommands;
ConVar gCvarResetOnDeath;
ConVar gCvarStoreEnabled;

bool g_bMapAllowed = true;
bool g_bStoreEnabledHooked = false;

public Plugin myinfo =
{
    name = "[Umbrella Store] Camera",
    author = "Ayrton09",
    description = "Thirdperson and mirror camera for Umbrella Store player inspection",
    version = "1.8.0",
    url = ""
};

public void OnPluginStart()
{
    LoadTranslations("umbrella_store_camera.phrases");

    RegConsoleCmd("sm_tp", Command_ThirdPerson);
    RegConsoleCmd("sm_thirdperson", Command_ThirdPerson);

    RegConsoleCmd("sm_mirror", Command_Mirror);

    RegConsoleCmd("sm_fp", Command_FirstPerson);
    RegConsoleCmd("sm_firstperson", Command_FirstPerson);

    HookEventEx("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
    HookEventEx("player_death", Event_PlayerDeath, EventHookMode_Pre);
    HookEventEx("player_team", Event_PlayerTeam, EventHookMode_Pre);
    HookEventEx("round_start", Event_RoundStart, EventHookMode_PostNoCopy);

    static const char releaseCommands[][] =
    {
        "kill", "explode", "spectate", "jointeam", "joinclass", "drop",
        // Older versions of Umbrella Emotes reject a player who cannot move
        // before calling fnemotes_OnEmote_Pre, so he is released here too.
        "sm_emotes", "sm_emote", "sm_dances", "sm_dance"
    };
    for (int i = 0; i < sizeof(releaseCommands); i++)
    {
        AddCommandListener(Listener_ReleaseMirror, releaseCommands[i]);
    }

    // This is an observer camera, so these would switch it.
    static const char spectatorCommands[][] = { "spec_mode", "spec_next", "spec_prev", "spec_player" };
    for (int i = 0; i < sizeof(spectatorCommands); i++)
    {
        AddCommandListener(Listener_BlockSpectator, spectatorCommands[i]);
    }

    gCvarForceCamera = FindConVar("mp_forcecamera");
    if (gCvarForceCamera != null)
    {
        gCvarForceCamera.AddChangeHook(OnForceCameraChanged);
    }

    gCvarClientPredict = FindConVar("sv_client_predict");

    gCvarCameraEnabled = CreateConVar(
        "umbrella_store_camera_enabled",
        "1",
        "Enable or disable the camera system.",
        FCVAR_NOTIFY,
        true, 0.0,
        true, 1.0
    );

    gCvarDisabledMaps = CreateConVar(
        "umbrella_store_camera_disabled_maps",
        "de_,cs_,fy_,awp_,aim_",
        "Map prefixes where !tp and !mirror are disabled.",
        FCVAR_NOTIFY
    );

    gCvarAnnounceCommands = CreateConVar(
        "umbrella_store_camera_announce",
        "1",
        "If 1, announce camera commands on join.",
        FCVAR_NOTIFY,
        true, 0.0,
        true, 1.0
    );

    gCvarResetOnDeath = CreateConVar(
        "umbrella_store_camera_reset_on_death",
        "1",
        "If 1, force firstperson on death or spectator.",
        FCVAR_NOTIFY,
        true, 0.0,
        true, 1.0
    );

    gCvarCameraEnabled.AddChangeHook(OnCameraAccessChanged);
    gCvarDisabledMaps.AddChangeHook(OnCameraAccessChanged);

    HookUserMessage(GetUserMessageId("ShowMenu"), Message_ShowMenu);
    AddCommandListener(Listener_MenuSelect, "menuselect");
    CreateTimer(0.3, Timer_SlotPanels, _, TIMER_REPEAT);

    AutoExecConfig(true, "umbrella_store_camera");
    RefreshStoreEnabledConVar();

    int trigger = -1;
    while ((trigger = FindEntityByClassname(trigger, "trigger_teleport")) != -1)
    {
        OnEntityCreated(trigger, "trigger_teleport");
    }
}

public void OnConfigsExecuted()
{
    RefreshStoreEnabledConVar();
    RefreshMapCameraState();
}

public void OnPluginEnd()
{
    // Nothing else restores the view: without this an unload leaves everyone
    // who is currently in thirdperson stuck there until they die.
    for (int i = 1; i <= MaxClients; i++)
    {
        StopMirror(i);
        StopView(i, false);
    }
}

public void OnAllPluginsLoaded()
{
    RefreshStoreEnabledConVar();
}

public void OnMapStart()
{
    // Game time starts over on every map.
    for (int i = 1; i <= MaxClients; i++)
    {
        g_fResend[i] = 0.0;
        g_fOtherMenuEnd[i] = 0.0;
    }

    RefreshMapCameraState();
}

public void OnMapEnd()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        StopMirror(i);
        StopView(i, false);
    }
}

public void OnClientPutInServer(int client)
{
    g_CameraMode[client] = Camera_FirstPerson;

    if (!IsValidRealClient(client))
    {
        return;
    }

    if (gCvarAnnounceCommands.BoolValue)
    {
        CreateTimer(8.0, Timer_AnnounceClient, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
    }
}

public void OnClientDisconnect(int client)
{
    StopMirror(client);
    StopView(client, false);
    g_fOtherMenuEnd[client] = 0.0;
    g_CameraMode[client] = Camera_FirstPerson;
}

public Action Timer_AnnounceClient(Handle timer, any userid)
{
    int client = GetClientOfUserId(userid);

    if (!IsValidRealClient(client))
    {
        return Plugin_Stop;
    }

    if (!IsUmbrellaStoreEnabled() || !gCvarCameraEnabled.BoolValue || !g_bMapAllowed)
    {
        return Plugin_Stop;
    }

    CameraChatPhrase(client, "Camera Announce Commands");
    return Plugin_Stop;
}

public Action Command_ThirdPerson(int client, int args)
{
    if (!CanUseCamera(client))
    {
        return Plugin_Handled;
    }

    if (g_CameraMode[client] == Camera_ThirdPerson)
    {
        g_CameraMode[client] = Camera_FirstPerson;
        ApplyCameraMode(client);
        CameraChatPhrase(client, "Camera Thirdperson Off");
        return Plugin_Handled;
    }

    g_CameraMode[client] = Camera_ThirdPerson;
    ApplyCameraMode(client);
    CameraChatPhrase(client, "Camera Thirdperson On");
    return Plugin_Handled;
}

public Action Command_Mirror(int client, int args)
{
    if (!CanUseCamera(client))
    {
        return Plugin_Handled;
    }

    if (g_CameraMode[client] == Camera_Mirror)
    {
        g_CameraMode[client] = Camera_FirstPerson;
        ApplyCameraMode(client);
        CameraChatPhrase(client, "Camera Mirror Off");
        return Plugin_Handled;
    }

    // During a dance only the choice is saved, and it is checked again later.
    if (!IsClientEmoting(client) && !CanMirror(client))
    {
        CameraChatPhrase(client, "Camera Mirror Stand Still");
        return Plugin_Handled;
    }

    g_CameraMode[client] = Camera_Mirror;
    ApplyCameraMode(client);
    if (g_CameraMode[client] != Camera_Mirror)
    {
        CameraChatPhrase(client, "Camera Mirror Stand Still");
        return Plugin_Handled;
    }

    CameraChatPhrase(client, "Camera Mirror On");
    return Plugin_Handled;
}

public Action Command_FirstPerson(int client, int args)
{
    if (!IsValidRealClient(client))
    {
        return Plugin_Handled;
    }

    g_CameraMode[client] = Camera_FirstPerson;
    ApplyCameraMode(client);

    CameraChatPhrase(client, "Camera Firstperson On");
    return Plugin_Handled;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));

    if (!IsValidRealClient(client))
    {
        return;
    }

    CreateTimer(0.25, Timer_ReapplyCamera, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ReapplyCamera(Handle timer, any userid)
{
    int client = GetClientOfUserId(userid);

    if (!IsValidRealClient(client))
    {
        return Plugin_Stop;
    }

    ApplyCameraMode(client);
    return Plugin_Stop;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!IsValidRealClient(client))
    {
        return;
    }

    // The view always goes back. Without the reset the choice is kept, and
    // applied again on the next spawn.
    ForgetMirror(client);
    StopView(client);

    if (gCvarResetOnDeath.BoolValue)
    {
        g_CameraMode[client] = Camera_FirstPerson;
    }
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (!IsValidRealClient(client) || event.GetBool("disconnect"))
    {
        return;
    }

    ForgetMirror(client);
    StopView(client);

    if (event.GetInt("team") <= 1)
    {
        if (gCvarResetOnDeath.BoolValue)
        {
            g_CameraMode[client] = Camera_FirstPerson;
        }
        return;
    }

    // Moved to the other team without dying.
    CreateTimer(0.25, Timer_ReapplyCamera, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        ForgetMirror(i);
    }
}

// Makes the view match what the player chose.
void ApplyCameraMode(int client)
{
    // A dance has its own camera. fnemotes_OnEmoteEnd comes back here.
    if (!IsValidRealClient(client) || IsClientEmoting(client))
    {
        return;
    }

    CameraMode mode = g_CameraMode[client];
    if (!IsPlayerAlive(client) || GetClientTeam(client) <= 1
        || !IsUmbrellaStoreEnabled() || !gCvarCameraEnabled.BoolValue || !g_bMapAllowed)
    {
        mode = Camera_FirstPerson;
    }

    if (mode != Camera_Mirror)
    {
        StopMirror(client);
    }

    switch (mode)
    {
        case Camera_ThirdPerson:
        {
            StartView(client);
            StopPrediction(client);
        }

        case Camera_Mirror:
        {
            if (g_bMirror[client])
            {
                return;
            }

            if (CanMirror(client) && StartMirror(client))
            {
                RestorePrediction(client);
                CloseSlotPanel(client);
                StartView(client);
                return;
            }

            g_CameraMode[client] = Camera_FirstPerson;
            StopView(client);
        }

        default:
        {
            StopView(client);
        }
    }
}

bool CanUseCamera(int client)
{
    if (!IsValidRealClient(client))
    {
        return false;
    }

    if (!IsUmbrellaStoreEnabled())
    {
        CameraChatPhrase(client, "Camera Disabled");
        return false;
    }

    if (!gCvarCameraEnabled.BoolValue)
    {
        CameraChatPhrase(client, "Camera Disabled");
        return false;
    }

    if (!g_bMapAllowed)
    {
        CameraChatPhrase(client, "Camera Map Disabled");
        return false;
    }

    if (GetClientTeam(client) <= 1)
    {
        CameraChatPhrase(client, "Camera Blocked Spectator");
        return false;
    }

    if (!IsPlayerAlive(client))
    {
        CameraChatPhrase(client, "Camera Blocked Dead");
        return false;
    }

    return true;
}

void RefreshStoreEnabledConVar()
{
    if (gCvarStoreEnabled == null)
    {
        gCvarStoreEnabled = FindConVar("store_enabled");
    }

    if (gCvarStoreEnabled != null && !g_bStoreEnabledHooked)
    {
        HookConVarChange(gCvarStoreEnabled, OnStoreEnabledChanged);
        g_bStoreEnabledHooked = true;
    }
}

bool IsUmbrellaStoreEnabled()
{
    RefreshStoreEnabledConVar();
    return (gCvarStoreEnabled == null || gCvarStoreEnabled.BoolValue);
}

public void OnStoreEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (StringToInt(newValue) == 0)
    {
        ResetCameras();
    }
}

public void OnCameraAccessChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    RefreshMapCameraState();
    if (!gCvarCameraEnabled.BoolValue || !g_bMapAllowed)
    {
        ResetCameras();
    }
}

void ResetCameras()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidRealClient(i))
        {
            continue;
        }

        g_CameraMode[i] = Camera_FirstPerson;
        ApplyCameraMode(i);
    }
}

void RefreshMapCameraState()
{
    g_bMapAllowed = true;

    char map[64];
    GetCurrentMap(map, sizeof(map));

    char disabled[256];
    gCvarDisabledMaps.GetString(disabled, sizeof(disabled));
    if (disabled[0] == '\0')
    {
        return;
    }

    char maps[32][64];
    int count = ExplodeString(disabled, ",", maps, sizeof(maps), sizeof(maps[]));
    for (int i = 0; i < count; i++)
    {
        TrimString(maps[i]);
        if (maps[i][0] == '\0')
        {
            continue;
        }

        if (StrContains(map, maps[i], false) == 0)
        {
            g_bMapAllowed = false;
            return;
        }
    }
}

// ---------------------------------------------------------------------------
// View
// ---------------------------------------------------------------------------

void StartView(int client)
{
    SetEntProp(client, Prop_Send, "m_bDrawViewmodel", 0);
    SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", -1);
    SetEntProp(client, Prop_Send, "m_iObserverMode", OBS_MODE_DEATHCAM);
    g_bViewActive[client] = true;

    // The client only lets this camera follow the mouse with mp_forcecamera 0.
    // The server value does not change, and nobody else receives this one.
    SendForceCamera(client, "0");
}

void StopView(int client, bool resendWeapons = true)
{
    if (!g_bViewActive[client])
    {
        return;
    }
    g_bViewActive[client] = false;
    RestorePrediction(client);
    CloseSlotPanel(client);

    if (!IsValidRealClient(client))
    {
        return;
    }

    char value[16] = "0";
    if (gCvarForceCamera != null)
    {
        gCvarForceCamera.GetString(value, sizeof(value));
    }
    SendForceCamera(client, value);

    SetEntProp(client, Prop_Send, "m_bDrawViewmodel", 1);

    // Dead players already have the observer camera of the game.
    if (IsPlayerAlive(client))
    {
        SetEntProp(client, Prop_Send, "m_iObserverMode", OBS_MODE_NONE);
        SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", -1);

        if (resendWeapons)
        {
            ResendWeapons(client);
        }
    }
}

// With this camera the client ignores the weapon keys, but not the keys of a
// menu: an empty one receives 1 to 5 whenever no other menu is open.
public Action Timer_SlotPanels(Handle timer)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!g_bViewActive[i] || g_bMirror[i] || !IsClientInGame(i) || !IsPlayerAlive(i))
        {
            continue;
        }
        if (IsClientEmoting(i))
        {
            CloseSlotPanel(i);
            continue;
        }

        MenuSource source = GetClientMenu(i);
        if ((source != MenuSource_None && source != MenuSource_External) || IsOtherMenuOpen(i))
        {
            continue;
        }

        Panel panel = new Panel();
        panel.DrawText(" ");
        panel.SetKeys((1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4));
        g_bSlotPanel[i] = panel.Send(i, PanelHandler_Slots, MENU_TIME_FOREVER);
        delete panel;
    }
    return Plugin_Continue;
}

// SourceMod does not know how long the menus that are not its own last: it can
// believe that one is over too early, or that it stays open for good.
public Action Message_ShowMenu(UserMsg msg, BfRead message, const int[] players, int count, bool reliable, bool init)
{
    int keys = message.ReadWord();
    int seconds = message.ReadChar();
    for (int i = 0; i < count; i++)
    {
        g_fOtherMenuEnd[players[i]] = (keys == 0) ? 0.0 : (seconds > 0) ? GetGameTime() + float(seconds) : MENU_NO_END;
        if (keys != 0)
        {
            RequestFrame(Frame_MenuShown, GetClientUserId(players[i]));
        }
    }
    return Plugin_Continue;
}

// The menus of SourceMod, this one included, use the same message.
void Frame_MenuShown(int userid)
{
    int client = GetClientOfUserId(userid);
    if (client > 0 && IsClientInGame(client))
    {
        MenuSource source = GetClientMenu(client);
        if (source != MenuSource_None && source != MenuSource_External)
        {
            g_fOtherMenuEnd[client] = 0.0;
        }
    }
}

public Action Listener_MenuSelect(int client, const char[] command, int argc)
{
    if (client > 0)
    {
        g_fOtherMenuEnd[client] = 0.0;
    }
    return Plugin_Continue;
}

bool IsOtherMenuOpen(int client)
{
    return g_fOtherMenuEnd[client] == MENU_NO_END || GetGameTime() < g_fOtherMenuEnd[client];
}

public int PanelHandler_Slots(Menu menu, MenuAction action, int client, int item)
{
    if (action == MenuAction_Cancel)
    {
        g_bSlotPanel[client] = false;
    }
    else if (action == MenuAction_Select)
    {
        g_bSlotPanel[client] = false;
        if (g_bViewActive[client] && IsClientInGame(client) && IsPlayerAlive(client))
        {
            int weapon = FindSlotWeapon(client, item - 1);
            g_iSlotWeapon[client] = weapon > 0 ? EntIndexToEntRef(weapon) : 0;
        }
    }
    return 0;
}

// The next weapon of the slot after the one in hand, like the key does.
int FindSlotWeapon(int client, int slot)
{
    int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    int size = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");
    int first = -1;
    bool passed = false;
    for (int i = 0; i < size; i++)
    {
        int weapon = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
        if (weapon == -1 || GetWeaponSlot(client, weapon) != slot)
        {
            continue;
        }
        if (weapon == active)
        {
            passed = true;
            continue;
        }
        if (passed)
        {
            return weapon;
        }
        if (first == -1)
        {
            first = weapon;
        }
    }
    return first;
}

int GetWeaponSlot(int client, int weapon)
{
    for (int slot = 0; slot < 5; slot++)
    {
        if (GetPlayerWeaponSlot(client, slot) == weapon)
        {
            return slot;
        }
    }
    char name[32];
    GetEntityClassname(weapon, name, sizeof(name));
    return (StrContains(name, "grenade") != -1 || StrEqual(name, "weapon_flashbang")) ? 3 : -1;
}

void CloseSlotPanel(int client)
{
    g_iSlotWeapon[client] = 0;
    if (!g_bSlotPanel[client] || !IsClientInGame(client))
    {
        g_bSlotPanel[client] = false;
        return;
    }

    CancelClientMenu(client, true);
    g_bSlotPanel[client] = false;

    // Without this the client keeps it open, and it takes the next key.
    BfWrite message = view_as<BfWrite>(StartMessageOne("ShowMenu", client, USERMSG_RELIABLE));
    if (message != null)
    {
        message.WriteShort(0);
        // Not 0: SourceMod would believe that a menu stays open for good.
        message.WriteChar(1);
        message.WriteByte(0);
        message.WriteString("");
        EndMessage();
    }
}

// The client takes itself for an observer with this camera, and predicts its own
// movement with a smaller box that is stuck in the floor: without speed the legs
// do not move. Without prediction it uses the speed the server sends.
void StopPrediction(int client)
{
    if (g_bPredictOff[client] || gCvarClientPredict == null)
    {
        return;
    }
    g_bPredictOff[client] = true;
    gCvarClientPredict.ReplicateToClient(client, "0");

    // The server does not send a player the sounds and effects of his own shots
    // while it believes that he predicts them.
    if (HasEntProp(client, Prop_Data, "m_bPredictWeapons"))
    {
        g_bPredictWeapons[client] = view_as<bool>(GetEntProp(client, Prop_Data, "m_bPredictWeapons"));
        SetEntProp(client, Prop_Data, "m_bPredictWeapons", 0);
    }
}

void RestorePrediction(int client)
{
    if (!g_bPredictOff[client])
    {
        return;
    }
    g_bPredictOff[client] = false;

    if (!IsClientInGame(client))
    {
        return;
    }

    char value[16];
    gCvarClientPredict.GetString(value, sizeof(value));
    gCvarClientPredict.ReplicateToClient(client, value);
    if (HasEntProp(client, Prop_Data, "m_bPredictWeapons"))
    {
        SetEntProp(client, Prop_Data, "m_bPredictWeapons", g_bPredictWeapons[client]);
    }
}

public void OnClientSettingsChanged(int client)
{
    if (g_bPredictOff[client] && IsClientInGame(client) && HasEntProp(client, Prop_Data, "m_bPredictWeapons"))
    {
        SetEntProp(client, Prop_Data, "m_bPredictWeapons", 0);
    }
}

void SendForceCamera(int client, const char[] value)
{
    if (gCvarForceCamera != null)
    {
        gCvarForceCamera.ReplicateToClient(client, value);
    }
}

// The game has just sent the new value to everyone, also to these players.
public void OnForceCameraChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    RequestFrame(Frame_ForceCameraChanged);
}

void Frame_ForceCameraChanged()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_bViewActive[i] && IsValidRealClient(i))
        {
            SendForceCamera(i, "0");
        }
    }
}

public Action Listener_BlockSpectator(int client, const char[] command, int argc)
{
    if (client > 0 && g_bViewActive[client] && IsClientInGame(client) && IsPlayerAlive(client))
    {
        return Plugin_Handled;
    }
    return Plugin_Continue;
}

// Back in first person, the client can leave its own weapons without animation
// until it receives them whole again. Not sending them to it for a moment makes
// the server do that. Nothing changes in the weapons.
void ResendWeapons(int client)
{
    g_fResend[client] = GetGameTime() + RESEND_DELAY;

    int size = GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons");
    for (int i = 0; i < size; i++)
    {
        int weapon = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
        if (weapon == -1)
        {
            continue;
        }

        SDKUnhook(weapon, SDKHook_SetTransmit, Hook_WeaponTransmit);
        SDKHook(weapon, SDKHook_SetTransmit, Hook_WeaponTransmit);
        CreateTimer(RESEND_DELAY + RESEND_TIME + 0.1, Timer_ResendDone, EntIndexToEntRef(weapon), TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
    }
}

bool IsResending(int client)
{
    return !g_bViewActive[client] && GetGameTime() < g_fResend[client] + RESEND_TIME;
}

public Action Hook_WeaponTransmit(int weapon, int client)
{
    if (0 < client <= MaxClients && IsResending(client) && GetGameTime() >= g_fResend[client]
        && GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity") == client)
    {
        return Plugin_Handled;
    }
    return Plugin_Continue;
}

public Action Timer_ResendDone(Handle timer, int ref)
{
    int weapon = EntRefToEntIndex(ref);
    if (weapon == INVALID_ENT_REFERENCE)
    {
        return Plugin_Stop;
    }

    // The owner left the camera again meanwhile.
    int owner = GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity");
    if (0 < owner <= MaxClients && IsResending(owner))
    {
        return Plugin_Continue;
    }

    SDKUnhook(weapon, SDKHook_SetTransmit, Hook_WeaponTransmit);
    return Plugin_Stop;
}

// ---------------------------------------------------------------------------
// Mirror: the body of a player follows his mouse, so to see himself from the
// front he is attached to an invisible prop that stands still in his place.
// ---------------------------------------------------------------------------

bool CanMirror(int client)
{
    int flags = GetEntityFlags(client);
    if (!(flags & FL_ONGROUND) || flags & (FL_DUCKING | FL_FROZEN | FL_ATCONTROLS))
    {
        return false;
    }

    if (GetEntityMoveType(client) != MOVETYPE_WALK
        || GetEntPropEnt(client, Prop_Data, "m_hMoveParent") != -1
        || GetEntPropFloat(client, Prop_Send, "m_flLaggedMovementValue") == 0.0
        || GetEntProp(client, Prop_Send, "m_bIsDefusing"))
    {
        return false;
    }

    // Held down, these would go on during the mirror: shooting, planting the
    // bomb, a grenade ready to be thrown or a button of the map.
    if (GetClientButtons(client) & (IN_ATTACK | IN_ATTACK2 | IN_USE))
    {
        return false;
    }

    float velocity[3];
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", velocity);
    return GetVectorLength(velocity) < 5.0;
}

int CreateMirrorProp(int client, const char[] model)
{
    int prop = CreateEntityByName("prop_dynamic_override");
    if (prop == -1)
    {
        return -1;
    }

    // Facing the camera, which starts behind the player.
    float origin[3], angles[3];
    GetClientAbsOrigin(client, origin);
    GetClientEyeAngles(client, angles);
    angles[0] = 0.0;
    angles[1] += 180.0;
    angles[2] = 0.0;

    DispatchKeyValue(prop, "model", model);
    DispatchKeyValue(prop, "solid", "0");
    DispatchKeyValue(prop, "rendermode", "10");
    DispatchKeyValue(prop, "disableshadows", "1");
    DispatchKeyValueVector(prop, "origin", origin);
    DispatchKeyValueVector(prop, "angles", angles);
    if (!DispatchSpawn(prop))
    {
        RemoveEntity(prop);
        return -1;
    }
    ActivateEntity(prop);

    SetVariantString(MIRROR_SEQUENCE);
    AcceptEntityInput(prop, "SetAnimation");
    if (GetEntProp(prop, Prop_Send, "m_nSequence") <= 0)
    {
        // This model does not have the standard animations.
        RemoveEntity(prop);
        return -1;
    }

    // The client places the player in the center of the prop's box, and the
    // camera turns around that point plus the view height.
    float mins[3] = { -16.0, -16.0, -36.0 }, maxs[3] = { 16.0, 16.0, 36.0 };
    mins[2] += MIRROR_CAMERA_HEIGHT - VIEW_HEIGHT;
    maxs[2] += MIRROR_CAMERA_HEIGHT - VIEW_HEIGHT;
    SetEntPropVector(prop, Prop_Send, "m_vecMins", mins);
    SetEntPropVector(prop, Prop_Send, "m_vecMaxs", maxs);
    if (HasEntProp(prop, Prop_Send, "m_vecMinsPreScaled"))
    {
        SetEntPropVector(prop, Prop_Send, "m_vecMinsPreScaled", mins);
        SetEntPropVector(prop, Prop_Send, "m_vecMaxsPreScaled", maxs);
    }
    return prop;
}

bool StartMirror(int client)
{
    char model[PLATFORM_MAX_PATH];
    GetClientModel(client, model, sizeof(model));

    int prop = CreateMirrorProp(client, model);
    if (prop == -1 && IsModelPrecached(MIRROR_FALLBACK_MODEL))
    {
        prop = CreateMirrorProp(client, MIRROR_FALLBACK_MODEL);
    }
    if (prop == -1)
    {
        return false;
    }

    GetClientAbsOrigin(client, g_vMirrorOrigin[client]);
    g_bMirror[client] = true;
    g_iMirrorProp[client] = EntIndexToEntRef(prop);
    g_iMirrorCount++;
    g_iMirrorHeld[client] = GetClientButtons(client);
    g_iMirrorHealth[client] = GetClientHealth(client);
    g_iMirrorEffects[client] = GetEntProp(client, Prop_Send, "m_fEffects");
    g_fMirrorCheck[client] = 0.0;
    int ground = GetEntPropEnt(client, Prop_Data, "m_hGroundEntity");
    g_iMirrorGround[client] = 0;
    if (ground > 0)
    {
        // The game gives the index of a deleted entity to a new one.
        g_iMirrorGround[client] = EntIndexToEntRef(ground);
        GetEntPropVector(ground, Prop_Data, "m_vecAbsOrigin", g_vMirrorGround[client]);
        GetEntPropVector(ground, Prop_Data, "m_angAbsRotation", g_vMirrorGroundAngles[client]);
    }

    SetEntityMoveType(client, MOVETYPE_NONE);
    TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, view_as<float>({ 0.0, 0.0, 0.0 }));
    SetVariantString("!activator");
    AcceptEntityInput(client, "SetParent", prop, prop);
    SetEntProp(client, Prop_Send, "m_fEffects", g_iMirrorEffects[client] | EF_BONEMERGE | EF_BONEMERGE_FASTCULL);

    SDKHook(client, SDKHook_PostThinkPost, Hook_MirrorPostThinkPost);
    SDKHook(client, SDKHook_Spawn, Hook_MirrorSpawn);
    SDKHook(client, SDKHook_OnTakeDamageAlive, Hook_MirrorDamage);
    return true;
}

// Ends the mirror because of something that happened to the player.
void CancelMirror(int client)
{
    if (!g_bMirror[client])
    {
        return;
    }

    g_CameraMode[client] = Camera_FirstPerson;
    StopMirror(client);
    StopView(client);
}

// Also drops a mirror chosen during a dance, which has not started yet.
void ForgetMirror(int client)
{
    CancelMirror(client);
    if (g_CameraMode[client] == Camera_Mirror)
    {
        g_CameraMode[client] = Camera_FirstPerson;
    }
}

// The game deletes the children of a deleted entity, and the player is one: he
// is always released first.
void StopMirror(int client)
{
    if (!g_bMirror[client])
    {
        return;
    }

    int prop = EntRefToEntIndex(g_iMirrorProp[client]);
    ReleaseMirrorPlayer(client);
    if (prop != INVALID_ENT_REFERENCE)
    {
        RemoveEntity(prop);
    }
}

void ReleaseMirrorPlayer(int client)
{
    g_bMirror[client] = false;
    g_iMirrorProp[client] = INVALID_ENT_REFERENCE;
    g_iMirrorCount--;

    if (!IsClientInGame(client))
    {
        return;
    }

    SDKUnhook(client, SDKHook_PostThinkPost, Hook_MirrorPostThinkPost);
    SDKUnhook(client, SDKHook_Spawn, Hook_MirrorSpawn);
    SDKUnhook(client, SDKHook_OnTakeDamageAlive, Hook_MirrorDamage);

    // The game takes the destination of a teleport as relative to the prop,
    // but not the speed.
    bool moved = IsPlayerAlive(client) && WasMirrorMoved(client);
    float destination[3], push[3];
    if (moved)
    {
        GetEntPropVector(client, Prop_Data, "m_vecOrigin", destination);
        GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", push);
    }

    AcceptEntityInput(client, "ClearParent");
    if (moved)
    {
        TeleportEntity(client, destination, NULL_VECTOR, push);
    }

    int bits = EF_BONEMERGE | EF_BONEMERGE_FASTCULL;
    int effects = GetEntProp(client, Prop_Send, "m_fEffects");
    SetEntProp(client, Prop_Send, "m_fEffects", (effects & ~bits) | (g_iMirrorEffects[client] & bits));

    // Noclip or another movement given meanwhile stays.
    if (IsPlayerAlive(client) && GetEntityMoveType(client) == MOVETYPE_NONE)
    {
        SetEntityMoveType(client, MOVETYPE_WALK);
    }
}

bool WasMirrorMoved(int client)
{
    float origin[3];
    GetClientAbsOrigin(client, origin);
    return GetVectorDistance(origin, g_vMirrorOrigin[client]) > MOVED_DISTANCE;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
    bool changed = false;
    if (g_iSlotWeapon[client] != 0)
    {
        // Only for this command: a newer choice or a dance leaves it out.
        int chosen = EntRefToEntIndex(g_iSlotWeapon[client]);
        g_iSlotWeapon[client] = 0;
        if (weapon == 0 && chosen > 0 && g_bViewActive[client] && !g_bMirror[client] && !IsClientEmoting(client)
            && GetEntPropEnt(chosen, Prop_Send, "m_hOwnerEntity") == client)
        {
            weapon = chosen;
            changed = true;
        }
    }

    // The game does not let observers change weapon, and it takes this player for
    // one. The mode goes back right after the command, before it is sent.
    if (weapon != 0 && g_bViewActive[client] && !g_bMirror[client] && IsPlayerAlive(client) && !IsClientEmoting(client)
        && GetEntProp(client, Prop_Send, "m_iObserverMode") == OBS_MODE_DEATHCAM)
    {
        SetEntProp(client, Prop_Send, "m_iObserverMode", OBS_MODE_NONE);
        g_bSelectingWeapon[client] = true;
    }

    if (!g_iMirrorCount || !g_bMirror[client])
    {
        return changed ? Plugin_Changed : Plugin_Continue;
    }

    // Before this command runs: the game brings a player who lands on another
    // one back to the position saved in it.
    if (WasMirrorMoved(client))
    {
        CancelMirror(client);
        return Plugin_Continue;
    }

    // A key that was already down does not count until it is released.
    g_iMirrorHeld[client] &= buttons;
    if (buttons & MIRROR_STOP_BUTTONS & ~g_iMirrorHeld[client])
    {
        CancelMirror(client);
        buttons &= ~(IN_ATTACK | IN_ATTACK2);
        return Plugin_Changed;
    }
    return Plugin_Continue;
}

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
    if (!g_bSelectingWeapon[client])
    {
        return;
    }
    g_bSelectingWeapon[client] = false;

    if (g_bViewActive[client] && IsPlayerAlive(client))
    {
        SetEntProp(client, Prop_Send, "m_iObserverMode", OBS_MODE_DEATHCAM);
    }
}

public void Hook_MirrorPostThinkPost(int client)
{
    float velocity[3];
    int health = GetClientHealth(client);
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", velocity);

    // Slaps take health and push without going through the damage hook.
    if (WasMirrorMoved(client) || health < g_iMirrorHealth[client] || GetVectorLength(velocity) > 1.0
        || GetEntityMoveType(client) != MOVETYPE_NONE)
    {
        CancelMirror(client);
        return;
    }
    g_iMirrorHealth[client] = health;

    if (!CheckMirrorGround(client))
    {
        return;
    }

    if (IsTrapComing(client))
    {
        CancelMirror(client);
        return;
    }

    float now = GetGameTime();
    if (now >= g_fMirrorCheck[client])
    {
        g_fMirrorCheck[client] = now + MIRROR_CHECK_INTERVAL;
        if (!HasGround(client))
        {
            CancelMirror(client);
        }
    }
}

// The game sets the spawn point as a local position: a player still attached to
// the prop would end far from it.
public Action Hook_MirrorSpawn(int client)
{
    CancelMirror(client);
    return Plugin_Continue;
}

// Before the damage is applied, so a death happens with the player released.
public Action Hook_MirrorDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
    if (damage > 0.0)
    {
        CancelMirror(victim);
    }
    return Plugin_Continue;
}

bool IsMirrorGround(int client, int entity)
{
    return g_iMirrorGround[client] != 0 && EntRefToEntIndex(g_iMirrorGround[client]) == entity;
}

// A player without movement is not carried by platforms, so he is moved the
// same distance: otherwise he would end inside a rising one.
bool CheckMirrorGround(int client)
{
    // The world.
    if (g_iMirrorGround[client] == 0)
    {
        return true;
    }

    float delta[3];
    int ground = EntRefToEntIndex(g_iMirrorGround[client]);
    if (ground != INVALID_ENT_REFERENCE)
    {
        float origin[3];
        GetEntPropVector(ground, Prop_Data, "m_vecAbsOrigin", origin);
        SubtractVectors(origin, g_vMirrorGround[client], delta);

        // Players turn to face where they look, which moves nobody.
        bool turned = false;
        if (ground > MaxClients)
        {
            float angles[3];
            GetEntPropVector(ground, Prop_Data, "m_angAbsRotation", angles);
            turned = GetVectorDistance(angles, g_vMirrorGroundAngles[client]) > 0.1;
        }

        if (GetVectorLength(delta) < 0.1 && !turned)
        {
            return true;
        }
    }

    CancelMirror(client);
    if (ground > MaxClients && GetVectorLength(delta) < 64.0)
    {
        float origin[3];
        AddVectors(g_vMirrorOrigin[client], delta, origin);
        TeleportEntity(client, origin, NULL_VECTOR, NULL_VECTOR);
    }
    return false;
}

// The game ignores players without movement when it pushes or crushes. He is
// released right before a door, a moving wall or a push trigger reaches him, so
// !mirror is no protection against the traps of a map.
bool IsTrapComing(int client)
{
    float mins[3], maxs[3];
    GetClientMins(client, mins);
    GetClientMaxs(client, maxs);
    for (int i = 0; i < 3; i++)
    {
        mins[i] += g_vMirrorOrigin[client][i] - TRAP_RANGE;
        maxs[i] += g_vMirrorOrigin[client][i] + TRAP_RANGE;
    }

    g_bTrap = false;
    TR_EnumerateEntitiesBox(mins, maxs, PARTITION_NON_STATIC_EDICTS, Enumerate_Traps, client);
    return g_bTrap;
}

public bool Enumerate_Traps(int entity, any client)
{
    if (entity <= MaxClients || IsMirrorGround(client, entity) || !IsValidEntity(entity))
    {
        return true;
    }

    float move[3], margin;
    if (GetEntityMoveType(entity) == MOVETYPE_PUSH)
    {
        if (GetEntProp(entity, Prop_Send, "m_usSolidFlags") & FSOLID_NOT_SOLID || !GetTrapMovement(entity, move, margin))
        {
            return true;
        }
    }
    else
    {
        char classname[16];
        GetEntityClassname(entity, classname, sizeof(classname));
        if (!StrEqual(classname, "trigger_push") || GetEntProp(entity, Prop_Data, "m_bDisabled"))
        {
            return true;
        }
    }

    // Moving the player backwards against the still entity is the same as
    // moving the entity against him.
    float start[3], end[3], mins[3], maxs[3];
    start = g_vMirrorOrigin[client];
    SubtractVectors(start, move, end);
    GetClientMins(client, mins);
    GetClientMaxs(client, maxs);
    mins[0] -= margin;
    mins[1] -= margin;
    maxs[0] += margin;
    maxs[1] += margin;

    Handle trace = TR_ClipRayHullToEntityEx(start, end, mins, maxs, MASK_PLAYERSOLID, entity);
    g_bTrap = TR_DidHit(trace);
    delete trace;
    return !g_bTrap;
}

// Distance an entity travels in the next ticks, with whatever carries it.
// Returns false when it is still.
bool GetTrapMovement(int entity, float move[3], float &margin)
{
    bool moving = false;
    float time = GetTickInterval() * TRAP_TICKS;
    for (int part = entity; part > 0; part = GetEntPropEnt(part, Prop_Data, "m_hMoveParent"))
    {
        float velocity[3], spin[3];
        GetEntPropVector(part, Prop_Data, "m_vecVelocity", velocity);
        GetEntPropVector(part, Prop_Data, "m_vecAngVelocity", spin);
        if (GetVectorLength(velocity) > 0.1)
        {
            moving = true;
            ScaleVector(velocity, time);
            AddVectors(move, velocity, move);
        }
        if (GetVectorLength(spin) > 0.1)
        {
            // Something that spins can arrive from any side.
            moving = true;
            margin = 8.0;
        }
    }
    return moving;
}

bool HasGround(int client)
{
    float start[3], end[3], mins[3], maxs[3];
    start = g_vMirrorOrigin[client];
    end = g_vMirrorOrigin[client];
    start[2] += 1.0;
    end[2] -= 4.0;
    GetClientMins(client, mins);
    GetClientMaxs(client, maxs);

    Handle trace = TR_TraceHullFilterEx(start, end, mins, maxs, MASK_PLAYERSOLID, Filter_Ground, client);
    bool hit = TR_DidHit(trace);
    delete trace;
    return hit;
}

// Players only count as ground when the mirror started on top of them.
public bool Filter_Ground(int entity, int mask, any client)
{
    return entity == 0 || entity > MaxClients || IsMirrorGround(client, entity);
}

public void OnEntityCreated(int entity, const char[] classname)
{
    if (StrEqual(classname, "trigger_teleport"))
    {
        SDKHook(entity, SDKHook_TouchPost, Hook_TeleportTouchPost);
    }
}

// Right after a map teleport, before anything at the wrong place can touch him.
public void Hook_TeleportTouchPost(int entity, int other)
{
    if (0 < other <= MaxClients && g_bMirror[other] && WasMirrorMoved(other))
    {
        CancelMirror(other);
    }
}

// Called before the game deletes the children, so the player survives a round
// restart or any other deletion of the prop.
public void OnEntityDestroyed(int entity)
{
    if (!g_iMirrorCount || entity <= MaxClients)
    {
        return;
    }

    int ref = EntIndexToEntRef(entity);
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_bMirror[i] && g_iMirrorProp[i] == ref)
        {
            g_CameraMode[i] = Camera_FirstPerson;
            ReleaseMirrorPlayer(i);
            StopView(i);
            return;
        }
    }
}

// Fun Commands holds players in the same way, so ending the mirror later would
// free whoever was frozen during it.
public Action OnLogAction(Handle source, Identity ident, int client, int target, const char[] message)
{
    if (ident != Identity_Plugin || target < 1 || target > MaxClients || !g_bMirror[target]
        || StrContains(message, "\" froze \"") == -1 || GetEntityMoveType(target) != MOVETYPE_NONE)
    {
        return Plugin_Continue;
    }

    // Any plugin can log the same words, but only this one releases the player later.
    char file[PLATFORM_MAX_PATH];
    GetPluginFilename(source, file, sizeof(file));
    int name = FindCharInString(file, '/', true);
    if (name == -1)
    {
        name = FindCharInString(file, '\\', true);
    }
    if (!StrEqual(file[name + 1], "funcommands.smx", false))
    {
        return Plugin_Continue;
    }

    CancelMirror(target);
    if (IsPlayerAlive(target))
    {
        SetEntityMoveType(target, MOVETYPE_NONE);
    }
    return Plugin_Continue;
}

public Action Listener_ReleaseMirror(int client, const char[] command, int argc)
{
    if (client > 0)
    {
        CancelMirror(client);
    }
    return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Umbrella Emotes (optional)
// ---------------------------------------------------------------------------

bool IsClientEmoting(int client)
{
    return GetFeatureStatus(FeatureType_Native, "fnemotes_IsClientEmoting") == FeatureStatus_Available
        && fnemotes_IsClientEmoting(client);
}

public Action fnemotes_OnEmote_Pre(int client)
{
    CancelMirror(client);
    return Plugin_Continue;
}

// When a dance ends the player receives the mp_forcecamera of the server, and
// may have chosen another camera meanwhile.
public void fnemotes_OnEmoteEnd(int client)
{
    if (IsValidRealClient(client))
    {
        RequestFrame(Frame_EmoteEnd, GetClientUserId(client));
    }
}

void Frame_EmoteEnd(int userid)
{
    int client = GetClientOfUserId(userid);
    // With a target it is the camera of another plugin, that the dance gave back.
    if (client > 0 && IsClientInGame(client)
        && !(IsPlayerAlive(client) && GetEntPropEnt(client, Prop_Send, "m_hObserverTarget") > 0))
    {
        ApplyCameraMode(client);
    }
}

void CameraChatPhrase(int client, const char[] phrase)
{
    if (!IsValidRealClient(client))
    {
        return;
    }

    char buffer[256], highlighted[320];
    if (TranslationPhraseExists(phrase))
    {
        Format(buffer, sizeof(buffer), "%T", phrase, client);
    }
    else
    {
        strcopy(buffer, sizeof(buffer), phrase);
    }

    HighlightChatCommands(buffer, highlighted, sizeof(highlighted));
    CPrintToChat(client, "%s %s", US_CHAT_TAG, highlighted);
}

bool IsCommandContinuationChar(int c)
{
    return (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c == '_'
        || c == '-'
        || c == '/';
}

void AppendLiteral(char[] output, int maxlen, int &outPos, const char[] literal)
{
    int literalLen = strlen(literal);
    for (int i = 0; i < literalLen && outPos < maxlen - 1; i++)
    {
        output[outPos++] = literal[i];
    }
}

void HighlightChatCommands(const char[] input, char[] output, int maxlen)
{
    int inLen = strlen(input);
    int outPos = 0;
    bool inCommand = false;
    static const char commandStart[] = "{green}";
    static const char commandEnd[] = "{default}";

    for (int i = 0; i < inLen && outPos < maxlen - 1; i++)
    {
        int ch = input[i];

        if (!inCommand && ch == '!' && (i + 1) < inLen && IsCommandContinuationChar(input[i + 1]))
        {
            AppendLiteral(output, maxlen, outPos, commandStart);
            output[outPos++] = ch;
            inCommand = true;
            continue;
        }

        if (inCommand && !IsCommandContinuationChar(ch))
        {
            AppendLiteral(output, maxlen, outPos, commandEnd);
            inCommand = false;
        }

        if (outPos < maxlen - 1)
        {
            output[outPos++] = ch;
        }
    }

    if (inCommand && outPos < maxlen - 1)
    {
        AppendLiteral(output, maxlen, outPos, commandEnd);
    }

    output[outPos] = '\0';
}

bool IsValidRealClient(int client)
{
    return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client));
}
