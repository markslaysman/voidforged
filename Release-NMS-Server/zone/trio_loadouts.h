#ifndef ZONE_TRIO_LOADOUTS_H
#define ZONE_TRIO_LOADOUTS_H

// Trio Loadouts (2026-12-16, spec v2.1 "prestige"): swap all three classes at once at Vision of Ayonae.
// AAs stay owned per class (rows of absent classes stay in the DB and come back with the class), spells stay in
// the book, skills keep their values. Gear is NOT handled here: the client add-on Suitcase re-gears after the
// fixed line "Trio swap complete: <CLS>/<CLS>/<CLS>".

#include "../common/types.h"
#include <string>
#include <vector>

class Client;
class Seperator;

// Everything the swap precheck looks at, gathered from the live client (or injected by the self test)
struct TrioFacts {
	bool   connected        = true;
	bool   linkdead         = false;
	bool   zoning           = false;
	bool   dead             = false;
	bool   engaged          = false; // own hate list
	bool   aggro            = false; // on an NPC's hate list
	bool   auto_attack      = false;
	bool   casting          = false;
	bool   feigned          = false;
	bool   stunned          = false;
	bool   mezzed           = false;
	bool   charmed          = false;
	bool   trading          = false; // trade window or items in the trade slots
	bool   merchant         = false;
	bool   bank             = false; // vault bank
	bool   tradeskill       = false;
	bool   trader           = false; // Bazaar trader / buyer mode
	bool   cursor           = false; // cursor queue not empty
	uint32 instance_id      = 0;
	bool   last_stand       = false; // ls_active_<char id> (Last Stand / Hold the Line)
	bool   swap_running     = false; // lock held or a swap within the last few seconds
};

TrioFacts   TrioGatherFacts(Client *c);
// "" when bits is a valid new trio and the facts allow a swap; otherwise the reason shown to the player
std::string TrioRefusal(const TrioFacts &f, uint32 new_bits, uint32 current_bits);
std::string TrioClassString(uint32 bits);          // "WAR/CLR/RNG" (class-id order)
uint32      TrioParseClasses(const std::string &s); // "13" or "WAR/PAL/RNG" -> bits (0 = invalid)
int         TrioCountClasses(uint32 bits);
// Worn items (as item links) the current classes / race / deity / level can't use
std::vector<std::string> TrioUnusableWorn(Client *c);
// The swap itself. allow_zone=false skips the zone-in-place step (self test).
// Saves the departing trio's spell gems (TrioSaveGems) and restores the target trio's saved gems (TrioRestoreGems).
bool        TrioSwap(Client *c, uint32 new_bits, bool allow_zone);

// Per-trio spell gems, kept server side (stock Hailstone /memspell only checks the base class).
// Character bucket "trio_gems_<class bits>" = SPELL_GEM_COUNT comma separated spell ids, 0 = empty gem.
std::string TrioGemsKey(uint32 bits);
void        TrioSaveGems(Client *c, uint32 bits);
// No saved record: returns false and changes nothing. Otherwise every gem is set to its saved spell when that spell
// is in the spellbook and castable by the current classes at the current level; every other gem is left empty.
// memorized / skipped count the saved spells that were (re)memorized or not usable.
bool        TrioRestoreGems(Client *c, uint32 bits, int *memorized = nullptr, int *skipped = nullptr);

void command_trio(Client *c, const Seperator *sep);

#endif
