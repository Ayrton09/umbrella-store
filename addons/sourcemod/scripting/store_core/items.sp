// Umbrella Store core: Item registry, item types, metadata, and item config loading.
// Included by store_core.sp.

void BuildItemMetadataKey(const char[] itemId, const char[] key, char[] buffer, int maxlen)
{
    Format(buffer, maxlen, "%s\x01%s", itemId, key);
}

// '|' separates the parts of some menu options: with it in an ID, a trade or a
// gift could be done with another item. The control characters are never typed on
// purpose, and one of them separates the ID from the key in the metadata.
bool IsValidItemId(const char[] itemId)
{
    for (int i = 0; itemId[i] != '\0'; i++)
    {
        int c = itemId[i] & 0xFF;
        if (c < ' ' || c == '|')
        {
            return false;
        }
    }
    return itemId[0] != '\0';
}

void SetItemMetadataValue(const char[] itemId, const char[] key, const char[] value)
{
    if (g_mItemMetadata == null || itemId[0] == '\0' || key[0] == '\0')
    {
        return;
    }

    char metadataKey[192];
    BuildItemMetadataKey(itemId, key, metadataKey, sizeof(metadataKey));
    g_mItemMetadata.SetString(metadataKey, value);
}

void SetItemMetadataValueIfNotEmpty(const char[] itemId, const char[] key, const char[] value)
{
    if (value[0] == '\0')
    {
        return;
    }

    SetItemMetadataValue(itemId, key, value);
}

void SetItemMetadataIntValue(const char[] itemId, const char[] key, int value)
{
    char buffer[32];
    IntToString(value, buffer, sizeof(buffer));
    SetItemMetadataValue(itemId, key, buffer);
}

void TrimMetadataToken(char[] buffer)
{
    TrimString(buffer);

    int len = strlen(buffer);
    if (len >= 2 && ((buffer[0] == '"' && buffer[len - 1] == '"') || (buffer[0] == '\'' && buffer[len - 1] == '\'')))
    {
        for (int i = 1; i < len - 1; i++)
        {
            buffer[i - 1] = buffer[i];
        }
        buffer[len - 2] = '\0';
        TrimString(buffer);
    }
}

void ParseItemMetadataPairs(const char[] itemId, const char[] raw)
{
    int start = 0;
    int len = strlen(raw);
    while (start < len)
    {
        int end = start;
        while (end < len && raw[end] != ';')
        {
            end++;
        }

        char token[256];
        int tokenLen = end - start;
        bool complete = tokenLen < sizeof(token);
        strcopy(token, complete ? tokenLen + 1 : sizeof(token), raw[start]);
        start = end + 1;

        TrimString(token);
        int sep = FindCharInString(token, '=');
        if (sep == -1)
        {
            sep = FindCharInString(token, ':');
        }
        if (sep <= 0)
        {
            if (!complete)
            {
                LogError("%s Item '%s' has a metadata entry that is too long: '%.40s...'. It was ignored.", STORE_LOG_PREFIX, itemId, token);
            }
            continue;
        }

        char key[64], value[256];
        if (sep >= sizeof(key))
        {
            LogError("%s Item '%s' has a metadata key that is too long: '%.40s...'. It was ignored.", STORE_LOG_PREFIX, itemId, token);
            continue;
        }
        strcopy(key, sep + 1, token);
        strcopy(value, sizeof(value), token[sep + 1]);
        TrimMetadataToken(key);
        TrimMetadataToken(value);

        if (!complete)
        {
            LogError("%s Item '%s' has a value that is too long in the metadata key '%s'. It was ignored.", STORE_LOG_PREFIX, itemId, key);
            value[0] = '\0';
        }

        // An empty "plans" is kept, so that the item is not sold for good.
        if (key[0] != '\0' && (value[0] != '\0' || StrEqual(key, "plans")))
        {
            SetItemMetadataValue(itemId, key, value);
        }
    }
}

void StoreConfigStringMetadata(KeyValues kv, const char[] itemId, const char[] configKey, const char[] metadataKey)
{
    char value[PLATFORM_MAX_PATH];
    kv.GetString(configKey, value, sizeof(value), "");
    SetItemMetadataValueIfNotEmpty(itemId, metadataKey, value);
}

void StoreConfigNestedDecalsMetadata(KeyValues kv, const char[] itemId)
{
    char existing[512];
    if (GetItemMetadataValue(itemId, "decals", existing, sizeof(existing)) && existing[0] != '\0')
    {
        return;
    }

    if (!kv.JumpToKey("Decals", false))
    {
        return;
    }

    char decals[512], material[PLATFORM_MAX_PATH];
    if (kv.GotoFirstSubKey())
    {
        do
        {
            kv.GetString("material", material, sizeof(material), "");
            TrimString(material);
            if (material[0] == '\0')
            {
                continue;
            }

            if (decals[0] != '\0')
            {
                StrCat(decals, sizeof(decals), ";");
            }
            StrCat(decals, sizeof(decals), material);
        }
        while (kv.GotoNextKey());

        kv.GoBack();
    }

    kv.GoBack();
    SetItemMetadataValueIfNotEmpty(itemId, "decals", decals);
}

void StoreCommonItemMetadata(KeyValues kv, StoreItem item)
{
    SetItemMetadataValueIfNotEmpty(item.id, "name", item.name);
    SetItemMetadataValueIfNotEmpty(item.id, "type", item.type);
    SetItemMetadataValueIfNotEmpty(item.id, "category", item.category);
    SetItemMetadataValueIfNotEmpty(item.id, "description", item.description);
    SetItemMetadataValueIfNotEmpty(item.id, "rarity", item.rarity);
    SetItemMetadataValueIfNotEmpty(item.id, "value", item.szValue);
    SetItemMetadataValueIfNotEmpty(item.id, "model", item.szModel);
    SetItemMetadataValueIfNotEmpty(item.id, "arms", item.szArms);
    SetItemMetadataValueIfNotEmpty(item.id, "requires_item", item.requires_item);
    SetItemMetadataValueIfNotEmpty(item.id, "bundle_id", item.bundle_id);
    SetItemMetadataValueIfNotEmpty(item.id, "flag", item.flag);
    SetItemMetadataIntValue(item.id, "price", item.price);
    SetItemMetadataIntValue(item.id, "sale_price", item.sale_price);
    SetItemMetadataIntValue(item.id, "team", item.team);
    SetItemMetadataIntValue(item.id, "sort_order", item.sort_order);
    SetItemMetadataIntValue(item.id, "starts_at", item.starts_at);
    SetItemMetadataIntValue(item.id, "ends_at", item.ends_at);
    SetItemMetadataIntValue(item.id, "sell_percent_override", item.sell_percent_override);
    SetItemMetadataIntValue(item.id, "hidden", item.hidden);

    StoreConfigStringMetadata(kv, item.id, "material", "material");
    StoreConfigStringMetadata(kv, item.id, "color", "color");
    StoreConfigStringMetadata(kv, item.id, "width", "width");
    StoreConfigStringMetadata(kv, item.id, "lifetime", "lifetime");
    StoreConfigStringMetadata(kv, item.id, "life", "life");
    StoreConfigStringMetadata(kv, item.id, "attachment", "attachment");
    StoreConfigStringMetadata(kv, item.id, "position", "position");
    StoreConfigStringMetadata(kv, item.id, "angles", "angles");
    StoreConfigStringMetadata(kv, item.id, "slot", "slot");
    StoreConfigStringMetadata(kv, item.id, "bonemerge", "bonemerge");
    StoreConfigStringMetadata(kv, item.id, "grenade", "grenade");
    StoreConfigStringMetadata(kv, item.id, "sound", "sound");
    StoreConfigStringMetadata(kv, item.id, "effect", "effect");
    StoreConfigStringMetadata(kv, item.id, "effect_name", "effect");
    StoreConfigStringMetadata(kv, item.id, "particle", "effect");
    StoreConfigStringMetadata(kv, item.id, "particle_name", "effect");
    StoreConfigStringMetadata(kv, item.id, "file", "file");
    StoreConfigStringMetadata(kv, item.id, "duration", "duration");
    StoreConfigStringMetadata(kv, item.id, "trigger", "trigger");
    StoreConfigStringMetadata(kv, item.id, "cooldown", "cooldown");
    StoreConfigStringMetadata(kv, item.id, "origin", "origin");
    StoreConfigStringMetadata(kv, item.id, "volume", "volume");
    StoreConfigStringMetadata(kv, item.id, "radius", "radius");
    StoreConfigStringMetadata(kv, item.id, "alpha", "alpha");
    StoreConfigStringMetadata(kv, item.id, "decal", "decal");
    StoreConfigStringMetadata(kv, item.id, "decals", "decals");
    StoreConfigStringMetadata(kv, item.id, "idle", "idle");
    StoreConfigStringMetadata(kv, item.id, "idle2", "idle2");
    StoreConfigStringMetadata(kv, item.id, "run", "run");
    StoreConfigStringMetadata(kv, item.id, "spawn", "spawn");
    StoreConfigStringMetadata(kv, item.id, "death", "death");
    StoreConfigStringMetadata(kv, item.id, "spawn_delay", "spawn_delay");
    StoreConfigStringMetadata(kv, item.id, "scale", "scale");
    StoreConfigStringMetadata(kv, item.id, "rainbow", "rainbow");
    StoreConfigStringMetadata(kv, item.id, "random", "random");

    StoreConfigStringMetadata(kv, item.id, "rgb color", "rgb_color");
    StoreConfigStringMetadata(kv, item.id, "rgb_color", "rgb_color");
    StoreConfigStringMetadata(kv, item.id, "start size", "start_size");
    StoreConfigStringMetadata(kv, item.id, "start_size", "start_size");
    StoreConfigStringMetadata(kv, item.id, "end size", "end_size");
    StoreConfigStringMetadata(kv, item.id, "end_size", "end_size");
    StoreConfigStringMetadata(kv, item.id, "base spread", "base_spread");
    StoreConfigStringMetadata(kv, item.id, "base_spread", "base_spread");
    StoreConfigStringMetadata(kv, item.id, "speed spread", "spread_speed");
    StoreConfigStringMetadata(kv, item.id, "spread speed", "spread_speed");
    StoreConfigStringMetadata(kv, item.id, "spread_speed", "spread_speed");
    StoreConfigStringMetadata(kv, item.id, "speed", "speed");
    StoreConfigStringMetadata(kv, item.id, "rate", "rate");
    StoreConfigStringMetadata(kv, item.id, "jet length", "jet_length");
    StoreConfigStringMetadata(kv, item.id, "jet_length", "jet_length");
    StoreConfigStringMetadata(kv, item.id, "twist", "twist");
    StoreConfigStringMetadata(kv, item.id, "density", "density");
    StoreConfigNestedDecalsMetadata(kv, item.id);

    // Read again in full: item.metadata only keeps the first characters.
    char metadata[2048];
    kv.GetString("metadata", metadata, sizeof(metadata), "");
    if (metadata[0] != '\0')
    {
        SetItemMetadataValue(item.id, "raw", metadata);
        ReplaceString(metadata, sizeof(metadata), "\n", ";");
        ReplaceString(metadata, sizeof(metadata), "\r", ";");

        bool complete = strlen(metadata) < sizeof(metadata) - 1;
        if (!complete)
        {
            LogError("%s The metadata of item '%s' is too long (the limit is %d characters). Its last entry was ignored.", STORE_LOG_PREFIX, item.id, sizeof(metadata) - 2);
            int last = FindCharInString(metadata, ';', true);
            metadata[(last == -1) ? 0 : last] = '\0';
        }

        ParseItemMetadataPairs(item.id, metadata);

        // The plans may be in the part that was not read.
        char plans[2];
        if (!complete && !GetItemMetadataValue(item.id, "plans", plans, sizeof(plans)))
        {
            SetItemMetadataValue(item.id, "plans", "");
        }
    }

    // Rental plans have their own key, read after "metadata" so it always wins:
    // inside "metadata" the ';' between plans is read as the pair separator, so
    // only a single plan can be written there.
    // An empty value is kept: it is not the same as not having the key.
    char plans[MAX_ITEM_PLANS_LENGTH];
    kv.GetString("plans", plans, sizeof(plans), "\x01");
    if (plans[0] != '\x01')
    {
        SetItemMetadataValue(item.id, "plans", plans);
    }
}

// Rewrites a path stored in the item metadata with the case it has on disk.
// "prefix" is the folder the value is relative to when it does not start with it.
void ResolveItemMetadataPath(const char[] itemId, const char[] key, const char[] prefix)
{
    char value[PLATFORM_MAX_PATH], original[PLATFORM_MAX_PATH];
    if (!GetItemMetadataValue(itemId, key, original, sizeof(original)) || original[0] == '\0')
    {
        return;
    }

    strcopy(value, sizeof(value), original);
    TrimString(value);
    if (ResolveAssetPathValue(value, sizeof(value), prefix) && !StrEqual(value, original))
    {
        SetItemMetadataValue(itemId, key, value);
    }
}

bool ResolveAssetPathValue(char[] value, int maxlen, const char[] prefix)
{
    if (value[0] == '\0')
    {
        return false;
    }

    if (prefix[0] == '\0' || strncmp(value, prefix, strlen(prefix), false) == 0)
    {
        return USM_ResolvePath(value, maxlen);
    }

    return USM_ResolvePrefixedPath(prefix, value, maxlen);
}

void ResolveItemMetadataPaths(const char[] itemId)
{
    ResolveItemMetadataPath(itemId, "model", "");
    ResolveItemMetadataPath(itemId, "arms", "");
    ResolveItemMetadataPath(itemId, "file", "");
    ResolveItemMetadataPath(itemId, "material", "materials/");
    ResolveItemMetadataPath(itemId, "decal", "materials/");
    ResolveItemMetadataPath(itemId, "sound", "sound/");

    char decals[512];
    if (!GetItemMetadataValue(itemId, "decals", decals, sizeof(decals)) || decals[0] == '\0')
    {
        return;
    }

    char parts[16][PLATFORM_MAX_PATH];
    int count = ExplodeString(decals, ";", parts, sizeof(parts), sizeof(parts[]));
    char resolved[512];
    for (int i = 0; i < count; i++)
    {
        TrimString(parts[i]);
        if (parts[i][0] == '\0')
        {
            continue;
        }

        ResolveAssetPathValue(parts[i], sizeof(parts[]), "materials/");
        if (resolved[0] != '\0')
        {
            StrCat(resolved, sizeof(resolved), ";");
        }
        StrCat(resolved, sizeof(resolved), parts[i]);
    }

    if (!StrEqual(resolved, decals))
    {
        SetItemMetadataValue(itemId, "decals", resolved);
    }
}

bool GetItemMetadataValue(const char[] itemId, const char[] key, char[] value, int maxlen)
{
    value[0] = '\0';

    if (g_mItemMetadata == null || itemId[0] == '\0' || key[0] == '\0')
    {
        return false;
    }

    char metadataKey[192];
    BuildItemMetadataKey(itemId, key, metadataKey, sizeof(metadataKey));
    return g_mItemMetadata.GetString(metadataKey, value, maxlen);
}

bool RegisterItemTypeInternal(const char[] type, const char[] category, bool equippable, bool exclusive, bool isBuiltin = false)
{
    if (type[0] == '\0')
    {
        return false;
    }

    if (g_aItemTypes == null)
    {
        g_aItemTypes = new ArrayList(sizeof(StoreItemTypeDefinition));
    }

    if (g_mItemTypeIndex == null)
    {
        g_mItemTypeIndex = new StringMap();
    }

    StoreItemTypeDefinition definition;
    strcopy(definition.type, sizeof(definition.type), type);
    strcopy(definition.category, sizeof(definition.category), category);
    definition.equippable = equippable ? 1 : 0;
    definition.exclusive = exclusive ? 1 : 0;
    definition.is_builtin = isBuiltin ? 1 : 0;

    int index;
    if (g_mItemTypeIndex.GetValue(type, index) && index >= 0 && index < g_aItemTypes.Length)
    {
        g_aItemTypes.SetArray(index, definition, sizeof(StoreItemTypeDefinition));
        return true;
    }

    index = g_aItemTypes.PushArray(definition, sizeof(StoreItemTypeDefinition));
    if (index < 0)
    {
        return false;
    }

    g_mItemTypeIndex.SetValue(type, index);
    return true;
}

bool UnregisterItemTypeInternal(const char[] type, bool allowBuiltin = false)
{
    if (type[0] == '\0' || g_aItemTypes == null || g_mItemTypeIndex == null)
    {
        return false;
    }

    int index;
    if (!g_mItemTypeIndex.GetValue(type, index) || index < 0 || index >= g_aItemTypes.Length)
    {
        return false;
    }

    StoreItemTypeDefinition definition;
    g_aItemTypes.GetArray(index, definition, sizeof(StoreItemTypeDefinition));
    if (definition.is_builtin && !allowBuiltin)
    {
        return false;
    }

    g_aItemTypes.Erase(index);
    g_mItemTypeIndex.Remove(type);

    for (int i = index; i < g_aItemTypes.Length; i++)
    {
        g_aItemTypes.GetArray(i, definition, sizeof(StoreItemTypeDefinition));
        g_mItemTypeIndex.SetValue(definition.type, i);
    }

    return true;
}

bool FindItemTypeDefinition(const char[] type, StoreItemTypeDefinition definition)
{
    if (type[0] == '\0' || g_aItemTypes == null || g_mItemTypeIndex == null)
    {
        return false;
    }

    int index;
    if (!g_mItemTypeIndex.GetValue(type, index) || index < 0 || index >= g_aItemTypes.Length)
    {
        return false;
    }

    g_aItemTypes.GetArray(index, definition, sizeof(StoreItemTypeDefinition));
    return true;
}

void RegisterBuiltinItemTypes()
{
    RegisterItemTypeInternal("skin", "skins", true, true, true);
    RegisterItemTypeInternal("tag", "chat", true, true, true);
    RegisterItemTypeInternal("namecolor", "chat", true, true, true);
    RegisterItemTypeInternal("chatcolor", "chat", true, true, true);
}

void GetItemCategory(const StoreItem item, char[] buffer, int maxlen)
{
    if (item.category[0] != '\0')
    {
        strcopy(buffer, maxlen, item.category);
        return;
    }

    StoreItemTypeDefinition definition;
    if (FindItemTypeDefinition(item.type, definition) && definition.category[0] != '\0')
    {
        strcopy(buffer, maxlen, definition.category);
        return;
    }

    strcopy(buffer, maxlen, item.type);
}

bool IsItemTypeEquippable(const char[] type)
{
    StoreItemTypeDefinition definition;
    if (FindItemTypeDefinition(type, definition))
    {
        return view_as<bool>(definition.equippable);
    }

    return false;
}

bool IsItemTypeExclusive(const char[] type)
{
    if (StrEqual(type, "pet"))
    {
        return true;
    }

    StoreItemTypeDefinition definition;
    if (FindItemTypeDefinition(type, definition))
    {
        return view_as<bool>(definition.exclusive);
    }

    return false;
}

bool IsBuiltinChatCosmeticType(const char[] type)
{
    return StrEqual(type, "tag") || StrEqual(type, "namecolor") || StrEqual(type, "chatcolor");
}

void InvalidateItemCache()
{
    g_bItemCacheReady = false;

    if (g_mItemIndex != null)
    {
        g_mItemIndex.Clear();
    }

    if (g_mItemMetadata != null)
    {
        g_mItemMetadata.Clear();
    }
}

void RebuildItemCache()
{
    if (g_mItemIndex == null)
    {
        g_mItemIndex = new StringMap();
    }
    else
    {
        g_mItemIndex.Clear();
    }

    StoreItem item;
    for (int i = 0; i < g_aItems.Length; i++)
    {
        g_aItems.GetArray(i, item, sizeof(StoreItem));
        g_mItemIndex.SetValue(item.id, i);
    }

    g_bItemCacheReady = true;
}

int FindStoreItemIndexById(const char[] itemId)
{
    if (itemId[0] == '\0' || g_aItems == null)
    {
        return -1;
    }

    if (!g_bItemCacheReady || g_mItemIndex == null)
    {
        RebuildItemCache();
    }

    int index;
    if (g_mItemIndex != null && g_mItemIndex.GetValue(itemId, index) && index >= 0 && index < g_aItems.Length)
    {
        return index;
    }

    RebuildItemCache();

    if (g_mItemIndex != null && g_mItemIndex.GetValue(itemId, index) && index >= 0 && index < g_aItems.Length)
    {
        return index;
    }

    return -1;
}

bool FindStoreItemById(const char[] itemId, StoreItem item)
{
    int index = FindStoreItemIndexById(itemId);
    if (index == -1)
    {
        return false;
    }

    g_aItems.GetArray(index, item, sizeof(StoreItem));
    return true;
}

bool HasTxtExtension(const char[] fileName)
{
    int len = strlen(fileName);
    if (len < 5)
    {
        return false;
    }

    return StrEqual(fileName[len - 4], ".txt", false);
}

// Cannot fail: every file was imported before the old catalog was cleared.
void LoadItemsFromConfig(KeyValues kv, const char[] path, int &loadedSkins, int &loadedTags, int &loadedNameColors, int &loadedChatColors, int &loadedCustom)
{
    if (!kv.GotoFirstSubKey())
    {
        return;
    }

    StoreItem item;
    do
    {
        item.id[0] = '\0';
        item.name[0] = '\0';
        item.type[0] = '\0';
        item.category[0] = '\0';
        item.description[0] = '\0';
        item.rarity[0] = '\0';
        item.szModel[0] = '\0';
        item.szArms[0] = '\0';
        item.szValue[0] = '\0';
        item.metadata[0] = '\0';
        item.requires_item[0] = '\0';
        item.bundle_id[0] = '\0';
        item.flag[0] = '\0';
        item.owners_only = false;
        item.price = 0;
        item.sale_price = -1;
        item.team = 0;
        item.sort_order = 0;
        item.starts_at = 0;
        item.ends_at = 0;
        item.sell_percent_override = -1;
        item.hidden = 0;

        kv.GetSectionName(item.id, sizeof(item.id));
        if (!IsValidItemId(item.id))
        {
            LogError("%s The item '%s' was skipped in %s: an ID cannot be empty or have the character |.", STORE_LOG_PREFIX, item.id, path);
            continue;
        }

        int existingIndex;
        if (g_mItemIndex != null && g_mItemIndex.GetValue(item.id, existingIndex))
        {
            LogError("%s Duplicate item id in config: %s from %s", STORE_LOG_PREFIX, item.id, path);
            continue;
        }

        kv.GetString("name", item.name, sizeof(item.name), "Item");
        kv.GetString("type", item.type, sizeof(item.type), "skin");
        kv.GetString("category", item.category, sizeof(item.category), "");
        kv.GetString("description", item.description, sizeof(item.description), "");
        kv.GetString("rarity", item.rarity, sizeof(item.rarity), "common");
        kv.GetString("model", item.szModel, sizeof(item.szModel), "");
        kv.GetString("arms", item.szArms, sizeof(item.szArms), "");
        // Use the case the files have on disk (Linux servers are case sensitive).
        USM_ResolvePath(item.szModel, sizeof(item.szModel));
        USM_ResolvePath(item.szArms, sizeof(item.szArms));
        kv.GetString("value", item.szValue, sizeof(item.szValue), "");
        kv.GetString("metadata", item.metadata, sizeof(item.metadata), "");
        kv.GetString("requires_item", item.requires_item, sizeof(item.requires_item), "");
        kv.GetString("bundle_id", item.bundle_id, sizeof(item.bundle_id), "");
        kv.GetString("flag", item.flag, sizeof(item.flag), "");
        ReadItemOwners(kv, item);
        item.price = kv.GetNum("price", 0);
        item.sale_price = kv.GetNum("sale_price", -1);
        item.team = kv.GetNum("team", 0);
        item.sort_order = kv.GetNum("sort_order", 0);
        item.starts_at = kv.GetNum("starts_at", 0);
        item.ends_at = kv.GetNum("ends_at", 0);
        item.sell_percent_override = kv.GetNum("sell_percent_override", -1);
        item.hidden = kv.GetNum("hidden", 0);

        if (item.price < 0)
        {
            LogError("%s Item '%s' has an invalid negative price %d. It was clamped to 0.", STORE_LOG_PREFIX, item.id, item.price);
            item.price = 0;
        }

        if (item.sale_price < -1)
        {
            item.sale_price = -1;
        }

        if (item.sell_percent_override > 100)
        {
            item.sell_percent_override = 100;
        }
        else if (item.sell_percent_override < -1)
        {
            item.sell_percent_override = -1;
        }

        if (item.ends_at > 0 && item.starts_at > 0 && item.ends_at < item.starts_at)
        {
            LogError("%s Item '%s' has ends_at earlier than starts_at. ends_at was ignored.", STORE_LOG_PREFIX, item.id);
            item.ends_at = 0;
        }

        if (StrEqual(item.requires_item, item.id))
        {
            LogError("%s Item '%s' cannot require itself. requires_item was ignored.", STORE_LOG_PREFIX, item.id);
            item.requires_item[0] = '\0';
        }

        if (StrEqual(item.type, "skin"))
        {
            if (item.szModel[0] == '\0' || !FileExists(item.szModel, true))
            {
                LogError("%s Invalid skin '%s': missing model '%s'", STORE_LOG_PREFIX, item.id, item.szModel);
                continue;
            }

            if (item.szArms[0] != '\0' && !FileExists(item.szArms, true))
            {
                LogError("%s Invalid arms for '%s': '%s'", STORE_LOG_PREFIX, item.id, item.szArms);
                item.szArms[0] = '\0';
            }
            PrecacheSkin(item);
        }

        int pushedIndex = g_aItems.PushArray(item, sizeof(StoreItem));
        if (g_mItemIndex != null)
        {
            g_mItemIndex.SetValue(item.id, pushedIndex);
        }

        StoreCommonItemMetadata(kv, item);
        ResolveItemMetadataPaths(item.id);

        int planDays[MAX_ITEM_PLANS], planPrice[MAX_ITEM_PLANS];
        GetItemPlans(item, planDays, planPrice, true);

        if (StrEqual(item.type, "skin"))
        {
            loadedSkins++;
        }
        else if (StrEqual(item.type, "tag"))
        {
            loadedTags++;
        }
        else if (StrEqual(item.type, "namecolor"))
        {
            loadedNameColors++;
        }
        else if (StrEqual(item.type, "chatcolor"))
        {
            loadedChatColors++;
        }
        else
        {
            loadedCustom++;
        }
    }
    while (kv.GotoNextKey());
}

// "steamid": one or more SteamIDs separated by ; , or spaces. With no valid one,
// or with an empty value, the item is for nobody, never for everybody.
void ReadItemOwners(KeyValues kv, StoreItem item)
{
    for (int i = 0; i < MAX_ITEM_OWNERS; i++)
    {
        item.owners[i] = 0;
    }

    char list[1024], part[64];
    kv.GetString("steamid", list, sizeof(list), "\x01");
    item.owners_only = !StrEqual(list, "\x01");
    if (!item.owners_only)
    {
        return;
    }

    // A cut SteamID could be the one of somebody else.
    if (strlen(list) >= sizeof(list) - 1)
    {
        LogError("%s The \"steamid\" of item '%s' is too long. Nobody can get it.", STORE_LOG_PREFIX, item.id);
        return;
    }

    ReplaceString(list, sizeof(list), ",", " ");
    ReplaceString(list, sizeof(list), ";", " ");

    int count = 0, pos = 0, next;
    do
    {
        next = BreakString(list[pos], part, sizeof(part));
        pos += next;
        if (part[0] == '\0')
        {
            continue;
        }

        int account = ParseSteamAccountId(part);
        if (account == 0)
        {
            LogError("%s Item '%s' has an invalid SteamID '%s'. It was ignored.", STORE_LOG_PREFIX, item.id, part);
        }
        else if (count >= MAX_ITEM_OWNERS)
        {
            LogError("%s Item '%s' has more than %d SteamIDs. '%s' was ignored.", STORE_LOG_PREFIX, item.id, MAX_ITEM_OWNERS, part);
        }
        else
        {
            item.owners[count++] = account;
        }
    }
    while (next != -1);

    if (count == 0)
    {
        LogError("%s The \"steamid\" of item '%s' has no valid SteamID. Nobody can get it.", STORE_LOG_PREFIX, item.id);
    }
}

void PrecacheSkin(StoreItem item)
{
    PrecacheModel(item.szModel, true);
    USM_AddModelDownloads(item.szModel);
    if (item.szArms[0] != '\0')
    {
        PrecacheModel(item.szArms, true);
        USM_AddModelDownloads(item.szArms);
    }
}

// The .txt files of the items folder, in alphabetical order.
void AddItemsConfigDirectory(const char[] dirPath, ArrayList files)
{
    DirectoryListing listing = OpenDirectory(dirPath);
    if (listing == null)
    {
        return;
    }

    ArrayList found = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
    char entry[PLATFORM_MAX_PATH], filePath[PLATFORM_MAX_PATH];
    FileType fileType;

    while (listing.GetNext(entry, sizeof(entry), fileType))
    {
        if (fileType != FileType_File || !HasTxtExtension(entry))
        {
            continue;
        }

        Format(filePath, sizeof(filePath), "%s/%s", dirPath, entry);
        found.PushString(filePath);
    }

    delete listing;

    SortADTArray(found, Sort_Ascending, Sort_String);
    for (int i = 0; i < found.Length; i++)
    {
        found.GetString(i, filePath, sizeof(filePath));
        files.PushString(filePath);
    }

    delete found;
}

bool IsConfigSpace(int c)
{
    return c == ' ' || (c >= '\t' && c <= '\r');
}

// KeyValues.ImportFromFile also succeeds with a missing brace or quote, and the
// sections after it are lost without a word. This reads the file with the same
// rules and logs the line of the first error. Values outside of an item or quest
// are errors too, because they are never read; an empty main section is not.
// "entries" is the number of sections inside the main one.
bool CheckConfigSyntax(const char[] path, bool needsContent, int &entries)
{
    entries = 0;
    File file = OpenFile(path, "rb");
    if (file == null)
    {
        LogError("%s Could not open config: %s", STORE_LOG_PREFIX, path);
        return false;
    }

    int data[1024];
    int size, line = 1, tokenLine, depth, sections, previous;
    int step = 1;   // bytes per character
    int roots, looseLine, looseBefore;
    bool hasKey, inQuotes, inWord, inComment, inCondition, first = true;
    char problem[96];

    while (problem[0] == '\0' && (size = file.Read(data, sizeof(data), 1)) > 0)
    {
        int i = 0;
        if (first)
        {
            first = false;
            if (size >= 2 && (data[0] & 0xFF) == 0xFE && (data[1] & 0xFF) == 0xFF)
            {
                // The game loads nothing from it, and does not say so.
                strcopy(problem, sizeof(problem), "UTF-16 BE is not supported, save it as UTF-8");
                break;
            }
            if (size >= 2 && (data[0] & 0xFF) == 0xFF && (data[1] & 0xFF) == 0xFE)
            {
                step = 2;   // UTF-16 LE
                i = 2;
            }
            if (size >= 3 && (data[0] & 0xFF) == 0xEF && (data[1] & 0xFF) == 0xBB && (data[2] & 0xFF) == 0xBF)
            {
                i = 3;
            }
        }

        for (; i < size && problem[0] == '\0'; i += step)
        {
            int c = data[i] & 0xFF;
            if (step == 2 && i + 1 < size && (data[i + 1] & 0xFF) != 0)
            {
                c = 'x';   // not an ASCII character, so it is part of a text
            }
            int before = previous;
            previous = c;
            if (c == '\n')
            {
                line++;
            }

            if (inComment)
            {
                inComment = c != '\n';
                continue;
            }
            if (inQuotes)
            {
                inQuotes = c != '"';
                continue;
            }
            if (inCondition)
            {
                inCondition = c != ']' && c != '\n';
                continue;
            }
            if (inWord)
            {
                if (c == '/' && before == '/' && tokenLine < 0)
                {
                    // The word was the start of a comment.
                    inWord = false;
                    inComment = true;
                    hasKey = !hasKey;
                    looseLine = looseBefore;
                    continue;
                }
                tokenLine = line;
                if (!IsConfigSpace(c) && c != '"' && c != '{' && c != '}')
                {
                    continue;
                }
                inWord = false;
            }

            if (IsConfigSpace(c))
            {
                continue;
            }
            if (c == '{')
            {
                if (!hasKey)
                {
                    strcopy(problem, sizeof(problem), "a { without a name before it");
                }
                hasKey = false;
                if (depth == 1)
                {
                    entries++;
                }
                else if (depth == 0 && ++roots > 1)
                {
                    strcopy(problem, sizeof(problem), "a second main section, which the game does not read");
                }
                depth++;
                sections++;
            }
            else if (c == '}')
            {
                if (hasKey)
                {
                    strcopy(problem, sizeof(problem), "a key without a value before }");
                }
                else if (--depth < 0)
                {
                    strcopy(problem, sizeof(problem), "one } too many");
                }
            }
            else if (c == '[')
            {
                inCondition = true;
            }
            else
            {
                // A key, or the value of the key before it.
                looseBefore = looseLine;
                if (hasKey && depth == 1 && looseLine == 0)
                {
                    looseLine = line;
                }
                hasKey = !hasKey;
                inQuotes = c == '"';
                inWord = !inQuotes;
                tokenLine = (c == '/') ? -1 : line;
            }
        }
    }
    delete file;

    if (problem[0] == '\0')
    {
        if (inQuotes)
        {
            strcopy(problem, sizeof(problem), "a quote is missing somewhere above");
        }
        else if (depth > 0)
        {
            strcopy(problem, sizeof(problem), "a } is missing somewhere above");
        }
        else if (hasKey)
        {
            strcopy(problem, sizeof(problem), "the last key has no value");
        }
        else if (looseLine > 0)
        {
            line = looseLine;
            strcopy(problem, sizeof(problem), "a value directly inside the main section, is the section with the ID missing?");
        }
        else if (needsContent && sections == 0)
        {
            strcopy(problem, sizeof(problem), "the file is empty");
        }
    }

    if (problem[0] != '\0')
    {
        LogError("%s Syntax error in %s, line %d: %s.", STORE_LOG_PREFIX, path, line, problem);
        return false;
    }
    return true;
}

// Checks and imports a config. "valid" is set to false if it has errors, but what
// could be read is still returned; null if nothing could be.
KeyValues ImportConfig(const char[] name, const char[] path, bool needsContent, bool &valid)
{
    int entries;
    if (!CheckConfigSyntax(path, needsContent, entries))
    {
        valid = false;
    }

    KeyValues kv = new KeyValues(name);
    bool imported = FileExists(path) && kv.ImportFromFile(path);
    if (imported && entries > 0)
    {
        imported = kv.GotoFirstSubKey();
        kv.Rewind();
    }
    if (!imported)
    {
        LogError("%s Failed to load config: %s", STORE_LOG_PREFIX, path);
        valid = false;
        delete kv;
    }
    return kv;
}

// Returns false if some file has errors. A catalog that was already loaded is
// kept then; without one, whatever can be read is loaded.
bool LoadItemsConfig()
{
    ArrayList files = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), STORE_ITEMS_CONFIG);
    files.PushString(path);
    BuildPath(Path_SM, path, sizeof(path), STORE_ITEMS_DIR);
    AddItemsConfigDirectory(path, files);

    // Everything is imported before the catalog in use is touched.
    bool valid = true;
    ArrayList configs = new ArrayList();
    for (int i = 0; i < files.Length; i++)
    {
        files.GetString(i, path, sizeof(path));
        configs.Push(ImportConfig("Items", path, i == 0, valid));
    }

    if (valid || g_aItems.Length == 0)
    {
        ReplaceCatalog(files, configs);
    }
    else
    {
        LogError("%s The items were not reloaded: the %d items loaded before are still in use.", STORE_LOG_PREFIX, g_aItems.Length);

        // On a new map their files have to be precached again.
        StoreItem item;
        for (int i = 0; i < g_aItems.Length; i++)
        {
            g_aItems.GetArray(i, item, sizeof(StoreItem));
            if (StrEqual(item.type, "skin"))
            {
                PrecacheSkin(item);
            }
        }
    }

    for (int i = 0; i < configs.Length; i++)
    {
        KeyValues kv = configs.Get(i);
        delete kv;
    }
    delete configs;
    delete files;
    return valid;
}

void ReplaceCatalog(ArrayList files, ArrayList configs)
{
    InvalidateOpenMenus();
    g_aItems.Clear();
    InvalidateItemCache();

    if (g_mItemIndex == null)
    {
        g_mItemIndex = new StringMap();
    }

    int loadedSkins = 0;
    int loadedTags = 0;
    int loadedNameColors = 0;
    int loadedChatColors = 0;
    int loadedCustom = 0;

    char path[PLATFORM_MAX_PATH];
    for (int i = 0; i < files.Length; i++)
    {
        KeyValues kv = configs.Get(i);
        if (kv != null)
        {
            files.GetString(i, path, sizeof(path));
            LoadItemsFromConfig(kv, path, loadedSkins, loadedTags, loadedNameColors, loadedChatColors, loadedCustom);
        }
    }

    RebuildItemCache();
    LogMessage("%s Loaded item config: %d items (skins=%d, tags=%d, namecolors=%d, chatcolors=%d, custom=%d).",
        STORE_LOG_PREFIX,
        g_aItems.Length,
        loadedSkins,
        loadedTags,
        loadedNameColors,
        loadedChatColors,
        loadedCustom);
    ForwardItemsReloaded();
}
