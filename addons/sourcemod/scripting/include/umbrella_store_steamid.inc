#if defined _umbrella_store_steamid_included
 #endinput
#endif
#define _umbrella_store_steamid_included

#include <sourcemod>

// Reads a player's Steam2 ID and accepts only a real account ID.
// Before Steam knows a player (for example right after a server restart, when
// SteamAuthstringValidation is off) SourceMod returns "STEAM_ID_PENDING" for
// everybody, and on LAN "STEAM_ID_LAN". Those would make several players share
// one store account, so they are rejected and the player loads later, once
// Steam has validated them.
stock bool USM_GetClientSteamId(int client, char[] steamid, int maxlen)
{
    if (!GetClientAuthId(client, AuthId_Steam2, steamid, maxlen) || !USM_IsRealSteamId(steamid))
    {
        steamid[0] = '\0';
        return false;
    }

    return true;
}

stock bool USM_IsRealSteamId(const char[] steamid)
{
    // STEAM_<universe>:<0|1>:<account>
    if (strncmp(steamid, "STEAM_", 6) != 0 || !IsCharNumeric(steamid[6]) || steamid[7] != ':'
        || (steamid[8] != '0' && steamid[8] != '1') || steamid[9] != ':' || !IsCharNumeric(steamid[10]))
    {
        return false;
    }

    for (int i = 11; steamid[i] != '\0'; i++)
    {
        if (!IsCharNumeric(steamid[i]))
        {
            return false;
        }
    }

    // Account 0 is not a real account.
    return !(steamid[10] == '0' && steamid[11] == '\0');
}
