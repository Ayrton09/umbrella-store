// Umbrella Store core: General helpers: client validation, access checks, store state.
// Included by store_core.sp.

bool IsValidClientConnected(int client)
{
    return (client > 0 && client <= MaxClients && IsClientConnected(client) && !IsFakeClient(client));
}

bool IsValidHumanClient(int client)
{
    return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client));
}

bool IsStoreEnabled()
{
    return (gCvarStoreEnabled == null || gCvarStoreEnabled.BoolValue);
}

bool EnsureStoreEnabledForClient(int client, bool notify = true)
{
    if (IsStoreEnabled())
    {
        return true;
    }

    if (notify && IsValidHumanClient(client))
    {
        PrintStorePhrase(client, "%T", "Store Disabled", client);
    }

    return false;
}

void ResetClientData(int client, bool clearInventory)
{
    if (g_mInventoryOwned[client] == null)
    {
        g_mInventoryOwned[client] = new StringMap();
    }
    else
    {
        g_mInventoryOwned[client].Clear();
    }

    g_iCredits[client] = 0;
    g_bIsLoaded[client] = false;
    g_bIsLoading[client] = false;
    g_bReloadAfterLoad[client] = false;
    g_bDetailFromInventory[client] = false;
    g_bDetailFromSearch[client] = false;
    g_szBrowseType[client][0] = '\0';
    g_iBrowseTeam[client] = 0;
    g_szBrowseCategory[client][0] = '\0';
    g_szInvFilter[client][0] = '\0';
    g_szSearchQuery[client][0] = '\0';
    g_szLastDetailItem[client][0] = '\0';
    g_bCreditsDirty[client] = false;
    SetSavedCredits(client, 0);
    g_bExpiredRowsLeft[client] = false;
    g_bEquipConflictsLeft[client] = false;
    g_szLeavingSteamId[client][0] = '\0';
    g_szLeavingName[client][0] = '\0';
    g_iInventoryVersion[client] = 0;
    g_iMenuInventoryVersion[client] = 0;
    g_iTradeSenderInvVersion[client] = 0;
    g_iTradeTargetInvVersion[client] = 0;
    g_iPendingTradeTargetInvVersion[client] = 0;
    g_szPendingTradeSenderItem[client][0] = '\0';
    g_bAwaitingMarketPrice[client] = false;
    g_szPendingMarketItem[client][0] = '\0';
    g_AdminMenuAction[client] = StoreAdminAction_None;
    g_iAdminMenuTarget[client] = 0;
    g_bAwaitingAdminCreditAmount[client] = false;
    g_fLastActivity[client] = GetGameTime();
    g_iCreditReasonTime[client] = 0;
    g_iCreditReasonKill[client] = 0;
    g_iCreditReasonHeadshot[client] = 0;
    g_iCreditReasonRoundWin[client] = 0;
    g_iCreditReasonPlant[client] = 0;
    g_iCreditReasonDefuse[client] = 0;
    g_fNextPreview[client] = 0.0;
    g_fNextEquipTime[client] = 0.0;
    g_szDefaultPlayerModel[client][0] = '\0';
    g_bStoreSkinApplied[client] = false;
    g_iSpawnModelIndex[client] = 0;

    if (g_hCreditNotifyTimer[client] != null)
    {
        KillTimer(g_hCreditNotifyTimer[client]);
        g_hCreditNotifyTimer[client] = null;
    }

    if (g_hPreviewTimer[client] != null)
    {
        KillTimer(g_hPreviewTimer[client]);
        g_hPreviewTimer[client] = null;
    }

    RemovePreview(client);
    g_iPreviewEntity[client] = INVALID_ENT_REFERENCE;

    if (clearInventory && g_hInventory[client] != null)
    {
        delete g_hInventory[client];
        g_hInventory[client] = null;
    }
}

// Reads a whole number of up to 32 bits, digits only. Above 2147483647 the
// result is negative, like GetSteamAccountID.
bool ParseUnsigned32(const char[] text, int &value)
{
    int length = strlen(text);
    if (length == 0 || length > 10)
    {
        return false;
    }

    for (int i = 0; i < length; i++)
    {
        if (!IsCharNumeric(text[i]))
        {
            return false;
        }
    }

    int parts[2];
    StringToInt64(text, parts);
    value = parts[0];
    return parts[1] == 0;
}

// Account ID of a SteamID written as STEAM_0:1:123, [U:1:247] or 76561197960265975.
// Returns 0 when it is not a SteamID.
int ParseSteamAccountId(const char[] steamid)
{
    int account;
    int length = strlen(steamid);

    // STEAM_X:Y:Z. X is 0 or 1, the same account in both.
    if (StrContains(steamid, "STEAM_", false) == 0)
    {
        if (length < 11 || (steamid[6] != '0' && steamid[6] != '1') || steamid[7] != ':'
            || (steamid[8] != '0' && steamid[8] != '1') || steamid[9] != ':')
        {
            return 0;
        }

        if (!ParseUnsigned32(steamid[10], account) || account < 0)
        {
            return 0;
        }
        return account * 2 + (steamid[8] - '0');
    }

    int start = (steamid[0] == '[') ? 1 : 0;
    if (StrContains(steamid[start], "U:1:", false) == 0)
    {
        char number[16];
        int digits = length - start * 2 - 4;
        if (digits < 1 || digits > 10 || (start == 1 && steamid[length - 1] != ']'))
        {
            return 0;
        }

        strcopy(number, digits + 1, steamid[start + 4]);
        return ParseUnsigned32(number, account) ? account : 0;
    }

    if (length != 17)
    {
        return 0;
    }

    for (int i = 0; i < length; i++)
    {
        if (!IsCharNumeric(steamid[i]))
        {
            return 0;
        }
    }

    int id64[2];
    StringToInt64(steamid, id64);
    return (id64[1] == 0x01100001) ? id64[0] : 0;
}

// An item with "steamid" is only for those players, admins included.
bool IsItemForClient(int client, const StoreItem item)
{
    if (!item.owners_only)
    {
        return true;
    }

    char steamid[32];
    if (!GetClientSteamIdSafe(client, steamid, sizeof(steamid)))
    {
        return false;
    }

    int account = ParseSteamAccountId(steamid);
    if (account == 0)
    {
        return false;
    }

    for (int i = 0; i < MAX_ITEM_OWNERS; i++)
    {
        if (item.owners[i] == account)
        {
            return true;
        }
    }
    return false;
}

bool HasItemAccess(int client, const StoreItem item)
{
    return IsItemForClient(client, item) && HasAccess(client, item.flag);
}

bool HasAccess(int client, const char[] flagString)
{
    if (flagString[0] == '\0')
    {
        return true;
    }

    int flags = ReadFlagString(flagString);
    return CheckCommandAccess(client, "", flags, true);
}

void LogStoreError(const char[] where, const char[] error)
{
    if (error[0] != '\0')
    {
        LogError("%s %s: %s", STORE_LOG_PREFIX, where, error);

        // A blocking query that failed slowly: the database is unreachable, and
        // the next one would freeze the server just as long.
        if (g_iDbLockDepth > 0 && GetEngineTime() - g_fDbLockTime > STORE_DB_SLOW_SECONDS)
        {
            MarkStoreDatabaseDown(error);
        }
    }
}

bool GetClientSteamIdSafe(int client, char[] steamid, int maxlen)
{
    return USM_GetClientSteamId(client, steamid, maxlen);
}

// Any connected player whose data is loaded, in game or not: a player can
// finish loading on OnClientAuthorized before OnClientPutInServer, and their
// in-memory balance must still be kept in sync.
int GetOnlineClientBySteamId(const char[] steamid)
{
    char currentSteamId[32];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidClientConnected(i) || !g_bIsLoaded[i])
        {
            continue;
        }

        if (GetClientSteamIdSafe(i, currentSteamId, sizeof(currentSteamId)) && StrEqual(currentSteamId, steamid))
        {
            return i;
        }
    }

    return 0;
}

// floor(value * percent / 100) without the 32-bit overflow of multiplying first.
int PercentOfCredits(int value, int percent)
{
    if (value <= 0 || percent <= 0)
    {
        return 0;
    }

    if (percent >= 100)
    {
        return value;
    }

    return (value / 100) * percent + ((value % 100) * percent) / 100;
}

// A connected player whose credits and inventory are still being loaded. Their
// in-memory snapshot may predate a change committed by someone else.
int GetLoadingClientBySteamId(const char[] steamid)
{
    char currentSteamId[32];
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!g_bIsLoading[i] || g_bIsLoaded[i] || !IsClientConnected(i) || IsFakeClient(i))
        {
            continue;
        }

        if (GetClientSteamIdSafe(i, currentSteamId, sizeof(currentSteamId)) && StrEqual(currentSteamId, steamid))
        {
            return i;
        }
    }

    return 0;
}

void SanitizeFilenameComponent(const char[] input, char[] output, int maxlen)
{
    int len = strlen(input);
    int out = 0;

    for (int i = 0; i < len && out < maxlen - 1; i++)
    {
        int c = input[i];
        if ((c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || (c >= '0' && c <= '9')
            || c == '_'
            || c == '-'
            || c == '.')
        {
            output[out++] = c;
        }
        else
        {
            output[out++] = '_';
        }
    }

    if (out == 0 && maxlen > 1)
    {
        output[out++] = '0';
    }

    output[out] = '\0';
}

public void OnStoreEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    bool enabled = StringToInt(newValue) != 0;

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsValidHumanClient(i))
        {
            continue;
        }

        RemovePreview(i);

        if (!IsPlayerAlive(i))
        {
            continue;
        }

        if (enabled && ArePlayerSkinsEnabled())
        {
            ApplyPlayerSkin(i);
        }
        else if (!enabled)
        {
            ResetPlayerModelToDefault(i);
        }
    }

    ForwardStoreEnabledChanged(enabled);
}
