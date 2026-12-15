#if defined _umbrella_store_module_utils_included
 #endinput
#endif
#define _umbrella_store_module_utils_included

#include <sourcemod>
#include <sdktools>
#include <umbrella_store>
#include <umbrella_store_downloads>

#define USM_MAX_EQUIPPED_ITEMS 128
#define USM_TEAM_T 2
#define USM_TEAM_CT 3

// Mirror of the core's STORE_MAX_CREDITS cap. Payouts are clamped to this so a
// large bet multiplied by a high multiplier can never overflow a 32-bit cell.
#define USM_MAX_CREDITS 2000000000

// Returns floor(stake * multiplier) clamped to [stake, USM_MAX_CREDITS].
// Computing in float and capping before the int conversion prevents the
// integer overflow that would otherwise produce a negative/wrapped payout
// when an admin raises the bet limit beyond INT_MAX / multiplier.
stock int USM_SafePayout(int stake, float multiplier)
{
    if (stake <= 0)
    {
        return 0;
    }

    float payout = float(stake) * multiplier;
    if (payout >= float(USM_MAX_CREDITS))
    {
        return USM_MAX_CREDITS;
    }

    int result = RoundToFloor(payout);
    return (result < stake) ? stake : result;
}

// Integer-multiplier variant (e.g. doubling a pot) with the same overflow cap.
stock int USM_SafeScale(int stake, int factor)
{
    if (stake <= 0 || factor <= 0)
    {
        return 0;
    }

    if (stake > USM_MAX_CREDITS / factor)
    {
        return USM_MAX_CREDITS;
    }

    return stake * factor;
}

stock bool USM_IsValidClient(int client, bool alive = false)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
    {
        return false;
    }

    return !alive || IsPlayerAlive(client);
}

stock bool USM_IsPlayableClient(int client, bool alive = false)
{
    if (!USM_IsValidClient(client, alive))
    {
        return false;
    }

    int team = GetClientTeam(client);
    return team == USM_TEAM_T || team == USM_TEAM_CT;
}

stock bool USM_ItemAllowedForClientTeam(int client, const char[] itemId)
{
    if (!USM_IsValidClient(client) || itemId[0] == '\0')
    {
        return false;
    }

    char name[64], type[32], category[32];
    int price, team;
    if (!US_GetItemInfo(itemId, name, sizeof(name), type, sizeof(type), price, team, category, sizeof(category)))
    {
        // Fail closed: an item that is no longer in the catalog (removed or
        // renamed after a reload) must not keep working for the wrong team.
        return false;
    }

    return team == 0 || team == 4 || team == GetClientTeam(client);
}

stock bool USM_GetItemTeam(const char[] itemId, int &team)
{
    char name[64], type[32], category[32];
    int price;
    if (!US_GetItemInfo(itemId, name, sizeof(name), type, sizeof(type), price, team, category, sizeof(category)))
    {
        team = 0;
        return false;
    }

    return true;
}

stock bool USM_ItemTeamsCanConflict(const char[] firstItemId, const char[] secondItemId)
{
    int firstTeam = 0;
    int secondTeam = 0;
    USM_GetItemTeam(firstItemId, firstTeam);
    USM_GetItemTeam(secondItemId, secondTeam);

    return firstTeam == 0 || firstTeam == 4 || secondTeam == 0 || secondTeam == 4 || firstTeam == secondTeam;
}

stock bool USM_ItemMatchesType(const char[] itemId, const char[] type)
{
    char itemType[32];
    return US_GetItemType(itemId, itemType, sizeof(itemType)) && StrEqual(itemType, type, false);
}

stock bool USM_GetMetadata(const char[] itemId, const char[] key, char[] value, int maxlen, const char[] defaultValue = "")
{
    if (US_GetItemMetadata(itemId, key, value, maxlen))
    {
        return true;
    }

    strcopy(value, maxlen, defaultValue);
    return false;
}

stock int USM_GetMetadataInt(const char[] itemId, const char[] key, int defaultValue = 0)
{
    char value[64];
    if (!US_GetItemMetadata(itemId, key, value, sizeof(value)) || value[0] == '\0')
    {
        return defaultValue;
    }

    return StringToInt(value);
}

stock float USM_GetMetadataFloat(const char[] itemId, const char[] key, float defaultValue = 0.0)
{
    char value[64];
    if (!US_GetItemMetadata(itemId, key, value, sizeof(value)) || value[0] == '\0')
    {
        return defaultValue;
    }

    return StringToFloat(value);
}

stock bool USM_GetMetadataBool(const char[] itemId, const char[] key, bool defaultValue = false)
{
    char value[32];
    if (!US_GetItemMetadata(itemId, key, value, sizeof(value)) || value[0] == '\0')
    {
        return defaultValue;
    }

    return StringToInt(value) != 0 || StrEqual(value, "true", false) || StrEqual(value, "yes", false);
}

stock void USM_ParseVector(const char[] input, float vec[3], const float defaultVec[3])
{
    vec[0] = defaultVec[0];
    vec[1] = defaultVec[1];
    vec[2] = defaultVec[2];

    if (input[0] == '\0')
    {
        return;
    }

    char parts[3][32];
    int count = ExplodeString(input, " ", parts, sizeof(parts), sizeof(parts[]));
    if (count < 3)
    {
        count = ExplodeString(input, ",", parts, sizeof(parts), sizeof(parts[]));
    }

    if (count >= 3)
    {
        vec[0] = StringToFloat(parts[0]);
        vec[1] = StringToFloat(parts[1]);
        vec[2] = StringToFloat(parts[2]);
    }
}

stock void USM_ParseColor(const char[] input, int color[4], int r = 255, int g = 255, int b = 255, int a = 255)
{
    color[0] = r;
    color[1] = g;
    color[2] = b;
    color[3] = a;

    if (input[0] == '\0')
    {
        return;
    }

    char parts[4][16];
    int count = ExplodeString(input, " ", parts, sizeof(parts), sizeof(parts[]));
    if (count < 3)
    {
        count = ExplodeString(input, ",", parts, sizeof(parts), sizeof(parts[]));
    }

    if (count >= 3)
    {
        color[0] = StringToInt(parts[0]);
        color[1] = StringToInt(parts[1]);
        color[2] = StringToInt(parts[2]);
        if (count >= 4)
        {
            color[3] = StringToInt(parts[3]);
        }
    }

    for (int i = 0; i < 4; i++)
    {
        if (color[i] < 0)
        {
            color[i] = 0;
        }
        else if (color[i] > 255)
        {
            color[i] = 255;
        }
    }
}

stock int USM_GetEquippedItemsOfType(int client, const char[] type, char itemIds[][64], int maxItems)
{
    if (!USM_IsValidClient(client) || maxItems <= 0)
    {
        return 0;
    }

    int count = 0;
    int equippedCount = US_GetEquippedItemCount(client);
    char itemId[64];
    for (int i = 0; i < equippedCount && count < maxItems; i++)
    {
        if (!US_GetEquippedItemIdByIndex(client, i, itemId, sizeof(itemId)))
        {
            continue;
        }

        if (!USM_ItemMatchesType(itemId, type))
        {
            continue;
        }

        strcopy(itemIds[count], 64, itemId);
        count++;
    }

    return count;
}

stock bool USM_GetEquippedItemForClientTeam(int client, const char[] type, char[] itemId, int maxlen)
{
    itemId[0] = '\0';

    if (!USM_IsValidClient(client) || maxlen <= 0)
    {
        return false;
    }

    int equippedCount = US_GetEquippedItemCount(client);
    char currentId[64];
    for (int i = 0; i < equippedCount; i++)
    {
        if (!US_GetEquippedItemIdByIndex(client, i, currentId, sizeof(currentId)))
        {
            continue;
        }

        if (!USM_ItemMatchesType(currentId, type) || !USM_ItemAllowedForClientTeam(client, currentId))
        {
            continue;
        }

        strcopy(itemId, maxlen, currentId);
        return true;
    }

    return false;
}
