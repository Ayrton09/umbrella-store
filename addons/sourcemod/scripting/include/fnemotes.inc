#if defined _fnemotes_included_
 #endinput
#endif
#define _fnemotes_included_

/**
 * Checks if a client is dancing.
 *
 * @param client    Client index.
 * @return          True if the client is dancing, false otherwise.
 * @error           Invalid client index.
 */
native bool fnemotes_IsClientEmoting(int client);

/**
 * Called before a client starts dancing, also when an admin makes him dance.
 *
 * @param client    Client index.
 * @return          Plugin_Continue to allow the dance, anything else to block it.
 */
forward Action fnemotes_OnEmote_Pre(int client);

/**
 * Called when a client starts dancing.
 *
 * @param client    Client index.
 */
forward void fnemotes_OnEmote(int client);

/**
 * Called when a client stops dancing, once for every fnemotes_OnEmote. It is also called when the client changes to
 * another dance and when he disconnects.
 *
 * @param client    Client index.
 */
forward void fnemotes_OnEmoteEnd(int client);

public SharedPlugin __pl_fnemotes =
{
	name = "fnemotes",
	file = "umbrella_emotes.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_fnemotes_SetNTVOptional()
{
	MarkNativeAsOptional("fnemotes_IsClientEmoting");
}
#endif
