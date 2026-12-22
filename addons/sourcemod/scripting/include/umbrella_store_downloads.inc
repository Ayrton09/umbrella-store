#if defined _umbrella_store_downloads_included
 #endinput
#endif
#define _umbrella_store_downloads_included

// Download and precache helpers shared by store_core and the store modules.
// No dependency on umbrella_store.inc, so the core can include it too.

#include <sourcemod>
#include <sdktools>

#define USM_MAX_MODEL_MATERIALS 64
#define USM_MAX_MODEL_MATERIAL_DIRS 8

static const char g_USM_ModelExts[][] =
{
    ".phy",
    ".sw.vtx",
    ".dx80.vtx",
    ".dx90.vtx",
    ".vtx",
    ".xbox.vtx",
    ".vvd"
};

static const char g_USM_MaterialKeys[][] =
{
    "$basetexture",
    "$bumpmap",
    "$lightwarptexture",
    "$phongexponenttexture",
    "$envmapmask",
    "$selfillummask",
    "$detail",
    "$envmap",
    "$phongwarptexture",
    "$ambientoccltexture",
    "$ambientocclusiontexture"
};

// A missing asset is logged once, not again on every map change.
static StringMap g_USM_LoggedMissing;

stock void USM_LogMissingAsset(const char[] kind, const char[] path)
{
    if (g_USM_LoggedMissing == null)
    {
        g_USM_LoggedMissing = new StringMap();
    }

    if (!g_USM_LoggedMissing.SetValue(path, true, false))
    {
        return;
    }

    LogError("[Umbrella Store] Missing %s asset: %s", kind, path);
}

// Linux file systems are case sensitive, so "materials/Models/Hat.vmt" in a
// config does not find "materials/models/hat.vmt" on disk. These caches map
// lowercase names to the real ones and are rebuilt on every map.
static StringMap g_USM_CaseDirs;
static StringMap g_USM_CasePaths;
static char g_USM_CaseMap[PLATFORM_MAX_PATH];
static float g_USM_CaseTime;

static void USM_LowerCopy(const char[] input, char[] output, int maxlen)
{
    int i = 0;
    for (; input[i] != '\0' && i < maxlen - 1; i++)
    {
        output[i] = CharToLower(input[i]);
    }
    output[i] = '\0';
}

static void USM_CaseCacheCheck()
{
    char map[PLATFORM_MAX_PATH];
    GetCurrentMap(map, sizeof(map));
    float now = GetGameTime();

    if (g_USM_CasePaths != null && now >= g_USM_CaseTime && StrEqual(map, g_USM_CaseMap))
    {
        g_USM_CaseTime = now;
        return;
    }

    if (g_USM_CaseDirs != null)
    {
        StringMapSnapshot snapshot = g_USM_CaseDirs.Snapshot();
        char key[PLATFORM_MAX_PATH];
        for (int i = 0; i < snapshot.Length; i++)
        {
            snapshot.GetKey(i, key, sizeof(key));
            StringMap names;
            if (g_USM_CaseDirs.GetValue(key, names))
            {
                delete names;
            }
        }
        delete snapshot;
        delete g_USM_CaseDirs;
    }
    delete g_USM_CasePaths;

    g_USM_CaseDirs = new StringMap();
    g_USM_CasePaths = new StringMap();
    strcopy(g_USM_CaseMap, sizeof(g_USM_CaseMap), map);
    g_USM_CaseTime = now;
}

// Finds the entry of directory "dir" (real case, "" for the game folder) whose
// name matches "name" ignoring case.
static bool USM_FindDirEntry(const char[] dir, const char[] name, char[] entry, int maxlen)
{
    char candidate[PLATFORM_MAX_PATH];
    if (dir[0] != '\0')
    {
        Format(candidate, sizeof(candidate), "%s/%s", dir, name);
    }
    else
    {
        strcopy(candidate, sizeof(candidate), name);
    }

    if (FileExists(candidate, false) || DirExists(candidate, false))
    {
        strcopy(entry, maxlen, name);
        return true;
    }

    char dirKey[PLATFORM_MAX_PATH];
    strcopy(dirKey, sizeof(dirKey), dir[0] != '\0' ? dir : ".");

    StringMap names;
    if (!g_USM_CaseDirs.GetValue(dirKey, names))
    {
        names = new StringMap();
        DirectoryListing listing = OpenDirectory(dirKey, false);
        if (listing != null)
        {
            char found[PLATFORM_MAX_PATH], lower[PLATFORM_MAX_PATH];
            FileType type;
            while (listing.GetNext(found, sizeof(found), type))
            {
                if (StrEqual(found, ".") || StrEqual(found, ".."))
                {
                    continue;
                }

                USM_LowerCopy(found, lower, sizeof(lower));
                names.SetString(lower, found, false);
            }
            delete listing;
        }
        g_USM_CaseDirs.SetValue(dirKey, names);
    }

    char lowerName[PLATFORM_MAX_PATH];
    USM_LowerCopy(name, lowerName, sizeof(lowerName));
    return names.GetString(lowerName, entry, maxlen);
}

static bool USM_WalkPathCase(const char[] path, char[] real, int maxlen)
{
    real[0] = '\0';

    char segment[PLATFORM_MAX_PATH], entry[PLATFORM_MAX_PATH];
    int pos = 0;
    int length = strlen(path);

    while (pos < length)
    {
        int next = FindCharInString(path[pos], '/');
        int segLength = (next == -1) ? length - pos : next;

        if (segLength > 0)
        {
            strcopy(segment, segLength + 1 < sizeof(segment) ? segLength + 1 : sizeof(segment), path[pos]);
            if (StrEqual(segment, ".") || StrEqual(segment, ".."))
            {
                return false;
            }

            if (!USM_FindDirEntry(real, segment, entry, sizeof(entry)))
            {
                return false;
            }

            if (real[0] != '\0')
            {
                Format(real, maxlen, "%s/%s", real, entry);
            }
            else
            {
                strcopy(real, maxlen, entry);
            }
        }

        pos += segLength + 1;
    }

    return real[0] != '\0' && FileExists(real, false);
}

// Checks that a game file exists and rewrites "path" with the case it has on
// disk. Paths that only exist through the game's search paths (VPKs, custom/)
// are left as they are. Returns whether the file exists.
stock bool USM_ResolvePath(char[] path, int maxlen)
{
    if (path[0] == '\0')
    {
        return false;
    }

    ReplaceString(path, maxlen, "\\", "/");

    if (FileExists(path, false))
    {
        return true;
    }

    USM_CaseCacheCheck();

    char lower[PLATFORM_MAX_PATH], real[PLATFORM_MAX_PATH];
    USM_LowerCopy(path, lower, sizeof(lower));

    if (!g_USM_CasePaths.GetString(lower, real, sizeof(real)))
    {
        if (!USM_WalkPathCase(path, real, sizeof(real)))
        {
            real[0] = '\0';
        }
        g_USM_CasePaths.SetString(lower, real);
    }

    if (real[0] != '\0')
    {
        strcopy(path, maxlen, real);
        return true;
    }

    return FileExists(path, true);
}

// Same as USM_ResolvePath for paths stored without their folder prefix, such as
// sounds ("sound/" + value) or materials ("materials/" + value).
stock bool USM_ResolvePrefixedPath(const char[] prefix, char[] value, int maxlen)
{
    char full[PLATFORM_MAX_PATH];
    Format(full, sizeof(full), "%s%s", prefix, value);
    if (!USM_ResolvePath(full, sizeof(full)))
    {
        return false;
    }

    int prefixLength = strlen(prefix);
    if (strncmp(full, prefix, prefixLength, false) == 0)
    {
        strcopy(value, maxlen, full[prefixLength]);
    }
    return true;
}

stock bool USM_AddDownloadFile(const char[] rawPath, bool logMissing = true)
{
    if (rawPath[0] == '\0')
    {
        return false;
    }

    char path[PLATFORM_MAX_PATH];
    strcopy(path, sizeof(path), rawPath);
    if (!USM_ResolvePath(path, sizeof(path)))
    {
        if (logMissing)
        {
            USM_LogMissingAsset("download", path);
        }
        return false;
    }

    // The engine rebuilds the downloads table on every map change, so a cache
    // kept in the plugin would skip every file from the second map on. Ask the
    // table itself instead.
    int table = FindStringTable("downloadables");
    if (table != INVALID_STRING_TABLE && FindStringIndex(table, path) != INVALID_STRING_INDEX)
    {
        return true;
    }

    AddFileToDownloadsTable(path);
    return true;
}

stock void USM_AddDownloadIfExists(const char[] path)
{
    USM_AddDownloadFile(path);
}

stock bool USM_ReadFileStringUntilNull(File file, char[] buffer, int maxlen)
{
    buffer[0] = '\0';
    if (file == null || maxlen <= 0)
    {
        return false;
    }

    int data;
    int written = 0;
    while (!IsEndOfFile(file) && ReadFileCell(file, data, 1) == 1)
    {
        if (data == 0)
        {
            break;
        }

        if (written < maxlen - 1)
        {
            buffer[written++] = data;
        }
    }
    buffer[written] = '\0';
    return written > 0;
}

static const char g_USM_StockPlayerTextures[][] =
{
    "ct_gign",
    "ct_gsg9",
    "ct_sas",
    "ct_urban",
    "t_arctic",
    "t_guerilla",
    "t_leet",
    "t_phoenix"
};

stock bool USM_IsStockPlayerTexture(const char[] name)
{
    for (int i = 0; i < sizeof(g_USM_StockPlayerTextures); i++)
    {
        if (StrEqual(name, g_USM_StockPlayerTextures[i], false))
        {
            return true;
        }
    }
    return false;
}

stock int USM_ParseModelMaterialFiles(const char[] modelPath, char materials[][PLATFORM_MAX_PATH], int maxMaterials, int maxlen)
{
    if (maxMaterials <= 0 || maxlen <= 0)
    {
        return 0;
    }

    File file = OpenFile(modelPath, "rb", true);
    if (file == null)
    {
        return 0;
    }

    int modelId;
    int version;
    int textureCount;
    int textureOffset;
    int textureDirCount;
    int textureDirOffset;

    if (!ReadFileCell(file, modelId, 4) || !ReadFileCell(file, version, 4))
    {
        delete file;
        return 0;
    }

    // "IDST" little endian. Without this a non-MDL (or truncated) file is parsed
    // as if its arbitrary bytes were header fields.
    if (modelId != 0x54534449)
    {
        delete file;
        return 0;
    }

    int fileSize = FileSize(modelPath, true);
    if (fileSize <= 0)
    {
        delete file;
        return 0;
    }

    FileSeek(file, 204, SEEK_SET);
    ReadFileCell(file, textureCount, 4);
    ReadFileCell(file, textureOffset, 4);
    ReadFileCell(file, textureDirCount, 4);
    ReadFileCell(file, textureDirOffset, 4);

    if (textureCount <= 0 || textureOffset <= 0 || textureDirCount <= 0 || textureDirOffset <= 0)
    {
        delete file;
        return 0;
    }

    // textureCount comes straight from the file, so a corrupt value could spin
    // this loop billions of times (each iteration seeking and reading) and hang
    // the server. Every entry is 64 bytes, so anything past the file cannot be
    // real.
    if (textureOffset >= fileSize || textureDirOffset >= fileSize)
    {
        delete file;
        return 0;
    }

    int maxTextures = (fileSize - textureOffset) / 64;
    if (textureCount > maxTextures)
    {
        textureCount = maxTextures;
    }

    // A model can list several material folders ($cdmaterials). The engine
    // looks for every texture in each of them, in order, so use the first
    // folder where the material exists.
    char materialDirs[USM_MAX_MODEL_MATERIAL_DIRS][PLATFORM_MAX_PATH];
    int dirCount = 0;
    for (int d = 0; d < textureDirCount && dirCount < USM_MAX_MODEL_MATERIAL_DIRS; d++)
    {
        int dirStringOffset;
        FileSeek(file, textureDirOffset + (d * 4), SEEK_SET);
        if (!ReadFileCell(file, dirStringOffset, 4) || dirStringOffset <= 0 || dirStringOffset >= fileSize)
        {
            continue;
        }

        FileSeek(file, dirStringOffset, SEEK_SET);
        USM_ReadFileStringUntilNull(file, materialDirs[dirCount], sizeof(materialDirs[]));
        ReplaceString(materialDirs[dirCount], sizeof(materialDirs[]), "\\", "/");

        // The stored directory does not always carry a trailing separator, and
        // the paths below concatenate it directly with the material name.
        int dirLength = strlen(materialDirs[dirCount]);
        if (dirLength > 0 && materialDirs[dirCount][dirLength - 1] != '/' && dirLength + 1 < sizeof(materialDirs[]))
        {
            materialDirs[dirCount][dirLength] = '/';
            materialDirs[dirCount][dirLength + 1] = '\0';
        }
        dirCount++;
    }

    if (dirCount == 0)
    {
        materialDirs[0][0] = '\0';
        dirCount = 1;
    }

    int count = 0;
    char materialName[PLATFORM_MAX_PATH], candidate[PLATFORM_MAX_PATH];
    for (int i = 0; i < textureCount && count < maxMaterials; i++)
    {
        int nameOffset;
        FileSeek(file, textureOffset + (i * 64), SEEK_SET);
        ReadFileCell(file, nameOffset, 4);
        if (nameOffset <= 0)
        {
            continue;
        }

        FileSeek(file, textureOffset + (i * 64) + nameOffset, SEEK_SET);
        if (!USM_ReadFileStringUntilNull(file, materialName, sizeof(materialName)) || materialName[0] == '\0')
        {
            continue;
        }

        ReplaceString(materialName, sizeof(materialName), "\\", "/");

        // Fall back to the first folder, so a material missing everywhere is
        // still reported with a real path.
        Format(materials[count], maxlen, "materials/%s%s.vmt", materialDirs[0], materialName);
        bool found = false;
        for (int d = 0; d < dirCount; d++)
        {
            Format(candidate, sizeof(candidate), "materials/%s%s.vmt", materialDirs[d], materialName);
            if (USM_ResolvePath(candidate, sizeof(candidate)))
            {
                strcopy(materials[count], maxlen, candidate);
                found = true;
                break;
            }
        }

        // Player models ported from a stock one often keep a reference to the
        // stock texture (t_arctic, ct_urban...) that no mesh uses. When it is
        // found it is still sent; when it is missing it is not worth a warning.
        if (!found && USM_IsStockPlayerTexture(materialName))
        {
            continue;
        }
        count++;
    }

    delete file;
    return count;
}

stock bool USM_ExtractVmtMaterialValue(const char[] line, const char[] key, char[] value, int maxlen)
{
    value[0] = '\0';

    // The whole key has to match: "$envmap" is also the start of "$envmapmask".
    int keyLength = strlen(key);
    int pos = 0;
    bool matched = false;
    while (!matched)
    {
        int found = StrContains(line[pos], key, false);
        if (found < 0)
        {
            return false;
        }

        pos += found;
        bool startsClean = pos == 0 || line[pos - 1] == '"' || line[pos - 1] == ' ' || line[pos - 1] == '\t' || line[pos - 1] == '{';
        pos += keyLength;
        matched = startsClean && (line[pos] == '"' || line[pos] == ' ' || line[pos] == '\t');
    }

    if (line[pos] == '"')
    {
        pos++;
    }
    while (line[pos] == ' ' || line[pos] == '\t')
    {
        pos++;
    }

    // A quoted path can contain spaces.
    bool quoted = line[pos] == '"';
    if (quoted)
    {
        pos++;
    }

    int written = 0;
    while (line[pos] != '\0' && line[pos] != '"' && line[pos] != '\r' && line[pos] != '\n' && (quoted || (line[pos] != ' ' && line[pos] != '\t')))
    {
        if (written < maxlen - 1)
        {
            value[written++] = line[pos];
        }
        pos++;
    }
    value[written] = '\0';

    if (value[0] == '\0')
    {
        return false;
    }

    ReplaceString(value, maxlen, "\\", "/");
    ReplaceString(value, maxlen, ".vtf", "", false);
    return true;
}

stock void USM_AddVmtTextureDownloads(const char[] materialPath, int depth = 0)
{
    File file = OpenFile(materialPath, "r", true);
    if (file == null)
    {
        return;
    }

    char line[512];
    char materialValue[PLATFORM_MAX_PATH];
    char texturePath[PLATFORM_MAX_PATH];

    while (!IsEndOfFile(file) && ReadFileLine(file, line, sizeof(line)))
    {
        TrimString(line);
        if (line[0] == '\0' || StrContains(line, "//") == 0)
        {
            continue;
        }

        // A "patch" material takes its textures from another .vmt.
        if (depth < 4 && USM_ExtractVmtMaterialValue(line, "include", materialValue, sizeof(materialValue)))
        {
            if (StrContains(materialValue, ".vmt", false) == -1)
            {
                StrCat(materialValue, sizeof(materialValue), ".vmt");
            }

            if (USM_ResolvePath(materialValue, sizeof(materialValue)) && USM_AddDownloadFile(materialValue, false))
            {
                USM_AddVmtTextureDownloads(materialValue, depth + 1);
            }
            continue;
        }

        for (int i = 0; i < sizeof(g_USM_MaterialKeys); i++)
        {
            if (!USM_ExtractVmtMaterialValue(line, g_USM_MaterialKeys[i], materialValue, sizeof(materialValue)))
            {
                continue;
            }

            if (StrContains(materialValue, "materials/", false) == 0)
            {
                Format(texturePath, sizeof(texturePath), "%s.vtf", materialValue);
            }
            else
            {
                Format(texturePath, sizeof(texturePath), "materials/%s.vtf", materialValue);
            }

            USM_AddDownloadFile(texturePath, false);
        }
    }

    delete file;
}

stock void USM_AddModelSidecarDownloads(const char[] modelPath)
{
    char internalName[PLATFORM_MAX_PATH];
    internalName[0] = '\0';

    File file = OpenFile(modelPath, "rb", true);
    if (file != null)
    {
        int ignored;
        ReadFileCell(file, ignored, 4);
        ReadFileCell(file, ignored, 4);
        FileSeek(file, 4, SEEK_CUR);
        USM_ReadFileStringUntilNull(file, internalName, sizeof(internalName));
        delete file;
    }

    char base[PLATFORM_MAX_PATH];
    strcopy(base, sizeof(base), modelPath);
    ReplaceString(base, sizeof(base), ".mdl", "");

    char internalBase[PLATFORM_MAX_PATH];
    internalBase[0] = '\0';
    if (internalName[0] != '\0')
    {
        Format(internalBase, sizeof(internalBase), "models/%s", internalName);
        ReplaceString(internalBase, sizeof(internalBase), "\\", "/");
        ReplaceString(internalBase, sizeof(internalBase), ".mdl", "");
    }

    char path[PLATFORM_MAX_PATH];
    for (int i = 0; i < sizeof(g_USM_ModelExts); i++)
    {
        Format(path, sizeof(path), "%s%s", base, g_USM_ModelExts[i]);
        if (USM_AddDownloadFile(path, false))
        {
            continue;
        }

        if (internalBase[0] != '\0')
        {
            Format(path, sizeof(path), "%s%s", internalBase, g_USM_ModelExts[i]);
            USM_AddDownloadFile(path, false);
        }
    }
}

stock void USM_AddModelDownloads(const char[] rawModelPath)
{
    if (rawModelPath[0] == '\0')
    {
        return;
    }

    char modelPath[PLATFORM_MAX_PATH];
    strcopy(modelPath, sizeof(modelPath), rawModelPath);
    if (!USM_ResolvePath(modelPath, sizeof(modelPath)))
    {
        USM_LogMissingAsset("model", modelPath);
        return;
    }

    USM_AddDownloadFile(modelPath, false);

    char materials[USM_MAX_MODEL_MATERIALS][PLATFORM_MAX_PATH];
    int count = USM_ParseModelMaterialFiles(modelPath, materials, sizeof(materials), sizeof(materials[]));
    for (int i = 0; i < count; i++)
    {
        USM_AddMaterialDownloads(materials[i]);
    }

    USM_AddModelSidecarDownloads(modelPath);
}

stock void USM_AddMaterialDownloads(const char[] rawMaterialPath)
{
    if (rawMaterialPath[0] == '\0')
    {
        return;
    }

    char materialPath[PLATFORM_MAX_PATH];
    strcopy(materialPath, sizeof(materialPath), rawMaterialPath);
    if (!USM_ResolvePath(materialPath, sizeof(materialPath)))
    {
        USM_LogMissingAsset("material", materialPath);
        return;
    }

    if (!USM_AddDownloadFile(materialPath, false))
    {
        return;
    }

    if (StrContains(materialPath, ".vmt", false) != -1)
    {
        USM_AddVmtTextureDownloads(materialPath);
    }
    else if (StrContains(materialPath, ".vtf", false) == -1)
    {
        char texture[PLATFORM_MAX_PATH];
        Format(texture, sizeof(texture), "%s.vtf", materialPath);
        USM_AddDownloadFile(texture, false);
    }
}
