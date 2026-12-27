#if defined _umbrella_store_owed_included
 #endinput
#endif
#define _umbrella_store_owed_included

#include <sourcemod>
#include <umbrella_store>
#include <umbrella_store_steamid>

// Credits a casino module owes a player but could not grant (store core
// unavailable, SQL error, credit cap). Every obligation is stored as its own row
// in the store database (store_casino_debts), so it survives plugin reloads,
// map changes and server restarts. The module that recorded a debt pays it back
// automatically once the player is connected and loaded, also while the store
// is disabled.
//
// Paying a debt and reducing its row happen in one transaction, and the row
// change must match the exact id, SteamID, module and amount that were read, or
// nothing is paid. A stale read or a retry can never pay the same debt twice.
//
// Every debt gets an operation id before its first write, protected by a UNIQUE
// key. A paid debt is not deleted at once: its row stays with amount 0 and
// paid_at set, so a late retry of the same insert (after a lost reply) is
// ignored instead of creating the debt again. Two different debts of the same
// amount are separate rows. Paid rows are pruned after USM_OWED_KEEP_PAID_DAYS
// days, so this protection covers retries within that window, not forever (a
// retry only comes from the module's in-memory queue, which does not outlive
// the module).
//
// If the database is unavailable when the debt is created, it is kept in memory
// and stored as soon as the database is back, a bounded number per cycle and
// within a time budget. Debts
// still in memory when the module unloads are written to the error log.
//
// Settling needs store API 8 or newer (US_ApplyCreditDeltaWithQuery with an
// expected row count); against an older core debts are recorded but not paid.

#define USM_OWED_RETRY_INTERVAL 30.0
#define USM_OWED_MAX_CREDITS 2000000000
#define USM_OWED_BATCH 64
#define USM_OWED_FLUSH_PER_CYCLE 50
#define USM_OWED_KEEP_PAID_DAYS 30
#define USM_OWED_MIN_API 8
// Each payment is a synchronous transaction in the core; a cycle stops after
// this many seconds and continues shortly after, so the main thread is never
// held for long whatever the backlog.
#define USM_OWED_CYCLE_BUDGET 0.1
#define USM_OWED_FOLLOWUP_DELAY 1.0
#define USM_OWED_TABLE_ID "casino_debts_v2"
#define USM_OWED_INDEX_ID "casino_debts_v2_index"

enum struct UsmOwedEntry
{
    char opId[64];
    char steamid[32];
    int amount;
    char context[48];
}

Database g_hUsmOwedDB = null;
bool g_bUsmOwedSettling = false;
bool g_bUsmOwedPruned = false;
bool g_bUsmOwedApiWarned = false;
bool g_bUsmOwedFollowUp = false;
int g_iUsmOwedCursor = 0;
ArrayList g_hUsmOwedMemory = null;
char g_szUsmOwedModule[32];
int g_iUsmOwedSequence = 0;
bool g_bUsmOwedLocked = false;

stock void USM_Owed_Init(const char[] moduleName)
{
    strcopy(g_szUsmOwedModule, sizeof(g_szUsmOwedModule), moduleName);
    if (g_hUsmOwedMemory == null)
    {
        g_hUsmOwedMemory = new ArrayList(sizeof(UsmOwedEntry));
    }
    CreateTimer(USM_OWED_RETRY_INTERVAL, USM_Owed_RetryTimer, _, TIMER_REPEAT);
}

// SourceMod aborts a script that is blocked for too long, and the unlock that
// follows never runs. The lock is shared with the core, so a leaked one would
// stop the whole store: it is released on the next frame.
stock void USM_Owed_Lock()
{
    RequestFrame(USM_Owed_ReleaseLeakedLock);
    g_bUsmOwedLocked = true;
    SQL_LockDatabase(g_hUsmOwedDB);
}

stock void USM_Owed_Unlock()
{
    SQL_UnlockDatabase(g_hUsmOwedDB);
    g_bUsmOwedLocked = false;
}

public void USM_Owed_ReleaseLeakedLock(any data)
{
    if (g_bUsmOwedLocked && g_hUsmOwedDB != null)
    {
        LogError("[Umbrella Store] %s had a debt query aborted by SourceMod for taking too long.", g_szUsmOwedModule);
        // Unlocked first: the rollback runs on the database thread.
        USM_Owed_Unlock();
        g_hUsmOwedDB.Query(USM_Owed_OnRollback, "ROLLBACK", _, DBPrio_High);
    }
}

public void USM_Owed_OnRollback(Database db, DBResultSet results, const char[] error, any data)
{
}

stock void USM_Owed_DropDatabase()
{
    if (g_hUsmOwedDB != null)
    {
        delete g_hUsmOwedDB;
    }
    g_hUsmOwedDB = null;
}

stock bool USM_Owed_EnsureDatabase()
{
    // Checked first on every call: the core's natives are unusable while it is
    // unloaded.
    if (!LibraryExists("umbrella_store") || !US_IsDatabaseReady())
    {
        if (!g_bUsmOwedSettling)
        {
            USM_Owed_DropDatabase();
        }
        return false;
    }

    // While a read is in flight its handle stays as it is.
    if (g_bUsmOwedSettling && g_hUsmOwedDB != null)
    {
        return true;
    }

    // A fresh handle every time: when the core is unloaded SourceMod pauses this
    // module, so it never sees the core go away, and after the core loads again
    // an old handle would still point at the previous instance's connection.
    USM_Owed_DropDatabase();
    Handle handle = US_GetDatabaseHandle();
    if (handle == INVALID_HANDLE)
    {
        return false;
    }
    g_hUsmOwedDB = view_as<Database>(handle);

    static const char mysqlTable[] =
        "CREATE TABLE IF NOT EXISTS store_casino_debts (id INT NOT NULL AUTO_INCREMENT PRIMARY KEY, op_id VARCHAR(64) NOT NULL, steamid VARCHAR(32) NOT NULL, module VARCHAR(32) NOT NULL, amount INT NOT NULL, context VARCHAR(64) NOT NULL DEFAULT '', created_at INT NOT NULL, paid_at INT NOT NULL DEFAULT 0, UNIQUE KEY uq_store_casino_debts_op (op_id), INDEX idx_store_casino_debts_lookup (module, steamid, id))";
    static const char sqliteTable[] =
        "CREATE TABLE IF NOT EXISTS store_casino_debts (id INTEGER PRIMARY KEY AUTOINCREMENT, op_id TEXT NOT NULL UNIQUE, steamid TEXT NOT NULL, module TEXT NOT NULL, amount INTEGER NOT NULL, context TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, paid_at INTEGER NOT NULL DEFAULT 0)";
    // MySQL already has the index from CREATE TABLE; "SELECT 1" is a no-op there.
    static const char sqliteIndex[] =
        "CREATE INDEX IF NOT EXISTS idx_store_casino_debts_lookup ON store_casino_debts (module, steamid, id)";

    if (!US_DB_EnsureTable(USM_OWED_TABLE_ID, mysqlTable, sqliteTable)
        || !US_DB_EnsureTable(USM_OWED_INDEX_ID, "SELECT 1", sqliteIndex))
    {
        return false;
    }

    if (!g_bUsmOwedPruned)
    {
        // Each module prunes only its own paid rows, once per load; a failed
        // attempt is retried on the next call. Synchronous because the handle
        // is replaced on the next call.
        char safeModule[64], query[256];
        if (US_DB_Escape(g_szUsmOwedModule, safeModule, sizeof(safeModule)))
        {
            Format(query, sizeof(query),
                "DELETE FROM store_casino_debts WHERE module = '%s' AND amount = 0 AND paid_at > 0 AND paid_at < %d",
                safeModule, GetTime() - USM_OWED_KEEP_PAID_DAYS * 86400);
            USM_Owed_Lock();
            if (SQL_FastQuery(g_hUsmOwedDB, query))
            {
                g_bUsmOwedPruned = true;
            }
            else
            {
                char error[256];
                SQL_GetError(g_hUsmOwedDB, error, sizeof(error));
                LogError("[Umbrella Store] %s could not prune paid debts: %s", g_szUsmOwedModule, error);
            }
            USM_Owed_Unlock();
        }
    }

    return true;
}

stock bool USM_Owed_BuildInsert(const UsmOwedEntry entry, char[] query, int maxlen)
{
    char safeOpId[128], safeSteamId[64], safeModule[64], safeContext[96];
    if (!US_DB_Escape(entry.opId, safeOpId, sizeof(safeOpId))
        || !US_DB_Escape(entry.steamid, safeSteamId, sizeof(safeSteamId))
        || !US_DB_Escape(g_szUsmOwedModule, safeModule, sizeof(safeModule))
        || !US_DB_Escape(entry.context, safeContext, sizeof(safeContext)))
    {
        return false;
    }

    // Idempotent: a retry of an insert that did reach the database, even one
    // whose debt was paid since, is ignored through the UNIQUE op_id.
    Format(query, maxlen,
        "INSERT %s INTO store_casino_debts (op_id, steamid, module, amount, context, created_at) VALUES ('%s', '%s', '%s', %d, '%s', %d)",
        US_IsMySQL() ? "IGNORE" : "OR IGNORE", safeOpId, safeSteamId, safeModule, entry.amount, safeContext, GetTime());
    return true;
}

stock bool USM_Owed_Insert(const UsmOwedEntry entry)
{
    char query[640];
    if (!USM_Owed_EnsureDatabase() || !USM_Owed_BuildInsert(entry, query, sizeof(query)))
    {
        return false;
    }

    USM_Owed_Lock();
    bool ok = SQL_FastQuery(g_hUsmOwedDB, query);
    if (!ok)
    {
        char error[256];
        SQL_GetError(g_hUsmOwedDB, error, sizeof(error));
        LogError("[Umbrella Store] %s could not store a debt: %s", g_szUsmOwedModule, error);
    }
    USM_Owed_Unlock();
    return ok;
}

// Records `amount` credits owed to `client`. Returns false only when the debt
// could not be recorded at all (no SteamID), which is logged.
stock bool USM_Owe(int client, int amount, const char[] context)
{
    if (amount <= 0)
    {
        return true;
    }

    UsmOwedEntry entry;
    if (client < 1 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client)
        || !USM_GetClientSteamId(client, entry.steamid, sizeof(entry.steamid)))
    {
        LogError("[Umbrella Store] %s could not record %d owed credits for client %d (%s): no SteamID.", g_szUsmOwedModule, amount, client, context);
        return false;
    }

    g_iUsmOwedSequence++;
    Format(entry.opId, sizeof(entry.opId), "%s-%d-%d-%d", g_szUsmOwedModule, GetTime(), g_iUsmOwedSequence, GetURandomInt());
    entry.amount = amount;
    strcopy(entry.context, sizeof(entry.context), context);

    if (USM_Owed_Insert(entry))
    {
        LogError("[Umbrella Store] %s could not grant %d credits to %s (%s). Stored as a debt, paid automatically when possible.", g_szUsmOwedModule, amount, entry.steamid, context);
        return true;
    }

    if (g_hUsmOwedMemory == null)
    {
        g_hUsmOwedMemory = new ArrayList(sizeof(UsmOwedEntry));
    }
    g_hUsmOwedMemory.PushArray(entry, sizeof(entry));
    LogError("[Umbrella Store] %s could not grant %d credits to %s (%s) and the database is unavailable. Kept in memory until it can be stored.", g_szUsmOwedModule, amount, entry.steamid, context);
    return true;
}

// Stores up to maxCount debts that were kept in memory (0 = all), in one
// transaction per call so a long queue costs a single disk sync instead of one
// per debt. Each keeps its operation id, so retrying after an uncertain attempt
// cannot duplicate it. Entries are taken from the end, so nothing is shifted;
// if the transaction fails they all stay queued for the next cycle.
stock void USM_Owed_FlushMemory(int maxCount)
{
    if (g_hUsmOwedMemory == null || g_hUsmOwedMemory.Length == 0 || !USM_Owed_EnsureDatabase())
    {
        return;
    }

    int total = g_hUsmOwedMemory.Length;
    int take = (maxCount <= 0 || maxCount > total) ? total : maxCount;

    UsmOwedEntry entry;
    char query[640], error[256];
    bool ok = true;
    bool rolledBack = true;

    USM_Owed_Lock();
    if (!SQL_FastQuery(g_hUsmOwedDB, "BEGIN"))
    {
        ok = false;
    }

    // Also bounded in time (a remote MySQL costs a round trip per insert); what
    // is left waits for the next cycle. The shutdown flush has no time limit.
    float started = GetEngineTime();
    int stored = 0;
    for (int i = total - 1; ok && i >= total - take; i--)
    {
        if (maxCount > 0 && stored > 0 && GetEngineTime() - started > USM_OWED_CYCLE_BUDGET)
        {
            break;
        }

        g_hUsmOwedMemory.GetArray(i, entry, sizeof(entry));
        if (!USM_Owed_BuildInsert(entry, query, sizeof(query)) || !SQL_FastQuery(g_hUsmOwedDB, query))
        {
            ok = false;
        }
        else
        {
            stored++;
        }
    }

    if (ok && !SQL_FastQuery(g_hUsmOwedDB, "COMMIT"))
    {
        ok = false;
    }

    if (!ok)
    {
        SQL_GetError(g_hUsmOwedDB, error, sizeof(error));
        rolledBack = SQL_FastQuery(g_hUsmOwedDB, "ROLLBACK");
    }
    USM_Owed_Unlock();

    if (!rolledBack)
    {
        // The connection belongs to the whole store: never leave a transaction
        // open on it. Harmless when there was none.
        g_hUsmOwedDB.Query(USM_Owed_OnRollback, "ROLLBACK", _, DBPrio_High);
    }

    if (!ok)
    {
        LogError("[Umbrella Store] %s could not store %d queued debts, retrying next cycle: %s", g_szUsmOwedModule, take, error);
        return;
    }

    g_hUsmOwedMemory.Resize(total - stored);
}

stock void USM_Owed_SettleAll()
{
    USM_Owed_FlushMemory(USM_OWED_FLUSH_PER_CYCLE);

    if (g_bUsmOwedSettling || !USM_Owed_EnsureDatabase())
    {
        return;
    }

    // Settling relies on the expected-row check of API 8. An older core would
    // ignore it, so debts are left untouched rather than risk paying twice.
    if (US_GetApiVersion() < USM_OWED_MIN_API)
    {
        if (!g_bUsmOwedApiWarned)
        {
            g_bUsmOwedApiWarned = true;
            LogError("[Umbrella Store] %s needs store API %d or newer to pay stored debts (core has %d). Update store_core.", g_szUsmOwedModule, USM_OWED_MIN_API, US_GetApiVersion());
        }
        return;
    }

    // Only unpaid debts of players connected right now are read, in bounded
    // batches. The batch walks forward by id and starts over at the end, so
    // debts that cannot be paid yet (a player at the credit cap) never keep the
    // ones after them from being reached.
    char safeModule[64], steamid[32], safeSteamId[64], inList[2048], query[2400];
    if (!US_DB_Escape(g_szUsmOwedModule, safeModule, sizeof(safeModule)))
    {
        return;
    }

    inList[0] = '\0';
    int count = 0;
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientConnected(client) || IsFakeClient(client)
            || !USM_GetClientSteamId(client, steamid, sizeof(steamid))
            || !US_DB_Escape(steamid, safeSteamId, sizeof(safeSteamId)))
        {
            continue;
        }

        Format(inList, sizeof(inList), "%s%s'%s'", inList, (count > 0) ? "," : "", safeSteamId);
        count++;
    }

    if (count == 0)
    {
        return;
    }

    Format(query, sizeof(query),
        "SELECT id, steamid, amount FROM store_casino_debts WHERE module = '%s' AND amount > 0 AND id > %d AND steamid IN (%s) ORDER BY id LIMIT %d",
        safeModule, g_iUsmOwedCursor, inList, USM_OWED_BATCH);
    g_bUsmOwedSettling = true;
    g_hUsmOwedDB.Query(USM_Owed_OnRows, query);
}

public void USM_Owed_OnRows(Database db, DBResultSet results, const char[] error, any data)
{
    g_bUsmOwedSettling = false;
    if (results == null)
    {
        LogError("[Umbrella Store] %s could not read stored debts: %s", g_szUsmOwedModule, error);
        return;
    }

    // A full batch moves the cursor past its last row; a short one means the
    // end was reached, so the next cycle starts again from the first debt. A
    // cycle that runs out of time stops at the last row it handled instead.
    bool fullBatch = (results.RowCount >= USM_OWED_BATCH);
    bool outOfTime = false;
    int lastId = 0;
    float started = GetEngineTime();

    if (!LibraryExists("umbrella_store"))
    {
        return;
    }

    // One SteamID -> client map per batch instead of a client scan per row.
    StringMap online = new StringMap();
    char steamid[32];
    for (int client = 1; client <= MaxClients; client++)
    {
        if (IsClientConnected(client) && !IsFakeClient(client) && USM_GetClientSteamId(client, steamid, sizeof(steamid)))
        {
            online.SetValue(steamid, client);
        }
    }

    char safeSteamId[64], safeModule[64], query[384];
    US_DB_Escape(g_szUsmOwedModule, safeModule, sizeof(safeModule));
    while (results.FetchRow())
    {
        if (GetEngineTime() - started > USM_OWED_CYCLE_BUDGET)
        {
            outOfTime = true;
            break;
        }

        int id = results.FetchInt(0);
        results.FetchString(1, steamid, sizeof(steamid));
        int amount = results.FetchInt(2);
        lastId = id;

        int client;
        if (amount <= 0 || !online.GetValue(steamid, client) || !US_DB_Escape(steamid, safeSteamId, sizeof(safeSteamId)))
        {
            continue;
        }

        // Pay what fits below the credit cap; the rest stays in the row.
        int room = USM_OWED_MAX_CREDITS - US_GetCredits(client);
        int pay = (amount > room) ? room : amount;
        if (pay <= 0)
        {
            continue;
        }

        // The row must still hold exactly what was read, or nothing is paid.
        // A fully paid row keeps amount 0 and paid_at as proof of payment.
        if (pay == amount)
        {
            Format(query, sizeof(query),
                "UPDATE store_casino_debts SET amount = 0, paid_at = %d WHERE id = %d AND steamid = '%s' AND module = '%s' AND amount = %d",
                GetTime(), id, safeSteamId, safeModule, amount);
        }
        else
        {
            Format(query, sizeof(query),
                "UPDATE store_casino_debts SET amount = %d WHERE id = %d AND steamid = '%s' AND module = '%s' AND amount = %d",
                amount - pay, id, safeSteamId, safeModule, amount);
        }

        if (US_ApplyCreditDeltaWithQuery(client, pay, "casino_debt", query, false, 1))
        {
            LogMessage("[Umbrella Store] %s paid %d owed credits to %s, %d still owed on that debt.", g_szUsmOwedModule, pay, steamid, amount - pay);
        }
    }

    delete online;

    if (outOfTime)
    {
        g_iUsmOwedCursor = lastId;
        if (!g_bUsmOwedFollowUp)
        {
            g_bUsmOwedFollowUp = true;
            CreateTimer(USM_OWED_FOLLOWUP_DELAY, USM_Owed_FollowUpTimer);
        }
        return;
    }

    g_iUsmOwedCursor = fullBatch ? lastId : 0;
    if (fullBatch && !g_bUsmOwedFollowUp)
    {
        g_bUsmOwedFollowUp = true;
        CreateTimer(USM_OWED_FOLLOWUP_DELAY, USM_Owed_FollowUpTimer);
    }
}

public Action USM_Owed_FollowUpTimer(Handle timer)
{
    g_bUsmOwedFollowUp = false;
    USM_Owed_SettleAll();
    return Plugin_Stop;
}

public Action USM_Owed_RetryTimer(Handle timer)
{
    USM_Owed_SettleAll();
    return Plugin_Continue;
}

// Call from OnPluginEnd, after the module has settled its open games. Debts in
// the database stay there and are paid after the module loads again; debts the
// database never received are written to the error log.
stock void USM_Owed_Shutdown()
{
    USM_Owed_FlushMemory(0);

    if (g_hUsmOwedMemory == null)
    {
        return;
    }

    UsmOwedEntry entry;
    for (int i = 0; i < g_hUsmOwedMemory.Length; i++)
    {
        g_hUsmOwedMemory.GetArray(i, entry, sizeof(entry));
        LogError("[Umbrella Store] %s unloaded with %d credits owed to %s (%s) that could not be stored. Grant them by hand.", g_szUsmOwedModule, entry.amount, entry.steamid, entry.context);
    }
}
