#if defined _umbrella_store_downloads_included
 #endinput
#endif
#define _umbrella_store_downloads_included

// Download and precache helpers shared by store_core and the store modules.
// No dependency on umbrella_store.inc, so the core can include it too.

#include <sourcemod>
#include <sdktools>

#define USM_MAX_MODEL_MATERIALS 64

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
    "$detail"
};

stock bool USM_AddDownloadFile(const char[] path, bool logMissing = true)
{
    if (path[0] == '\0')
    {
        return false;
    }

    if (!FileExists(path, true))
    {
        if (logMissing)
        {
            LogError("[Umbrella Store] Missing download asset: %s", path);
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

    int dirStringOffset;
    char materialDir[PLATFORM_MAX_PATH];
    materialDir[0] = '\0';

    FileSeek(file, textureDirOffset, SEEK_SET);
    ReadFileCell(file, dirStringOffset, 4);
    if (dirStringOffset > 0)
    {
        FileSeek(file, dirStringOffset, SEEK_SET);
        USM_ReadFileStringUntilNull(file, materialDir, sizeof(materialDir));
    }

    ReplaceString(materialDir, sizeof(materialDir), "\\", "/");

    // The stored directory does not always carry a trailing separator, and the
    // paths below concatenate it directly with the material name.
    int dirLength = strlen(materialDir);
    if (dirLength > 0 && materialDir[dirLength - 1] != '/' && dirLength + 1 < sizeof(materialDir))
    {
        materialDir[dirLength] = '/';
        materialDir[dirLength + 1] = '\0';
    }

    int count = 0;
    char materialName[PLATFORM_MAX_PATH];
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
        Format(materials[count], maxlen, "materials/%s%s.vmt", materialDir, materialName);
        count++;
    }

    delete file;
    return count;
}

stock bool USM_ExtractVmtMaterialValue(const char[] line, const char[] key, char[] value, int maxlen)
{
    value[0] = '\0';

    int pos = StrContains(line, key, false);
    if (pos < 0)
    {
        return false;
    }

    pos += strlen(key);
    while (line[pos] == ' ' || line[pos] == '\t' || line[pos] == '"')
    {
        pos++;
    }

    int written = 0;
    while (line[pos] != '\0' && line[pos] != '"' && line[pos] != '\r' && line[pos] != '\n' && line[pos] != ' ' && line[pos] != '\t')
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

stock void USM_AddVmtTextureDownloads(const char[] materialPath)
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

stock void USM_AddModelDownloads(const char[] modelPath)
{
    if (modelPath[0] == '\0')
    {
        return;
    }

    if (!FileExists(modelPath, true))
    {
        LogError("[Umbrella Store] Missing model asset: %s", modelPath);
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

stock void USM_AddMaterialDownloads(const char[] materialPath)
{
    if (materialPath[0] == '\0')
    {
        return;
    }

    if (!FileExists(materialPath, true))
    {
        LogError("[Umbrella Store] Missing material asset: %s", materialPath);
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
