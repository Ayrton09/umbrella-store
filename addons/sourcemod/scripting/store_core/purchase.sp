// Umbrella Store core: Buying, selling, purchase rules, and item rentals.
// Included by store_core.sp.

int GetSellPrice(int price)
{
    if (price <= 0)
    {
        return 0;
    }

    int sellPercent = (gCvarSellPercent != null) ? gCvarSellPercent.IntValue : STORE_SELL_PERCENT;
    return PercentOfCredits(price, sellPercent);
}

int GetItemSellPrice(StoreItem item)
{
    int refund;
    if (item.sale_price >= 0)
    {
        refund = item.sale_price;
    }
    else if (item.sell_percent_override >= 0)
    {
        refund = PercentOfCredits(item.price, item.sell_percent_override);
    }
    else
    {
        refund = GetSellPrice(item.price);
    }

    // Selling must never pay more than the cheapest way to buy the item for
    // good, or buying and selling it in a loop would mint credits.
    int cap = GetItemMinPermanentPrice(item);
    return (refund > cap) ? cap : refund;
}

// Cheapest permanent plan, or the base price when the item is rental-only.
int GetItemMinPermanentPrice(StoreItem item)
{
    int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
    int count = GetItemPlans(item, planDays, planPrice);
    int minPrice = -1;
    for (int i = 0; i < count; i++)
    {
        if (planDays[i] == 0 && (minPrice < 0 || planPrice[i] < minPrice))
        {
            minPrice = planPrice[i];
        }
    }

    return (minPrice >= 0) ? minPrice : item.price;
}

bool CanPlayerUseItem(int client, StoreItem item, bool notify = false)
{
    if (!IsItemActiveForNow(item))
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Item No Longer Exists", client);
        }
        return false;
    }

    if (!HasAccess(client, item.flag))
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "No Access Item", client);
        }
        return false;
    }

    if (item.requires_item[0] != '\0' && !PlayerOwnsItem(client, item.requires_item))
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Item Not Found", client);
        }
        return false;
    }

    return true;
}

bool IsItemActiveForNow(const StoreItem item)
{
    int now = GetTime();

    if (item.starts_at > 0 && now < item.starts_at)
    {
        return false;
    }

    if (item.ends_at > 0 && now > item.ends_at)
    {
        return false;
    }

    return true;
}

void SetReason(char[] reason, int maxlen, const char[] value)
{
    if (maxlen <= 0)
    {
        return;
    }

    strcopy(reason, maxlen, value);
}

bool CanPurchaseItemEx(int client, const char[] itemId, char[] reason, int maxlen)
{
    SetReason(reason, maxlen, "");

    if (!IsValidHumanClient(client))
    {
        SetReason(reason, maxlen, "invalid_client");
        return false;
    }

    if (!EnsureStoreEnabledForClient(client, false))
    {
        SetReason(reason, maxlen, "store_disabled");
        return false;
    }

    if (!g_bIsLoaded[client] || g_hInventory[client] == null || g_DB == null)
    {
        SetReason(reason, maxlen, "client_not_loaded");
        return false;
    }

    StoreItem item;
    if (!FindStoreItemById(itemId, item))
    {
        SetReason(reason, maxlen, "item_not_found");
        return false;
    }

    if (item.hidden)
    {
        SetReason(reason, maxlen, "item_hidden");
        return false;
    }

    if (!IsItemActiveForNow(item))
    {
        SetReason(reason, maxlen, "item_unavailable");
        return false;
    }

    if (!HasAccess(client, item.flag))
    {
        SetReason(reason, maxlen, "no_access");
        return false;
    }

    int ownedIndex = FindInventoryIndexByItemId(client, item.id);
    if (ownedIndex != -1)
    {
        InventoryItem ownedInv;
        g_hInventory[client].GetArray(ownedIndex, ownedInv, sizeof(InventoryItem));
        if (ownedInv.expires_at == 0)
        {
            // Owned permanently, nothing left to buy.
            SetReason(reason, maxlen, "already_owned");
            return false;
        }
        // Timed rental: allow re-purchase to renew/extend or upgrade to permanent.
    }

    if (item.requires_item[0] != '\0' && !PlayerOwnsItem(client, item.requires_item))
    {
        SetReason(reason, maxlen, "requires_item");
        return false;
    }

    if (!CanItemBeBought(item))
    {
        SetReason(reason, maxlen, "item_unavailable");
        return false;
    }

    if (g_iCredits[client] < GetItemMinPlanPrice(item))
    {
        SetReason(reason, maxlen, "not_enough_credits");
        return false;
    }

    SetReason(reason, maxlen, "ok");
    return true;
}

// One "days:price" entry. Both have to be whole numbers: anything else would
// become 0, which means permanent or free.
bool ParseItemPlan(const char[] entry, int &days, int &price)
{
    char parts[3][64];
    if (ExplodeString(entry, ":", parts, sizeof(parts), sizeof(parts[])) != 2
        || !TryParseNonNegativeAmount(parts[0], days)
        || !TryParseNonNegativeAmount(parts[1], price))
    {
        return false;
    }

    if (days > 3650)
    {
        days = 3650;   // cap rental length at 10 years to bound expiry math
    }
    return true;
}

// Parses an item's rental plans from the "plans" metadata key.
// Format: "days:price" pairs separated by ';'. days == 0 means permanent.
// Example: "7:500;30:1500;0:5000". Items without the key get a single
// permanent plan priced at item.price (fully backward compatible).
// Only the first MAX_ITEM_PLANS valid entries are used.
// Returns 0 when the key is there but no entry is valid: the item cannot be
// bought until it is fixed, instead of being sold for good at the base price.
int GetItemPlans(StoreItem item, int planDays[MAX_ITEM_PLANS], int planPrice[MAX_ITEM_PLANS], bool logErrors = false)
{
    char raw[MAX_ITEM_PLANS_LENGTH];
    if (!GetItemMetadataValue(item.id, "plans", raw, sizeof(raw)))
    {
        planDays[0] = 0;
        planPrice[0] = item.price;
        return 1;
    }

    int count = 0;
    int pos = 0;
    // A text that fills the buffer was cut, and its last price could be another.
    bool more = strlen(raw) < sizeof(raw) - 1;
    while (more)
    {
        char entry[64];
        int next = SplitString(raw[pos], ";", entry, sizeof(entry));
        if (next == -1)
        {
            strcopy(entry, sizeof(entry), raw[pos]);
            more = false;
        }
        else
        {
            pos += next;
        }

        bool complete = strlen(entry) < sizeof(entry) - 1;
        TrimString(entry);
        if (entry[0] == '\0')
        {
            continue;
        }

        int days, price;
        if (!complete || !ParseItemPlan(entry, days, price))
        {
            if (logErrors)
            {
                LogError("%s Item '%s' has an invalid plan '%s' (use days:price, 0 days = permanent). It was ignored.", STORE_LOG_PREFIX, item.id, entry);
            }
            continue;
        }

        if (count == MAX_ITEM_PLANS)
        {
            if (logErrors)
            {
                LogError("%s Item '%s' has more than %d plans. The plan '%s' and the next ones were ignored.", STORE_LOG_PREFIX, item.id, MAX_ITEM_PLANS, entry);
            }
            break;
        }

        planDays[count] = days;
        planPrice[count] = price;
        count++;
    }

    if (count == 0 && logErrors)
    {
        LogError("%s Item '%s' has no valid plan in \"plans\", so it cannot be bought. Remove the key to sell it for good at its price.", STORE_LOG_PREFIX, item.id);
    }
    return count;
}

bool CanItemBeBought(StoreItem item)
{
    int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
    return GetItemPlans(item, planDays, planPrice) > 0;
}

// True if the item explicitly defines a "plans" key (even a single timed plan),
// so the UI routes through the plan menu instead of the flat buy button.
bool ItemHasPlans(StoreItem item)
{
    char raw[2];
    return GetItemMetadataValue(item.id, "plans", raw, sizeof(raw));
}

int GetItemMinPlanPrice(StoreItem item)
{
    int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
    int count = GetItemPlans(item, planDays, planPrice);
    int minPrice = (count > 0) ? planPrice[0] : item.price;
    for (int i = 1; i < count; i++)
    {
        if (planPrice[i] < minPrice)
        {
            minPrice = planPrice[i];
        }
    }
    return minPrice;
}

// Expiry for a plan: 0 = permanent. For timed plans, extends from the later of
// "now" and any existing rental so renewals stack instead of resetting.
// Returns -1 when the full plan length no longer fits below the 32-bit expiry
// limit: the purchase is refused instead of charging for time it cannot add.
int ComputeRentalExpiry(int planDays, int currentExpires)
{
    if (planDays <= 0)
    {
        return 0;
    }

    int now = GetTime();
    int base = (currentExpires > now) ? currentExpires : now;
    int addSeconds = planDays * 86400;   // planDays capped at 3650, so this fits

    if (base > STORE_MAX_RENTAL_EXPIRY - addSeconds)
    {
        return -1;
    }
    return base + addSeconds;
}

int GetInventoryExpiry(int client, const char[] itemId)
{
    int index = FindInventoryIndexByItemId(client, itemId);
    if (index == -1)
    {
        return 0;
    }

    InventoryItem inv;
    g_hInventory[client].GetArray(index, inv, sizeof(InventoryItem));
    return inv.expires_at;
}

void FormatPlanDuration(int client, int days, char[] buffer, int maxlen)
{
    if (days <= 0)
    {
        Format(buffer, maxlen, "%T", "Plan Permanent", client);
    }
    else
    {
        Format(buffer, maxlen, "%T", "Plan Days", client, days);
    }
}

void FormatRentalRemaining(int client, int expiresAt, char[] buffer, int maxlen)
{
    buffer[0] = '\0';
    if (expiresAt <= 0)
    {
        return;
    }

    int secondsLeft = expiresAt - GetTime();
    if (secondsLeft < 0)
    {
        secondsLeft = 0;
    }

    int d = secondsLeft / 86400;
    int h = (secondsLeft % 86400) / 3600;
    Format(buffer, maxlen, "%T", "Rental Time Left", client, d, h);
}

void DeleteExpiredInventoryRows(int client, int now)
{
    if (g_DB == null)
    {
        return;
    }

    char steamid[32], safeSteamId[64], query[256];
    if (!GetClientSteamIdSafe(client, steamid, sizeof(steamid)))
    {
        return;
    }

    if (!EscapeStringSafe(steamid, safeSteamId, sizeof(safeSteamId)))
    {
        return;
    }

    Format(query, sizeof(query),
        "DELETE FROM store_inventory WHERE steamid = '%s' AND expires_at > 0 AND expires_at <= %d",
        safeSteamId, now);
    g_DB.Query(OnExpiredRentalDeleted, query, GetClientUserId(client));
}

// Inside a locked transaction, before a player receives an item: a rental that
// ended may still have its row, and the item could not be added.
bool DeleteExpiredItemRow(const char[] where, const char[] safeSteamId, const char[] safeItemId)
{
    char query[256];
    Format(query, sizeof(query),
        "DELETE FROM store_inventory WHERE steamid = '%s' AND item_id = '%s' AND expires_at > 0 AND expires_at <= %d",
        safeSteamId, safeItemId, GetTime());
    return ExecuteLockedStoreQuery(where, query);
}

// Unlike the schema-migration queries, this delete must be reported when it
// fails: the rows are already gone from memory. Timer_ExpireRentals tries again,
// and a rental renewed meanwhile is safe because its row has not expired.
public void OnExpiredRentalDeleted(Database db, DBResultSet results, const char[] error, any data)
{
    if (db == null || error[0] != '\0')
    {
        LogStoreError("DeleteExpiredInventoryRows", error);

        int client = GetClientOfUserId(data);
        if (client > 0)
        {
            g_bExpiredRowsLeft[client] = true;
        }
    }
}

int FindExpiredRental(int client, const char[] itemId, int now, InventoryItem inv)
{
    int index = FindInventoryIndexByItemId(client, itemId);
    if (index != -1)
    {
        g_hInventory[client].GetArray(index, inv, sizeof(InventoryItem));
        if (inv.expires_at <= 0 || inv.expires_at > now)
        {
            return -1;
        }
    }
    return index;
}

// Takes an expired rental out of memory. Returns false if it is not there or is
// not expired any more.
bool ExpireRental(int client, const char[] itemId, int now)
{
    InventoryItem inv;
    int index = FindExpiredRental(client, itemId, now, inv);
    if (index == -1)
    {
        return false;
    }

    if (inv.is_equipped)
    {
        // Its row is about to be deleted, so there is nothing to save.
        SetItemEquipped(client, itemId, false, false, false, true, false);

        // The forwards may have removed the item or made it last longer.
        index = FindExpiredRental(client, itemId, now, inv);
        if (index == -1)
        {
            index = FindInventoryIndexByItemId(client, itemId);
            if (index != -1)
            {
                // He keeps it, and its row still says it is equipped.
                g_hInventory[client].GetArray(index, inv, sizeof(InventoryItem));
                SaveInventoryEquipChange(client, itemId, inv.is_equipped, null);
            }
            return false;
        }
    }

    g_hInventory[client].Erase(index);
    InventoryOwnedSet(client, itemId, false);

    if (IsValidHumanClient(client))
    {
        StoreItem item;
        if (!FindStoreItemById(itemId, item))
        {
            strcopy(item.name, sizeof(item.name), itemId);
        }
        PrintStorePhrase(client, "%T", "Rental Expired Notify", client, item.name);
    }
    return true;
}

// Periodic sweep that removes rentals which expired while the player is online.
public Action Timer_ExpireRentals(Handle timer)
{
    int now = GetTime();
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!g_bIsLoaded[client] || g_hInventory[client] == null)
        {
            continue;
        }

        // Collected first: the forwards of an unequip run other plugins, which can
        // add, remove or renew anything in this inventory.
        ArrayList expired = new ArrayList(ByteCountToCells(32));
        InventoryItem inv;
        for (int i = 0; i < g_hInventory[client].Length; i++)
        {
            g_hInventory[client].GetArray(i, inv, sizeof(InventoryItem));
            if (inv.expires_at > 0 && inv.expires_at <= now)
            {
                expired.PushString(inv.item_id);
            }
        }

        bool changed = false;
        char itemId[32];
        for (int i = 0; i < expired.Length; i++)
        {
            expired.GetString(i, itemId, sizeof(itemId));
            if (ExpireRental(client, itemId, now))
            {
                changed = true;
            }
        }
        delete expired;

        if (changed)
        {
            MarkInventoryChanged(client);
        }
        if (changed || (g_bExpiredRowsLeft[client] && !g_bDbDown))
        {
            g_bExpiredRowsLeft[client] = false;
            DeleteExpiredInventoryRows(client, now);
        }
    }

    return Plugin_Continue;
}

void ShowBuyPlanMenu(int client, const char[] itemId)
{
    StoreItem item;
    if (!FindStoreItemById(itemId, item))
    {
        return;
    }

    int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
    int count = GetItemPlans(item, planDays, planPrice);
    if (count == 0)
    {
        PrintStorePhrase(client, "%T", "Item No Longer Exists", client);
        return;
    }

    // The prices below are read now, so the menu is as new as they are.
    g_iMenuInventoryVersion[client] = g_iInventoryVersion[client];

    Menu menu = new Menu(MenuHandler_BuyPlan);
    char title[128];
    Format(title, sizeof(title), "%T", "Buy Plan Title", client, item.name);
    menu.SetTitle(title);

    for (int i = 0; i < count; i++)
    {
        char info[64], durText[48], priceText[48], label[160];
        Format(info, sizeof(info), "bp_%d_%s", i, item.id);
        FormatPlanDuration(client, planDays[i], durText, sizeof(durText));
        FormatCreditsAmount(client, planPrice[i], priceText, sizeof(priceText));
        Format(label, sizeof(label), "%s - %s", durText, priceText);
        menu.AddItem(info, label);
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_BuyPlan(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_End)
    {
        delete menu;
    }
    else if (action == MenuAction_Cancel)
    {
        if (param2 == MenuCancel_ExitBack && g_szLastDetailItem[param1][0] != '\0')
        {
            ShowItemDetailsMenu(param1, g_szLastDetailItem[param1]);
        }
    }
    else if (action == MenuAction_Select)
    {
        char info[64];
        menu.GetItem(param2, info, sizeof(info));

        // Format: bp_<idx>_<itemId>
        char body[64];
        strcopy(body, sizeof(body), info[3]);
        int sep = FindCharInString(body, '_');
        if (sep <= 0)
        {
            return 0;
        }

        char idxStr[8], itemId[32];
        strcopy(idxStr, sizeof(idxStr), body);
        if (sep < sizeof(idxStr))
        {
            idxStr[sep] = '\0';
        }
        strcopy(itemId, sizeof(itemId), body[sep + 1]);
        int idx = StringToInt(idxStr);

        // Checked first: after a reload the same position can be another plan.
        StoreItem item;
        if (ValidateInventoryMenuAction(param1, g_iMenuInventoryVersion[param1], itemId, false) && FindStoreItemById(itemId, item))
        {
            int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
            int count = GetItemPlans(item, planDays, planPrice);
            if (idx >= 0 && idx < count)
            {
                BuyItem(param1, itemId, false, true, planDays[idx], planPrice[idx]);
            }
        }
        ShowItemDetailsMenu(param1, itemId);
    }

    return 0;
}

// Reads the expiry of an item from the database, without waiting for a callback.
// Returns false if the query failed.
bool ReadSavedExpiry(const char[] safeSteamId, const char[] safeItemId, bool &found, int &expiry)
{
    char query[256];
    Format(query, sizeof(query), "SELECT expires_at FROM store_inventory WHERE steamid = '%s' AND item_id = '%s'", safeSteamId, safeItemId);
    DBResultSet results = SQL_Query(g_DB, query);
    if (results == null)
    {
        char error[256];
        SQL_GetError(g_DB, error, sizeof(error));
        LogStoreError("ReadSavedExpiry", error);
        return false;
    }

    found = results.FetchRow();
    expiry = found ? results.FetchInt(0) : 0;
    delete results;
    return true;
}

// Inside the transaction. The row is only written if it still ends when the
// player saw it end: any other expiry, even the new one, means that nothing
// would be added, so the renewal is refused and not charged.
bool RenewSavedRental(const char[] safeSteamId, const char[] safeItemId, int oldExpiry, int newExpiry)
{
    char query[256];
    Format(query, sizeof(query),
        "UPDATE store_inventory SET expires_at = %d WHERE steamid = '%s' AND item_id = '%s' AND expires_at = %d",
        newExpiry, safeSteamId, safeItemId, oldExpiry);
    return ExecuteLockedStoreQuery("BuyItem", query) && SQL_GetAffectedRows(g_DB) == 1;
}

// After a renewal was refused: makes the rental in memory match its row.
// Returns true if they were different.
bool ReconcileRental(int client, const char[] itemId, const char[] safeSteamId, const char[] safeItemId)
{
    bool found;
    int expiry;
    if (g_bDbDown || !ReadSavedExpiry(safeSteamId, safeItemId, found, expiry))
    {
        return false;
    }

    int index = FindInventoryIndexByItemId(client, itemId);
    if (index == -1)
    {
        return false;
    }

    InventoryItem inv;
    g_hInventory[client].GetArray(index, inv, sizeof(InventoryItem));
    if (found && expiry == inv.expires_at)
    {
        return false;
    }

    LogError("%s The rental of '%s' by %s was different in the database (%s), so it was not renewed or charged.",
        STORE_LOG_PREFIX, itemId, safeSteamId, found ? "another expiry" : "no row");

    int now = GetTime();
    inv.expires_at = found ? expiry : now;
    g_hInventory[client].SetArray(index, inv, sizeof(InventoryItem));
    if (inv.expires_at > 0 && inv.expires_at <= now)
    {
        ExpireRental(client, itemId, now);
        g_bExpiredRowsLeft[client] = true;
    }
    MarkInventoryChanged(client);
    return true;
}

bool CheckPurchase(int client, const char[] itemId, bool notify)
{
    char reason[64];
    if (!CanPurchaseItemEx(client, itemId, reason, sizeof(reason)))
    {
        if (notify)
        {
            if (StrEqual(reason, "not_enough_credits"))
            {
                PrintStorePhrase(client, "%T", "Not Enough Credits", client);
            }
            else if (StrEqual(reason, "no_access"))
            {
                PrintStorePhrase(client, "%T", "No Access Item", client);
            }
            else if (StrEqual(reason, "already_owned"))
            {
                PrintStorePhrase(client, "%T", "Already Owns Item", client);
            }
            else
            {
                PrintStorePhrase(client, "%T", "Item No Longer Exists", client);
            }
        }
        return false;
    }
    return true;
}

bool BuyItem(int client, const char[] itemId, bool equipAfterPurchase = false, bool notify = true, int planDays = 0, int planPrice = -1)
{
    if (!IsValidHumanClient(client) || !g_bIsLoaded[client] || g_hInventory[client] == null || g_DB == null)
    {
        return false;
    }

    StoreItem item;
    if (!FindStoreItemById(itemId, item))
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Item No Longer Exists", client);
        }
        return false;
    }

    if (item.price < 0)
    {
        LogError("%s BuyItem: invalid negative price for item '%s' (%d)", STORE_LOG_PREFIX, item.id, item.price);
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Item No Longer Exists", client);
        }
        return false;
    }

    if (!CheckPurchase(client, item.id, notify))
    {
        return false;
    }

    if (ForwardPurchasePre(client, item.id, equipAfterPurchase) >= Plugin_Handled)
    {
        return false;
    }

    // The forward runs other plugins: one may have given him this very item.
    if (!CheckPurchase(client, item.id, notify))
    {
        return false;
    }

    char steamid[32], safeSteamId[64], safeItemId[64], query[256], playerQuery[512];
    if (!GetClientSteamIdSafe(client, steamid, sizeof(steamid)))
    {
        return false;
    }

    EscapeStringSafe(steamid, safeSteamId, sizeof(safeSteamId));
    EscapeStringSafe(item.id, safeItemId, sizeof(safeItemId));

    // Resolve effective price (selected plan or base price) and the new expiry.
    // Re-buying a timed item the player already owns renews/extends it.
    // If no explicit plan was passed (e.g. the direct buy button), resolve the
    // item's canonical plan so a configured single timed plan is honored instead
    // of silently defaulting to permanent at item.price. With no "plans" key,
    // GetItemPlans returns one permanent plan at item.price (unchanged behavior).
    if (planPrice < 0)
    {
        int canonDays[MAX_ITEM_PLANS], canonPrice[MAX_ITEM_PLANS];
        GetItemPlans(item, canonDays, canonPrice);
        planDays = canonDays[0];
        planPrice = canonPrice[0];
    }

    int effectivePrice = (planPrice >= 0) ? planPrice : item.price;
    if (effectivePrice < 0)
    {
        effectivePrice = 0;
    }
    bool isRenewal = PlayerOwnsItem(client, item.id);
    int oldExpiry = GetInventoryExpiry(client, item.id);
    int newExpiry = ComputeRentalExpiry(planDays, oldExpiry);
    if (newExpiry < 0)
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Rental Limit Reached", client);
        }
        return false;
    }

    int newCredits = g_iCredits[client] - effectivePrice;
    if (newCredits < 0)
    {
        if (notify)
        {
            PrintStorePhrase(client, "%T", "Not Enough Credits", client);
        }
        return false;
    }

    if (!BuildPlayerUpsertQueryForCredits(client, newCredits, playerQuery, sizeof(playerQuery)))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    Format(query, sizeof(query),
        "INSERT INTO store_inventory (steamid, item_id, is_equipped, expires_at) VALUES ('%s', '%s', 0, %d)",
        safeSteamId, safeItemId, newExpiry);

    if (!BeginLockedStoreTransaction("BuyItem"))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    if (!ExecuteLockedStoreQuery("BuyItem", playerQuery))
    {
        RollbackLockedStoreTransaction("BuyItem");
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    bool saved;
    if (isRenewal)
    {
        saved = RenewSavedRental(safeSteamId, safeItemId, oldExpiry, newExpiry);
    }
    else
    {
        saved = DeleteExpiredItemRow("BuyItem", safeSteamId, safeItemId) && ExecuteLockedStoreQuery("BuyItem", query, 1);
    }

    if (!saved)
    {
        RollbackLockedStoreTransaction("BuyItem");
        bool changed = isRenewal && ReconcileRental(client, item.id, safeSteamId, safeItemId);
        PrintStorePhrase(client, "%T", changed ? "Inventory Changed Reopen" : "Store Transaction Failed", client);
        return false;
    }

    if (!CommitLockedStoreTransaction("BuyItem"))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    // Balance and inventory are both updated before any forward runs.
    g_iCredits[client] = newCredits;
    SetSavedCredits(client, newCredits);

    if (isRenewal)
    {
        int invIndex = FindInventoryIndexByItemId(client, item.id);
        if (invIndex != -1)
        {
            InventoryItem renewInv;
            g_hInventory[client].GetArray(invIndex, renewInv, sizeof(InventoryItem));
            renewInv.expires_at = newExpiry;
            g_hInventory[client].SetArray(invIndex, renewInv, sizeof(InventoryItem));
        }
    }
    else
    {
        InventoryItem newInv;
        strcopy(newInv.item_id, sizeof(newInv.item_id), item.id);
        newInv.is_equipped = 0;
        newInv.expires_at = newExpiry;
        g_hInventory[client].PushArray(newInv, sizeof(InventoryItem));
        InventoryOwnedSet(client, item.id, true);
    }
    MarkInventoryChanged(client);

    char buyReason[64];
    Format(buyReason, sizeof(buyReason), "buy:%s", item.id);
    ReportCreditsChanged(client, -effectivePrice, buyReason, false, true);
    ForwardInventoryChanged(client, item.id, "purchase");
    UpdatePlayerStat(client, "purchases_total", 1);

    bool equippedAfterPurchase = false;
    if (equipAfterPurchase)
    {
        equippedAfterPurchase = SetItemEquipped(client, item.id, true, notify, false);
    }

    if (notify)
    {
        char priceText[32], balanceText[32];
        FormatNumberDots(effectivePrice, priceText, sizeof(priceText));
        FormatNumberDots(g_iCredits[client], balanceText, sizeof(balanceText));

        PrintStorePhrase(client, "%T", "Item Bought", client, item.name, priceText);
        PrintStorePhrase(client, "%T", "Balance Current", client, balanceText);
    }

    ForwardItemPurchased(client, item.id);
    ForwardPurchasePost(client, item.id, effectivePrice, equippedAfterPurchase);
    LogAuditEvent(client, client, "purchase", item.id, -effectivePrice, "");
    return true;
}

bool SellItem(int client, const char[] itemId)
{
    if (!IsValidHumanClient(client) || !g_bIsLoaded[client] || g_hInventory[client] == null || g_DB == null)
    {
        return false;
    }

    StoreItem item;
    if (!FindStoreItemById(itemId, item))
    {
        PrintStorePhrase(client, "%T", "Item Missing Config", client);
        return false;
    }

    int index = FindInventoryIndexByItemId(client, item.id);
    if (index == -1)
    {
        PrintStorePhrase(client, "%T", "Item Not Owned", client);
        return false;
    }

    // Rentals cannot be sold back: the sell price is based on the permanent
    // price, which would let a cheap rental be cashed out for full value.
    if (GetInventoryExpiry(client, item.id) > 0)
    {
        PrintStorePhrase(client, "%T", "Rental Not Transferable", client);
        return false;
    }

    if (IsItemHeldByMarketplace(client, item.id))
    {
        return false;
    }

    InventoryItem inv;
    g_hInventory[client].GetArray(index, inv, sizeof(InventoryItem));
    bool wasEquipped = view_as<bool>(inv.is_equipped);

    char steamid[32], safeSteamId[64], safeItemId[64], query[256], playerQuery[512];
    if (!GetClientSteamIdSafe(client, steamid, sizeof(steamid)))
    {
        return false;
    }

    EscapeStringSafe(steamid, safeSteamId, sizeof(safeSteamId));
    EscapeStringSafe(item.id, safeItemId, sizeof(safeItemId));
    int refund = GetItemSellPrice(item);
    int newCredits = 0;
    if (!TryComputeCreditBalance(g_iCredits[client], refund, newCredits))
    {
        PrintStorePhrase(client, "%T", "Credit Limit Reached", client);
        return false;
    }

    if (!BuildPlayerUpsertQueryForCredits(client, newCredits, playerQuery, sizeof(playerQuery)))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    Format(query, sizeof(query), "DELETE FROM store_inventory WHERE steamid = '%s' AND item_id = '%s'", safeSteamId, safeItemId);
    if (!BeginLockedStoreTransaction("SellItem"))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    if (!ExecuteLockedStoreQuery("SellItem", query, 1))
    {
        RollbackLockedStoreTransaction("SellItem");
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    if (!ExecuteLockedStoreQuery("SellItem", playerQuery))
    {
        RollbackLockedStoreTransaction("SellItem");
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    if (!CommitLockedStoreTransaction("SellItem"))
    {
        PrintStorePhrase(client, "%T", "Store Transaction Failed", client);
        return false;
    }

    g_hInventory[client].Erase(index);
    InventoryOwnedSet(client, item.id, false);
    MarkInventoryChanged(client);
    g_iCredits[client] = newCredits;
    SetSavedCredits(client, newCredits);
    char sellReason[64];
    Format(sellReason, sizeof(sellReason), "sell:%s", item.id);
    ReportCreditsChanged(client, refund, sellReason, false, true);
    ForwardInventoryChanged(client, item.id, "sell");
    LogAuditEvent(client, client, "sell", item.id, refund, "");
    UpdatePlayerStat(client, "sales_total", 1);

    if (wasEquipped && StrEqual(item.type, "skin"))
    {
        ApplyPlayerSkin(client);
    }

    char refundText[32], balanceText[32];
    FormatNumberDots(refund, refundText, sizeof(refundText));
    FormatNumberDots(g_iCredits[client], balanceText, sizeof(balanceText));

    PrintStorePhrase(client, "%T", "Item Sold", client, item.name, refundText);
    PrintStorePhrase(client, "%T", "Balance Current", client, balanceText);
    return true;
}

void ShowSellConfirmMenu(int client, const char[] itemId)
{
    g_iMenuInventoryVersion[client] = g_iInventoryVersion[client];

    StoreItem item;
    if (!FindStoreItemById(itemId, item))
    {
        PrintStorePhrase(client, "%T", "Item Not Found", client);
        if (g_bDetailFromInventory[client])
        {
            ShowInventoryListMenu(client, g_szInvFilter[client]);
        }
        else
        {
            ShowCurrentBrowseItemsList(client);
        }
        return;
    }

    strcopy(g_szLastDetailItem[client], sizeof(g_szLastDetailItem[]), item.id);

    Menu menu = new Menu(MenuHandler_SellConfirm);

    char title[192];
    char refundText[48];
    char receiveLabel[64];
    char yesLabel[64];
    char noLabel[64];
    // Must match what SellItem actually refunds (honours sale_price and
    // sell_percent_override), otherwise the confirmation quotes a price the
    // player will not receive.
    FormatCreditsAmount(client, GetItemSellPrice(item), refundText, sizeof(refundText));
    Format(receiveLabel, sizeof(receiveLabel), "%T", "Sell Receive Label", client);
    Format(title, sizeof(title), "%T", "Sell Confirm Title Menu", client, receiveLabel, refundText);
    menu.SetTitle(title);

    char yesInfo[64], noInfo[64];
    Format(yesInfo, sizeof(yesInfo), "yes_%s", item.id);
    Format(noInfo, sizeof(noInfo), "no_%s", item.id);
    Format(yesLabel, sizeof(yesLabel), "%T", "Sell Confirm Yes", client);
    Format(noLabel, sizeof(noLabel), "%T", "Sell Confirm No", client);

    menu.AddItem(yesInfo, yesLabel);
    menu.AddItem(noInfo, noLabel);
    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_SellConfirm(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_End)
    {
        delete menu;
    }
    else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        if (g_szLastDetailItem[param1][0] != '\0')
        {
            ShowItemDetailsMenu(param1, g_szLastDetailItem[param1]);
        }
        else
        {
            ShowCurrentBrowseItemsList(param1);
        }
    }
    else if (action == MenuAction_Select)
    {
        char info[64], itemId[32];
        menu.GetItem(param2, info, sizeof(info));

        if (StrContains(info, "yes_") == 0)
        {
            strcopy(itemId, sizeof(itemId), info[4]);
            if (ValidateInventoryMenuAction(param1, g_iMenuInventoryVersion[param1], itemId, true))
            {
                SellItem(param1, itemId);
            }
            if (g_bDetailFromInventory[param1])
            {
                ShowInventoryListMenu(param1, g_szInvFilter[param1]);
            }
            else if (g_bDetailFromSearch[param1])
            {
                ShowSearchResultsMenu(param1, g_szSearchQuery[param1]);
            }
            else
            {
                ShowCurrentBrowseItemsList(param1);
            }
        }
        else if (StrContains(info, "no_") == 0)
        {
            strcopy(itemId, sizeof(itemId), info[3]);
            ShowItemDetailsMenu(param1, itemId);
        }
    }

    return 0;
}
