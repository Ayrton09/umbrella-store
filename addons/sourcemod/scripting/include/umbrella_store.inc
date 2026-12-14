#if defined _umbrella_store_included
 #endinput
#endif
#define _umbrella_store_included

// 8: US_ApplyCreditDeltaWithQuery takes expectedAffected (sixth argument).
#define UMBRELLA_STORE_API_VERSION 8

/**
 * Legacy natives kept for backward compatibility.
 */
native bool US_IsLoaded(int client);
native bool US_IsEnabled();
native int US_GetCredits(int client);
native bool US_SetCredits(int client, int amount);
native bool US_AddCredits(int client, int amount, bool notify = false);
native bool US_TakeCredits(int client, int amount);
native bool US_ApplyCreditDelta(int client, int delta, const char[] reason = "api_delta", bool notify = false);
native bool US_ApplyCreditDeltas(int clientA, int deltaA, const char[] reasonA, int clientB, int deltaB, const char[] reasonB, bool notify = false);
native bool US_HasItem(int client, const char[] itemId);
native bool US_GiveItem(int client, const char[] itemId, bool equip = false);
native bool US_RemoveItem(int client, const char[] itemId);
native bool US_Casino_Register(const char[] id, const char[] title, const char[] command);
native bool US_Casino_Unregister(const char[] id);
native bool US_OpenCasinoMenu(int client);

/**
 * Recommended API.
 */
native int US_GetApiVersion();
native bool US_OpenStoreMenu(int client);
native bool US_RegisterMenuSection(const char[] id, const char[] title, const char[] command, int sortOrder = 0);
native bool US_UnregisterMenuSection(const char[] id);

native int US_GetItemCount();
native bool US_GetItemIdByIndex(int index, char[] itemId, int maxlen);
native bool US_GetItemInfo(const char[] itemId, char[] name, int nameMax, char[] type, int typeMax, int &price, int &team, char[] category, int categoryMax);
native bool US_GetItemType(const char[] itemId, char[] type, int maxlen);
native int US_GetItemPrice(const char[] itemId);
native bool US_GetEquippedItem(int client, const char[] type, char[] itemId, int maxlen);
native bool US_IsItemEquipped(int client, const char[] itemId);
native int US_GetEquippedItemCount(int client);
native bool US_GetEquippedItemIdByIndex(int client, int index, char[] itemId, int maxlen);
native bool US_CanPurchaseItem(int client, const char[] itemId, char[] reason, int maxlen);
native bool US_TryPurchaseItem(int client, const char[] itemId, bool equipAfterPurchase = false, bool notify = true);
native bool US_CanEquipItem(int client, const char[] itemId, char[] reason, int maxlen);
native bool US_TryEquipItem(int client, const char[] itemId, bool notify = true);
native bool US_TryUnequipItem(int client, const char[] itemId, bool notify = true);
native bool US_SetItemEquipped(int client, const char[] itemId, bool equipped, bool notify = true);
native bool US_CanUseItem(int client, const char[] itemId, char[] reason, int maxlen);
native bool US_RegisterItemType(const char[] type, const char[] category = "", bool equippable = true, bool exclusive = false);
native bool US_UnregisterItemType(const char[] type);
native bool US_GetItemMetadata(const char[] itemId, const char[] key, char[] value, int maxlen);

/**
 * Shared storage helpers exposed by the core.
 * Plugins can reuse the core database/config instead of opening their own
 * connection or duplicating escaping/bootstrap logic.
 */
native bool US_IsDatabaseReady();
native bool US_GetDatabaseConfig(char[] buffer, int maxlen);
native bool US_IsMySQL();
native Handle US_GetDatabaseHandle();
native bool US_DB_Escape(const char[] input, char[] output, int maxlen);
native bool US_DB_EnsureTable(const char[] tableId, const char[] mysqlQuery, const char[] sqliteQuery);
// Applies a credit delta and runs `query` in the same transaction. With
// expectedAffected >= 0 the whole operation (credits included) is rolled back
// unless the query affects exactly that many rows; -1 accepts any count.
native bool US_ApplyCreditDeltaWithQuery(int client, int delta, const char[] reason, const char[] query, bool notify = false, int expectedAffected = -1);

/**
 * Initial stats/progression helpers.
 */
native bool US_RegisterStatKey(const char[] statKey);
native bool US_AddStat(int client, const char[] statKey, int amount = 1);
native bool US_SetStatMax(int client, const char[] statKey, int value);
native bool US_RegisterQuest(const char[] questId, const char[] title, int goal, int rewardCredits = 0);
/**
 * maxCompletions: 0 lets the core pick the natural default (1 for a
 * non-repeatable quest, unlimited for a repeatable one); a positive value caps
 * the number of completions. It must not default to 1 here: SourcePawn fills
 * default arguments in at the call site, so a literal 1 would silently cap
 * every repeatable quest at a single completion.
 */
native bool US_RegisterQuestEx(const char[] questId, const char[] title, int goal, int rewardCredits = 0, const char[] rewardItem = "", bool equipRewardItem = false, const char[] category = "Quest Category General", const char[] description = "", bool repeatable = false, int maxCompletions = 0, const char[] requiresQuest = "", int startsAt = 0, int endsAt = 0);
native bool US_UnregisterQuest(const char[] questId);
native bool US_AdvanceQuestProgress(int client, const char[] questId, int amount = 1);
native bool US_SetQuestProgressMax(int client, const char[] questId, int value);
native bool US_GetQuestProgress(int client, const char[] questId, int &progress, bool &rewarded);
native bool US_RegisterLeaderboard(const char[] id, const char[] title, const char[] statKey, const char[] entryPhrase = "Top Profit Entry", int sortOrder = 0);
native bool US_UnregisterLeaderboard(const char[] id);
native bool US_LogAuditEvent(int actor, int target, const char[] action, const char[] itemId = "", int amount = 0, const char[] details = "");

/**
 * Legacy forwards kept for compatibility.
 */
forward void OnStoreCreditsGiven(int client, int amount, const char[] reason);
forward void OnStoreItemPurchased(int client, const char[] itemId);
forward void OnStoreItemEquipped(int client, const char[] itemId, bool equipped);
forward void OnStoreTradeCompleted(int sender, int target, const char[] senderItemId, const char[] targetItemId);

/**
 * Recommended forwards.
 * Pre hooks may return Plugin_Handled or Plugin_Stop to veto the action.
 */
forward Action US_OnPurchasePre(int client, const char[] itemId, bool equipAfterPurchase);
forward void US_OnPurchasePost(int client, const char[] itemId, int price, bool equippedAfterPurchase);
forward Action US_OnEquipPre(int client, const char[] itemId, bool equip);
forward void US_OnEquipPost(int client, const char[] itemId, bool equip);
forward Action US_OnTradePre(int sender, int target, const char[] senderItemId, const char[] targetItemId);
forward void US_OnTradePost(int sender, int target, const char[] senderItemId, const char[] targetItemId);
forward void US_OnCreditsChanged(int client, int delta, int newBalance, const char[] reason);
forward void US_OnInventoryChanged(int client, const char[] itemId, const char[] operation);
forward void US_OnQuestCompleted(int client, const char[] questId, int rewardCredits);
forward void US_OnStoreEnabledChanged(bool enabled);
forward void US_OnClientLoaded(int client);
forward void US_OnItemsReloaded(int itemCount);

public SharedPlugin __pl_umbrella_store =
{
    name = "umbrella_store",
    file = "store_core.smx",
#if defined REQUIRE_PLUGIN
    required = 1,
#else
    required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_umbrella_store_SetNTVOptionals()
{
    MarkNativeAsOptional("US_IsLoaded");
    MarkNativeAsOptional("US_IsEnabled");
    MarkNativeAsOptional("US_GetCredits");
    MarkNativeAsOptional("US_SetCredits");
    MarkNativeAsOptional("US_AddCredits");
    MarkNativeAsOptional("US_TakeCredits");
    MarkNativeAsOptional("US_ApplyCreditDelta");
    MarkNativeAsOptional("US_ApplyCreditDeltas");
    MarkNativeAsOptional("US_HasItem");
    MarkNativeAsOptional("US_GiveItem");
    MarkNativeAsOptional("US_RemoveItem");
    MarkNativeAsOptional("US_Casino_Register");
    MarkNativeAsOptional("US_Casino_Unregister");
    MarkNativeAsOptional("US_OpenCasinoMenu");
    MarkNativeAsOptional("US_GetApiVersion");
    MarkNativeAsOptional("US_OpenStoreMenu");
    MarkNativeAsOptional("US_RegisterMenuSection");
    MarkNativeAsOptional("US_UnregisterMenuSection");
    MarkNativeAsOptional("US_GetItemCount");
    MarkNativeAsOptional("US_GetItemIdByIndex");
    MarkNativeAsOptional("US_GetItemInfo");
    MarkNativeAsOptional("US_GetItemType");
    MarkNativeAsOptional("US_GetItemPrice");
    MarkNativeAsOptional("US_GetEquippedItem");
    MarkNativeAsOptional("US_IsItemEquipped");
    MarkNativeAsOptional("US_GetEquippedItemCount");
    MarkNativeAsOptional("US_GetEquippedItemIdByIndex");
    MarkNativeAsOptional("US_CanPurchaseItem");
    MarkNativeAsOptional("US_TryPurchaseItem");
    MarkNativeAsOptional("US_CanEquipItem");
    MarkNativeAsOptional("US_TryEquipItem");
    MarkNativeAsOptional("US_TryUnequipItem");
    MarkNativeAsOptional("US_SetItemEquipped");
    MarkNativeAsOptional("US_CanUseItem");
    MarkNativeAsOptional("US_RegisterItemType");
    MarkNativeAsOptional("US_UnregisterItemType");
    MarkNativeAsOptional("US_GetItemMetadata");
    MarkNativeAsOptional("US_IsDatabaseReady");
    MarkNativeAsOptional("US_GetDatabaseConfig");
    MarkNativeAsOptional("US_IsMySQL");
    MarkNativeAsOptional("US_GetDatabaseHandle");
    MarkNativeAsOptional("US_DB_Escape");
    MarkNativeAsOptional("US_DB_EnsureTable");
    MarkNativeAsOptional("US_ApplyCreditDeltaWithQuery");
    MarkNativeAsOptional("US_RegisterStatKey");
    MarkNativeAsOptional("US_AddStat");
    MarkNativeAsOptional("US_SetStatMax");
    MarkNativeAsOptional("US_RegisterQuest");
    MarkNativeAsOptional("US_RegisterQuestEx");
    MarkNativeAsOptional("US_UnregisterQuest");
    MarkNativeAsOptional("US_AdvanceQuestProgress");
    MarkNativeAsOptional("US_SetQuestProgressMax");
    MarkNativeAsOptional("US_GetQuestProgress");
    MarkNativeAsOptional("US_RegisterLeaderboard");
    MarkNativeAsOptional("US_UnregisterLeaderboard");
    MarkNativeAsOptional("US_LogAuditEvent");
}
#endif
