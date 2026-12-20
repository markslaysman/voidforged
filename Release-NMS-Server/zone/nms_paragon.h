#ifndef NMS_PARAGON_H
#define NMS_PARAGON_H

class Client;
struct StatBonuses;

// AA effect IDs only this server knows: heroic stats from AAs (the Paragon line). The client has no
// spell effect for heroic stats, so these are applied server side and counted like item heroics,
// which is what every heroic stat formula reads. An AA rank's value is the total at that rank.
static constexpr int NMS_SPA_HEROIC_STR = 9001;
static constexpr int NMS_SPA_HEROIC_STA = 9002;
static constexpr int NMS_SPA_HEROIC_AGI = 9003;
static constexpr int NMS_SPA_HEROIC_DEX = 9004;
static constexpr int NMS_SPA_HEROIC_INT = 9005;
static constexpr int NMS_SPA_HEROIC_WIS = 9006;
// Paragon of Alacrity: lowers the discipline/AA cooldown cap by this % (Client::GetAbilityReuseCap)
static constexpr int NMS_SPA_REUSE_CAP_PCT = 9007;
// Paragon Echoes: base1 = echo slots at this rank, base2 = the class whose line it is (BST/NEC/MAG/ENC)
static constexpr int NMS_SPA_PARAGON_ECHO = 9008;
// Dismiss Echoes: an activated AA with this marker despawns all of the character's echoes (no spell cast)
static constexpr int NMS_SPA_PARAGON_DISMISS = 9009;

inline bool NmsIsParagonSpa(int effect_id)
{
	return effect_id >= NMS_SPA_HEROIC_STR && effect_id <= NMS_SPA_PARAGON_DISMISS;
}

// Adds the heroic stats of the character's AAs to its item bonuses (before CalcHeroicBonuses)
void NmsParagonApplyBonuses(Client *c, StatBonuses *b);

// ---- Paragon Echoes (design doc 2026-12-17) ----
// Echoes are swarm pets (the same mechanism as the SK/Necro on-kill swarm AAs) with no timed expiry, tagged with
// the entity variable "paragon_echo" = line class id. Rolls, models and caps live in lua_modules/paragon_echoes.lua.
class Mob;
class NPC;
int  NmsParagonEchoSlots(Client *c, int class_id);         // echo slots the character's AA rank gives that line
int  NmsParagonEchoCount(Client *c, int class_id);         // active echoes; class_id 0 = all lines
int  NmsParagonZoneEchoCount();                            // active echoes in the zone, all owners
bool NmsIsParagonEcho(Mob *m);
// Copies the line's source pet (summoned, not charmed) and spawns one echo. size_scale multiplies the pet's size.
bool NmsParagonSpawnEcho(Client *c, int class_id, int race, int texture, float size_scale, const char *name, const char *message);
void NmsParagonDismissEchoes(Client *c);
void NmsParagonDismissEchoesNotIn(Client *c, unsigned int class_bits); // trio swap: drop echoes of removed classes
// NPC::Death hook: the killing blow came from this client, its pet or its echo and the kill gave it experience
void NmsParagonEchoOnKill(Client *c, Mob *killer, NPC *victim);

#endif
