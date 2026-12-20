#include "nms_paragon.h"

#include "client.h"
#include "aa_ability.h"
#include "zone.h"

extern Zone *zone;

void NmsParagonApplyBonuses(Client *c, StatBonuses *b)
{
	if (!c || !b || !zone) {
		return;
	}

	int reuse_cap_pct = 0;
	for (const auto &aa : c->GetAAs()) {
		const auto [ability, rank] = zone->GetAlternateAdvancementAbilityAndRank(aa.first, aa.second.first);
		if (!ability || !rank || !c->HasEnabledAA(ability->id)) {
			continue;
		}

		for (const auto &e : rank->effects) {
			switch (e.effect_id) {
				case NMS_SPA_HEROIC_STR: b->HeroicSTR += e.base_value; break;
				case NMS_SPA_HEROIC_STA: b->HeroicSTA += e.base_value; break;
				case NMS_SPA_HEROIC_AGI: b->HeroicAGI += e.base_value; break;
				case NMS_SPA_HEROIC_DEX: b->HeroicDEX += e.base_value; break;
				case NMS_SPA_HEROIC_INT: b->HeroicINT += e.base_value; break;
				case NMS_SPA_HEROIC_WIS: b->HeroicWIS += e.base_value; break;
				case NMS_SPA_REUSE_CAP_PCT: reuse_cap_pct += e.base_value; break;
				default: break;
			}
		}
	}
	c->SetParagonReuseCapPct(reuse_cap_pct);
}

// ---------------------------------------------------------------------------------------------------------------
// Paragon Echoes
// ---------------------------------------------------------------------------------------------------------------
#include "npc.h"
#include "entity.h"
#include "aa.h"
#include "zonedb.h"
#include "string_ids.h"
#ifdef LUA_EQEMU
#include "lua_parser.h"
#endif

extern EntityList entity_list;

static const char *NMS_ECHO_VAR = "paragon_echo";

int NmsParagonEchoSlots(Client *c, int class_id)
{
	if (!c || !zone) {
		return 0;
	}

	int best = 0;
	for (const auto &aa : c->GetAAs()) {
		const auto [ability, rank] = zone->GetAlternateAdvancementAbilityAndRank(aa.first, aa.second.first);
		if (!ability || !rank || !c->HasEnabledAA(ability->id)) {
			continue;
		}
		for (const auto &e : rank->effects) {
			if (e.effect_id != NMS_SPA_PARAGON_ECHO) {
				continue;
			}
			// class_id 0 = any line; a line only counts while the character has that class
			if ((class_id == 0 || e.limit_value == class_id) && c->HasClass(e.limit_value)) {
				best = std::max(best, e.base_value);
			}
		}
	}
	return best;
}

bool NmsIsParagonEcho(Mob *m)
{
	return m && m->IsNPC() && m->CastToNPC()->GetSwarmInfo() && m->EntityVariableExists(NMS_ECHO_VAR);
}

int NmsParagonEchoCount(Client *c, int class_id)
{
	if (!c) {
		return 0;
	}
	int n = 0;
	for (const auto &e : entity_list.GetNPCList()) {
		NPC *npc = e.second;
		if (!NmsIsParagonEcho(npc) || npc->GetSwarmInfo()->owner_id != c->GetID()) {
			continue;
		}
		if (class_id == 0 || Strings::ToInt(npc->GetEntityVariable(NMS_ECHO_VAR)) == class_id) {
			n++;
		}
	}
	return n;
}

int NmsParagonZoneEchoCount()
{
	int n = 0;
	for (const auto &e : entity_list.GetNPCList()) {
		if (NmsIsParagonEcho(e.second)) {
			n++;
		}
	}
	return n;
}

// The pet to copy for a line: the summoned (never charmed) pet that line's class made, else any summoned pet
static NPC *NmsEchoSourcePet(Client *c, int class_id)
{
	NPC *fallback = nullptr;
	for (Mob *p : c->GetAllPets()) {
		if (!p || !p->IsNPC() || p->IsCharmed() || NmsIsParagonEcho(p)) {
			continue;
		}
		NPC *n = p->CastToNPC();
		if (n->GetPetOriginClass() == class_id) {
			return n;
		}
		if (!fallback) {
			fallback = n;
		}
	}
	return fallback;
}

bool NmsParagonSpawnEcho(Client *c, int class_id, int race, int texture, float size_scale, const char *name, const char *message)
{
	if (!c || !zone || !name) {
		return false;
	}

	NPC *pet = NmsEchoSourcePet(c, class_id);
	if (!pet) {
		return false;
	}

	const NPCType *base = content_db.LoadNPCTypesData(pet->GetNPCTypeID());
	if (!base) {
		return false;
	}

	// Snapshot of the live pet's base stats (pet power already baked in); the pet bag copies below add the rest
	auto t = new NPCType;
	memcpy(t, base, sizeof(NPCType));
	strn0cpy(t->name, name, sizeof(t->name));
	t->lastname[0]       = '\0';
	t->level             = pet->GetLevel();
	t->max_hp            = static_cast<int64>(pet->GetNPCStat("max_hp"));
	t->current_hp        = t->max_hp;
	t->Mana              = static_cast<uint64>(pet->GetNPCStat("max_mana"));
	t->AC                = static_cast<uint32>(pet->GetNPCStat("ac"));
	t->ATK               = static_cast<uint32>(pet->GetNPCStat("atk"));
	t->accuracy_rating   = static_cast<int>(pet->GetNPCStat("accuracy"));
	t->avoidance_rating  = static_cast<int>(pet->GetNPCStat("avoidance"));
	t->min_dmg           = pet->GetMinDMG();
	t->max_dmg           = pet->GetMaxDMG();
	t->attack_delay      = pet->GetAttackDelay();
	t->attack_count      = static_cast<int16>(pet->GetNPCStat("attack_count"));
	t->STR               = static_cast<uint32>(pet->GetNPCStat("str"));
	t->STA               = static_cast<uint32>(pet->GetNPCStat("sta"));
	t->AGI               = static_cast<uint32>(pet->GetNPCStat("agi"));
	t->DEX               = static_cast<uint32>(pet->GetNPCStat("dex"));
	t->INT               = static_cast<uint32>(pet->GetNPCStat("int"));
	t->WIS               = static_cast<uint32>(pet->GetNPCStat("wis"));
	t->CHA               = static_cast<uint32>(pet->GetNPCStat("cha"));
	t->MR                = static_cast<int32>(pet->GetNPCStat("mr"));
	t->FR                = static_cast<int32>(pet->GetNPCStat("fr"));
	t->CR                = static_cast<int32>(pet->GetNPCStat("cr"));
	t->DR                = static_cast<int32>(pet->GetNPCStat("dr"));
	t->PR                = static_cast<int32>(pet->GetNPCStat("pr"));
	t->Corrup            = static_cast<int32>(pet->GetNPCStat("cor"));
	t->PhR               = static_cast<int32>(pet->GetNPCStat("phr"));
	t->runspeed          = pet->GetNPCStat("runspeed");
	t->npc_spells_id     = pet->GetNPCSpellsID();
	t->size              = pet->GetBaseSize() * (size_scale > 0.0f ? size_scale : 1.0f);
	t->loottable_id      = 0;
	t->merchanttype      = 0;
	if (race > 0) {
		t->race   = race;
		t->gender = 2;
	}
	if (texture >= 0) {
		t->texture     = texture;
		t->helmtexture = texture;
	}

	auto offset = glm::vec4(zone->random.Real(-8.0, 8.0), zone->random.Real(-8.0, 8.0), 0.0f, 0.0f);
	auto echo   = new NPC(t, nullptr, pet->GetPosition() + offset, GravityBehavior::Water);

	// Swarm pet with no timed expiry: the swarm timer is never started, so DepopSwarmPets never fires.
	// It goes on owner death (Client::Death), zone-out/camp (owner destructor -> DestroyTempPets) or Dismiss Echoes.
	auto si = new SwarmPet;
	echo->SetSwarmInfo(si);
	si->duration = new Timer(0x7FFFFFFF);
	si->owner_id = c->GetID();
	si->target   = 0;
	echo->SetFollowID(c->GetID());
	echo->SetEntityVariable(NMS_ECHO_VAR, std::to_string(class_id));
	echo->GiveNPCTypeData(t);

	entity_list.AddNPC(echo, true, true);
	echo->ConfigureInitialCommands();
	echo->SetTaunting(false);

	// Special abilities as the pet has them now (flurry, rampage, immunities...)
	for (int a = 0; a < SpecialAbility::Max; a++) {
		const int lvl = pet->GetSpecialAbility(a);
		echo->SetSpecialAbility(a, lvl);
		if (lvl) {
			for (int p = 0; p < SpecialAbility::MaxParameters; p++) {
				echo->SetSpecialAbilityParam(a, p, pet->GetSpecialAbilityParam(a, p));
			}
		}
	}

	// Gear: copies of the line class's pet bag (none if missing/empty). No corpse for swarm pets, so nothing drops.
	if (auto bag = c->GetActivePetBag(class_id)) {
		const int16 bag_slot = c->GetActivePetBagSlot(class_id);
		const int   top      = EQ::InventoryProfile::CalcSlotId(bag_slot, 0);
		const int   bot      = EQ::InventoryProfile::CalcSlotId(bag_slot, bag->GetItem()->BagSlots);
		for (int s = top; s < bot; s++) {
			if (auto inst = c->GetInv().GetItem(s)) {
				echo->AddPetBagItem(inst);
			}
		}
		echo->SendWearChange(EQ::textures::weaponPrimary);
		echo->SendWearChange(EQ::textures::weaponSecondary);
	}

	echo->CalcBonuses();
	echo->SetAttackTimer();
	echo->SetHP(echo->GetMaxHP());
	echo->SetMana(echo->GetMaxMana());

	// Join the current fight like a swarm pet: the pet's (or owner's) target
	Mob *target = pet->GetTarget() ? pet->GetTarget() : c->GetTarget();
	if (target && target->IsNPC() && !target->IsPet() && c->IsAttackAllowed(target)) {
		echo->AddToHateList(target, 1, 0);
	}

	if (message && *message) {
		c->Message(Chat::Spells, message);
	}
	return true;
}

void NmsParagonDismissEchoes(Client *c)
{
	if (!c) {
		return;
	}
	for (const auto &e : entity_list.GetNPCList()) {
		NPC *npc = e.second;
		if (NmsIsParagonEcho(npc) && npc->GetSwarmInfo()->owner_id == c->GetID()) {
			npc->Depop();
		}
	}
}

// Trio swap: echoes of a line whose class the character no longer has go away (class_bits = the new trio).
void NmsParagonDismissEchoesNotIn(Client *c, unsigned int class_bits)
{
	if (!c) {
		return;
	}
	for (const auto &e : entity_list.GetNPCList()) {
		NPC *npc = e.second;
		if (!NmsIsParagonEcho(npc) || npc->GetSwarmInfo()->owner_id != c->GetID()) {
			continue;
		}
		const int class_id = Strings::ToInt(npc->GetEntityVariable(NMS_ECHO_VAR));
		if (class_id > 0 && !(class_bits & (1u << (class_id - 1)))) {
			npc->Depop();
		}
	}
}

void NmsParagonEchoOnKill(Client *c, Mob *killer, NPC *victim)
{
	if (!c || !killer || !victim || victim->GetSwarmInfo() || victim->IsPet()) {
		return;
	}

	// Only the killing blow: the character, its own pet, or one of its echoes
	const bool by_self = killer == c;
	const bool by_pet  = killer->IsPet() && killer->GetOwner() == c;
	const bool by_echo = NmsIsParagonEcho(killer) && killer->CastToNPC()->GetSwarmInfo()->owner_id == c->GetID();
	if (!by_self && !by_pet && !by_echo) {
		return;
	}

	// Experience kills only (grey never rolls)
	if (Mob::GetLevelCon(c->GetLevel(), victim->GetLevel()) == ConsiderColor::Gray) {
		return;
	}

	if (NmsParagonEchoSlots(c, 0) <= 0) {
		return; // no echo line: skip the Lua call entirely
	}

#ifdef LUA_EQEMU
	LuaParser::Instance()->NmsCallModule("paragon_echoes", "on_kill", c, killer, victim);
#endif
}
