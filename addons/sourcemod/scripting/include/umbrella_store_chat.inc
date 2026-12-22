#if defined _umbrella_store_chat_included
    #endinput
#endif
#define _umbrella_store_chat_included

/**
 * Cleans text typed by a player (or a player name) before a plugin repeats it
 * in chat. The game's own chat cuts the text at the first CR, LF or ESC but
 * passes every other byte, and a plugin that reads the text with
 * GetCmdArgString and prints it itself skips even that. Without cleaning, one
 * message can split the chat line, inject colour bytes (\x01-\x08, \x07RRGGBB)
 * or flip the direction of the text that follows.
 *
 * In place:
 *  - cuts at the first \r, \n or ESC (0x1B), like the game;
 *  - drops the other bytes 0x00-0x1F and DEL (0x7F);
 *  - drops C1 controls (U+0080-U+009F) and bidi controls
 *    (U+202A-U+202E, U+2066-U+2069);
 *  - drops invalid or cut UTF-8 sequences.
 *
 * Colour tags such as {green} are left alone: callers that must not let a
 * player use them replace { and } themselves.
 *
 * @param buffer    Text to clean, modified in place.
 * @param maxlen    Size of the buffer.
 */
stock void USM_SanitizeChatText(char[] buffer, int maxlen)
{
    int len = 0;
    while (len < maxlen && buffer[len] != '\0')
    {
        len++;
    }

    int out = 0;
    int i = 0;
    while (i < len)
    {
        int c = buffer[i] & 0xFF;

        if (c == '\r' || c == '\n' || c == 0x1B)
        {
            break;
        }

        if (c < 0x20 || c == 0x7F)
        {
            i++;
            continue;
        }

        if (c < 0x80)
        {
            buffer[out++] = buffer[i++];
            continue;
        }

        int seqLen = USM_Utf8SequenceLength(buffer, i, len);
        if (seqLen == 0)
        {
            // Stray continuation byte, bad lead byte or a sequence cut short.
            i++;
            continue;
        }

        if (!USM_IsHiddenCodepoint(buffer, i, seqLen))
        {
            for (int k = 0; k < seqLen; k++)
            {
                buffer[out++] = buffer[i + k];
            }
        }

        i += seqLen;
    }

    if (out < maxlen)
    {
        buffer[out] = '\0';
    }
}

/**
 * Length of the valid UTF-8 sequence that starts at pos, or 0 when it is not
 * a valid sequence (overlong forms and surrogates count as invalid).
 */
stock int USM_Utf8SequenceLength(const char[] buffer, int pos, int len)
{
    int c = buffer[pos] & 0xFF;
    int seqLen;
    int minSecond = 0x80, maxSecond = 0xBF;

    if (c >= 0xC2 && c <= 0xDF)
    {
        seqLen = 2;
    }
    else if (c >= 0xE0 && c <= 0xEF)
    {
        seqLen = 3;
        if (c == 0xE0)
        {
            minSecond = 0xA0;
        }
        else if (c == 0xED)
        {
            maxSecond = 0x9F;
        }
    }
    else if (c >= 0xF0 && c <= 0xF4)
    {
        seqLen = 4;
        if (c == 0xF0)
        {
            minSecond = 0x90;
        }
        else if (c == 0xF4)
        {
            maxSecond = 0x8F;
        }
    }
    else
    {
        return 0;
    }

    if (pos + seqLen > len)
    {
        return 0;
    }

    int second = buffer[pos + 1] & 0xFF;
    if (second < minSecond || second > maxSecond)
    {
        return 0;
    }

    for (int k = 2; k < seqLen; k++)
    {
        int b = buffer[pos + k] & 0xFF;
        if (b < 0x80 || b > 0xBF)
        {
            return 0;
        }
    }

    return seqLen;
}

/**
 * True for the multi-byte codepoints that only steer how text is drawn:
 * C1 controls (U+0080-U+009F) and bidi embeddings, overrides and isolates
 * (U+202A-U+202E, U+2066-U+2069).
 */
stock bool USM_IsHiddenCodepoint(const char[] buffer, int pos, int seqLen)
{
    int b0 = buffer[pos] & 0xFF;
    int b1 = buffer[pos + 1] & 0xFF;

    if (seqLen == 2)
    {
        return b0 == 0xC2 && b1 <= 0x9F;
    }

    if (seqLen == 3 && b0 == 0xE2)
    {
        int b2 = buffer[pos + 2] & 0xFF;
        if (b1 == 0x80 && b2 >= 0xAA && b2 <= 0xAE)
        {
            return true;
        }
        if (b1 == 0x81 && b2 >= 0xA6 && b2 <= 0xA9)
        {
            return true;
        }
    }

    return false;
}

/**
 * Player text or names that end up in a chat line whose {colour} tags are
 * parsed afterwards: cleaned, and without { } so a player cannot write tags.
 */
stock void USM_SanitizeChatRender(char[] buffer, int maxlen)
{
    USM_SanitizeChatText(buffer, maxlen);
    ReplaceString(buffer, maxlen, "{", "(");
    ReplaceString(buffer, maxlen, "}", ")");
}

/**
 * Player name that is safe to print in chat. "?" when there is no such client
 * or nothing is left of the name.
 */
stock void USM_GetSafeChatName(int client, char[] buffer, int maxlen)
{
    buffer[0] = '\0';
    if (client >= 1 && client <= MaxClients && IsClientConnected(client))
    {
        GetClientName(client, buffer, maxlen);
        USM_SanitizeChatRender(buffer, maxlen);
    }

    if (buffer[0] == '\0')
    {
        strcopy(buffer, maxlen, "?");
    }
}
