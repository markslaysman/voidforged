#include "trio_loadouts.h"

#include "../common/classes.h"
#include "../common/data_bucket.h"
#include "../common/deity.h"
#include "../common/say_link.h"
#include "../common/eqemu_logsys.h"
#include "../common/json/json.hpp"
#include "../common/repositories/character_alternate_abilities_repository.h"
#include "../common/rulesys.h"
#include "../common/seperator.h"
#include "../common/skills.h"
#include "../common/spdat.h"
#include "../common/strings.h"
#include "aa.h"
#include "client.h"
#include "entity.h"
#include "npc.h"
#include "object.h"
#include "zone.h"
#include "zonedb.h"
#include "nms_weapon_procs.h"

#include <fmt/format.h>
#include <map>
#include <set>
#include <ctime>
#include <functional>

extern Zone        *zone;
extern EntityList   entity_list;
extern ZoneDatabase database;

using json = nlohmann::json;

namespace {
	// Swap lock (held for the whole synchronous swap) and a short repeat guard against saylink double clicks
	std::set<uint32>         swap_lock;
	std::map<uint32, time_t> last_swap;
	constexpr int            kRepeatGuardSeconds = 3;

	struct LockGuard {
		uint32 id;
		explicit LockGuard(uint32 i) : id(i) { swap_lock.insert(id); }
		~LockGuard() { swap_lock.erase(id); }
	};

	bool CastableBy(uint32 bits, uint32 spell_id)
	{
		if (!IsValidSpell(spell_id)) {
			return false;
		}
		for (int c = Class::Warrior; c <= Class::Berserker; ++c) {
			if ((bits & GetPlayerClassBit(c)) && spells[spell_id].classes[c - 1] < 255) {
				return true;
			}
		}
		return false;
	}
}

int TrioCountClasses(uint32 bits)
{
	int n = 0;
	for (int i = 0; i < 32; ++i) {
		n += (bits >> i) & 1;
	}
	return n;
}

std::string TrioClassString(uint32 bits)
{
	std::vector<std::string> parts;
	for (int c = Class::Warrior; c <= Class::Berserker; ++c) {
		if (bits & GetPlayerClassBit(c)) {
			parts.push_back(GetPlayerClassAbbreviation(c));
		}
	}
	return Strings::Implode("/", parts);
}

uint32 TrioParseClasses(const std::string &in)
{
	if (in.empty()) {
		return 0;
	}
	if (Strings::IsNumber(in)) {
		return Strings::ToUnsignedInt(in);
	}
	uint32 bits = 0;
	for (auto part : Strings::Split(Strings::ToUpper(in), "/")) {
		part = Strings::Trim(part);
		bool found = false;
		for (int c = Class::Warrior; c <= Class::Berserker; ++c) {
			if (GetPlayerClassAbbreviation(c) == part) {
				bits |= GetPlayerClassBit(c);
				found = true;
			}
		}
		if (!found) {
			return 0;
		}
	}
	return bits;
}

TrioFacts TrioGatherFacts(Client *c)
{
	TrioFacts f;
	f.connected   = c->Connected() && c->ClientDataLoaded();
	f.linkdead    = c->IsLD();
	f.zoning      = c->IsZoning();
	f.dead        = c->IsDead() || c->GetHP() <= 0;
	f.engaged     = c->IsEngaged();
	f.aggro       = c->GetAggroCount() > 0;
	f.auto_attack = c->AutoAttackEnabled();
	f.casting     = c->IsCasting();
	f.feigned     = c->GetFeigned();
	f.stunned     = c->IsStunned();
	f.mezzed      = c->IsMezzed();
	f.charmed     = c->IsCharmed();
	f.trading     = c->trade && c->trade->state != TradeNone;
	for (int16 s = EQ::invslot::TRADE_BEGIN; s <= EQ::invslot::TRADE_END && !f.trading; ++s) {
		if (c->GetInv().GetItem(s)) {
			f.trading = true;
		}
	}
	f.merchant    = c->GetMerchantSessionEntityID() != 0 || c->GetNmsVaultMerchant();
	f.bank        = c->GetNmsVaultBank();
	f.tradeskill  = c->GetTradeskillObject() != nullptr;
	f.trader      = c->IsTrader() || c->IsBuyer();
	f.cursor      = !c->GetInv().CursorEmpty() || c->GetInv().GetItem(EQ::invslot::slotCursor) != nullptr;
	f.instance_id = zone ? zone->GetInstanceID() : 0;
	f.last_stand  = !DataBucket::GetData(fmt::format("ls_active_{}", c->CharacterID())).empty();
	auto it = last_swap.find(c->CharacterID());
	f.swap_running = swap_lock.count(c->CharacterID()) ||
		(it != last_swap.end() && time(nullptr) - it->second < kRepeatGuardSeconds);
	return f;
}

std::string TrioRefusal(const TrioFacts &f, uint32 new_bits, uint32 current_bits)
{
	if (!RuleB(Custom, MulticlassingEnabled)) {
		return "multiclassing is not enabled on this server";
	}
	if (new_bits == 0 || (new_bits & ~0xFFFFu) || TrioCountClasses(new_bits) != 3) {
		return "a trio must be exactly three different classes";
	}
	if (new_bits == current_bits) {
		return fmt::format("you are already {}", TrioClassString(new_bits));
	}
	if (f.swap_running)             { return "a trio swap is already running; try again in a few seconds"; }
	if (!f.connected || f.linkdead) { return "you are not fully connected"; }
	if (f.zoning)                   { return "you are zoning"; }
	if (f.dead)                     { return "you are dead"; }
	if (f.engaged || f.aggro || f.auto_attack) { return "you are in combat (on a hate list or auto attack is on)"; }
	if (f.casting)                  { return "you are casting"; }
	if (f.feigned)                  { return "you are feigning death"; }
	if (f.stunned)                  { return "you are stunned"; }
	if (f.mezzed)                   { return "you are mesmerized"; }
	if (f.charmed)                  { return "you are charmed"; }
	if (f.trading)                  { return "you are trading"; }
	if (f.merchant)                 { return "a merchant window is open"; }
	if (f.bank)                     { return "your bank is open"; }
	if (f.tradeskill)               { return "a tradeskill container is open"; }
	if (f.trader)                   { return "you are in Bazaar trader or buyer mode"; }
	if (f.cursor)                   { return "your cursor is not empty"; }
	if (f.instance_id != 0)         { return "you are in an instance (rift, Last Stand, Hold the Line, raid instance)"; }
	if (f.last_stand)               { return "you are part of a running Last Stand / Hold the Line"; }
	return "";
}

std::vector<std::string> TrioUnusableWorn(Client *c)
{
	std::vector<std::string> out;
	const uint32 bits = c->GetClassesBits();
	for (int16 s = EQ::invslot::EQUIPMENT_BEGIN; s <= EQ::invslot::EQUIPMENT_END; ++s) {
		const auto *inst = c->GetInv().GetItem(s);
		if (!inst || !inst->GetItem()) {
			continue;
		}
		const auto *item = inst->GetItem();
		const bool usable =
			inst->IsEquipable(c->GetBaseRace(), bits) &&
			(!item->Deity || (Deity::GetBitmask(c->GetDeity()) & item->Deity)) &&
			c->GetLevel() >= inst->GetItemRequiredLevel(true);
		if (!usable) {
			EQ::SayLinkEngine linker;
			linker.SetLinkType(EQ::saylink::SayLinkItemInst);
			linker.SetItemInst(inst);
			out.push_back(linker.GenerateLink());
		}
	}
	return out;
}

std::string TrioGemsKey(uint32 bits)
{
	return fmt::format("trio_gems_{}", bits);
}

void TrioSaveGems(Client *c, uint32 bits)
{
	if (!c || !bits) {
		return;
	}
	std::vector<std::string> ids;
	for (int gem = 0; gem < EQ::spells::SPELL_GEM_COUNT; ++gem) {
		const uint32 spell_id = c->GetPP().mem_spells[gem];
		ids.push_back(std::to_string(IsValidSpell(spell_id) ? spell_id : 0));
	}
	c->SetBucket(TrioGemsKey(bits), Strings::Implode(",", ids));
}

bool TrioRestoreGems(Client *c, uint32 bits, int *memorized, int *skipped)
{
	int n_mem = 0, n_skip = 0;
	if (memorized) { *memorized = 0; }
	if (skipped) { *skipped = 0; }
	if (!c || !bits) {
		return false;
	}
	const std::string raw = c->GetBucket(TrioGemsKey(bits));
	if (raw.empty()) {
		return false; // first time in this trio: keep what the class change left (uncastable gems already forgotten)
	}
	const auto parts = Strings::Split(raw, ',');
	for (int gem = 0; gem < EQ::spells::SPELL_GEM_COUNT; ++gem) {
		const uint32 want = gem < (int) parts.size() ? Strings::ToUnsignedInt(parts[gem]) : 0;
		const bool usable = want > 0 && want <= 0xFFFF && IsValidSpell(want) && c->HasSpellScribed(want) &&
			c->GetSpellLevelForCaster(want) <= c->GetLevel();
		if (usable) {
			if (c->GetPP().mem_spells[gem] != want) {
				c->MemSpell(static_cast<uint16>(want), gem, true);
			}
			++n_mem;
			continue;
		}
		if (want > 0) {
			++n_skip;
		}
		if (IsValidSpell(c->GetPP().mem_spells[gem])) {
			c->UnmemSpell(gem, true);
		}
	}
	if (memorized) { *memorized = n_mem; }
	if (skipped) { *skipped = n_skip; }
	return true;
}

bool TrioSwap(Client *c, uint32 new_bits, bool allow_zone)
{
	if (!c) {
		return false;
	}
	const uint32 old_bits = c->GetClassesBits();
	const std::string why = TrioRefusal(TrioGatherFacts(c), new_bits, old_bits);
	if (!why.empty()) {
		c->Message(Chat::Red, fmt::format("[Trio] You can't swap to {} right now: {}.", TrioClassString(new_bits), why).c_str());
		return false;
	}

	{
		LockGuard lock(c->CharacterID());
		TrioSaveGems(c, old_bits);
		c->ApplyClassesChange(new_bits, false);
		TrioRestoreGems(c, new_bits);
		last_swap[c->CharacterID()] = time(nullptr);
	}

	// The one fixed, parseable line (client add-ons run /suitcase "<CLS>/<CLS>/<CLS>" on it)
	c->Message(Chat::Yellow, fmt::format("Trio swap complete: {}", TrioClassString(new_bits)).c_str());

	// Gear stays worn (Suitcase re-gears). One yellow line lists worn pieces the new trio can't use (class bits,
	// race, deity, required level); AddItemBonuses gives them no stats until they are swapped out.
	const auto unusable = TrioUnusableWorn(c);
	if (!unusable.empty()) {
		c->Message(Chat::Yellow, fmt::format("Not usable by this trio (still worn, no stats): {}", Strings::Implode(", ", unusable)).c_str());
	}

	LogInfo("Trio swap [{}] [{}] -> [{}] zone_in_place [{}]", c->GetCleanName(), TrioClassString(old_bits), TrioClassString(new_bits),
		allow_zone && RuleB(Custom, TrioSwapZoneInPlace));

	if (allow_zone && RuleB(Custom, TrioSwapZoneInPlace) && zone) {
		c->MovePC(zone->GetZoneID(), zone->GetInstanceID(), c->GetX(), c->GetY(), c->GetZ(), c->GetHeading(), 0, ZoneSolicited);
	}
	return true;
}

bool Client::SetClassesBitmask(uint32 new_bits)
{
	return TrioSwap(this, new_bits, true);
}

// ------------------------------------------------------------------------------------------------ test support

namespace {
	struct Fingerprint {
		uint32                       classes  = 0;
		uint32                       aapoints = 0;
		std::map<uint32, uint32>     aa;        // ability id -> rank (in memory)
		int                          db_rows  = 0;
		int64                        db_sum   = 0;
		std::map<int, uint32>        book, gems, discs, skills;
		int                          timers   = 0;
		int                          timer_max = 0;
		std::map<int, uint32>        cooldowns; // AA timer id -> remaining seconds
		std::map<int, std::string>   worn;
		int                          cursor   = 0;
	};

	Fingerprint TakeFingerprint(Client *c)
	{
		Fingerprint f;
		auto &pp   = c->GetPP();
		f.classes  = c->GetClassesBits();
		f.aapoints = pp.aapoints;
		for (const auto &kv : c->GetAAs()) {
			if (kv.second.first > 0) {
				f.aa[kv.first] = kv.second.first;
			}
		}
		auto r = database.QueryDatabase(fmt::format(
			"SELECT COUNT(*), COALESCE(SUM(aa_value),0) FROM character_alternate_abilities WHERE id = {}", c->CharacterID()));
		for (auto row : r) {
			f.db_rows = Strings::ToInt(row[0]);
			f.db_sum  = Strings::ToBigInt(row[1]);
		}
		for (int i = 0; i < EQ::spells::SPELLBOOK_SIZE; ++i) {
			if (IsValidSpell(pp.spell_book[i])) { f.book[i] = pp.spell_book[i]; }
		}
		for (int i = 0; i < EQ::spells::SPELL_GEM_COUNT; ++i) {
			if (IsValidSpell(pp.mem_spells[i])) { f.gems[i] = pp.mem_spells[i]; }
		}
		for (int i = 0; i < MAX_PP_DISCIPLINES; ++i) {
			if (IsValidSpell(pp.disciplines.values[i])) { f.discs[i] = pp.disciplines.values[i]; }
		}
		for (int i = 0; i <= EQ::skills::HIGHEST_SKILL; ++i) {
			if (pp.skills[i]) { f.skills[i] = pp.skills[i]; }
		}
		auto t = database.QueryDatabase(fmt::format(
			"SELECT COUNT(*), COALESCE(MAX(timer_id),0) FROM character_dynamic_aa_timers WHERE character_id = {}", c->CharacterID()));
		for (auto row : t) {
			f.timers    = Strings::ToInt(row[0]);
			f.timer_max = Strings::ToInt(row[1]);
		}
		std::vector<std::pair<pTimerType, PersistentTimer *>> pts;
		c->GetPTimers().ToVector(pts);
		for (auto &p : pts) {
			if (p.first >= pTimerAAStart && p.first <= pTimerAAEnd && p.second && p.second->GetRemainingTime() > 0) {
				f.cooldowns[p.first - pTimerAAStart] = p.second->GetRemainingTime();
			}
		}
		for (int16 s = EQ::invslot::EQUIPMENT_BEGIN; s <= EQ::invslot::EQUIPMENT_END; ++s) {
			const auto *inst = c->GetInv().GetItem(s);
			if (inst) {
				f.worn[s] = fmt::format("{}:{}", inst->GetID(), inst->GetCustomData("dyn_seed"));
			}
		}
		f.cursor = c->GetInv().CursorEmpty() ? 0 : static_cast<int>(std::distance(c->GetInv().cursor_cbegin(), c->GetInv().cursor_cend()));
		return f;
	}

	template<typename K, typename V>
	json MapToJson(const std::map<K, V> &m)
	{
		json j = json::object();
		for (const auto &kv : m) {
			j[fmt::format("{}", kv.first)] = kv.second;
		}
		return j;
	}

	template<typename V>
	std::map<int, V> JsonToIntMap(const json &j)
	{
		std::map<int, V> m;
		if (j.is_object()) {
			for (auto it = j.begin(); it != j.end(); ++it) {
				m[Strings::ToInt(it.key())] = it.value().get<V>();
			}
		}
		return m;
	}

	std::string FingerprintToJson(const Fingerprint &f)
	{
		json j;
		j["classes"] = f.classes; j["aapoints"] = f.aapoints; j["db_rows"] = f.db_rows; j["db_sum"] = f.db_sum;
		j["timers"] = f.timers; j["timer_max"] = f.timer_max; j["cursor"] = f.cursor; j["at"] = (int64) time(nullptr);
		j["aa"] = MapToJson(f.aa); j["book"] = MapToJson(f.book); j["gems"] = MapToJson(f.gems);
		j["discs"] = MapToJson(f.discs); j["skills"] = MapToJson(f.skills); j["cooldowns"] = MapToJson(f.cooldowns);
		j["worn"] = MapToJson(f.worn);
		return j.dump();
	}

	bool FingerprintFromJson(const std::string &s, Fingerprint &f, int64 &at)
	{
		auto j = json::parse(s, nullptr, false);
		if (j.is_discarded()) {
			return false;
		}
		f.classes = j.value("classes", 0u); f.aapoints = j.value("aapoints", 0u); f.db_rows = j.value("db_rows", 0);
		f.db_sum = j.value("db_sum", (int64) 0); f.timers = j.value("timers", 0); f.timer_max = j.value("timer_max", 0);
		f.cursor = j.value("cursor", 0); at = j.value("at", (int64) 0);
		for (auto &kv : JsonToIntMap<uint32>(j["aa"])) { f.aa[kv.first] = kv.second; }
		f.book = JsonToIntMap<uint32>(j["book"]); f.gems = JsonToIntMap<uint32>(j["gems"]);
		f.discs = JsonToIntMap<uint32>(j["discs"]); f.skills = JsonToIntMap<uint32>(j["skills"]);
		f.cooldowns = JsonToIntMap<uint32>(j["cooldowns"]); f.worn = JsonToIntMap<std::string>(j["worn"]);
		return true;
	}

	template<typename V>
	std::string MapDiff(const std::map<int, V> &a, const std::map<int, V> &b)
	{
		std::vector<std::string> d;
		for (const auto &kv : a) {
			auto it = b.find(kv.first);
			if (it == b.end()) { d.push_back(fmt::format("{}:{}->none", kv.first, kv.second)); }
			else if (!(it->second == kv.second)) { d.push_back(fmt::format("{}:{}->{}", kv.first, kv.second, it->second)); }
		}
		for (const auto &kv : b) {
			if (!a.count(kv.first)) { d.push_back(fmt::format("{}:none->{}", kv.first, kv.second)); }
		}
		if (d.size() > 8) {
			const size_t n = d.size();
			d.resize(8);
			d.push_back(fmt::format("... {} differences", n));
		}
		return Strings::Implode(" ", d);
	}

	std::map<int, uint32> AaAsInt(const std::map<uint32, uint32> &m)
	{
		std::map<int, uint32> o;
		for (auto &kv : m) { o[(int) kv.first] = kv.second; }
		return o;
	}

	struct Reporter {
		Client *c;
		int pass = 0, fail = 0, info = 0;
		void Line(const std::string &kind, const std::string &name, const std::string &detail)
		{
			const std::string s = fmt::format("[TrioTest] {} {}{}{}", kind, name, detail.empty() ? "" : ": ", detail);
			c->Message(kind == "FAIL" ? Chat::Red : (kind == "PASS" ? Chat::Lime : Chat::White), s.c_str());
			LogInfo("{} ({})", s, c->GetCleanName());
		}
		void Check(const std::string &name, bool ok, const std::string &detail = "")
		{
			ok ? ++pass : ++fail;
			Line(ok ? "PASS" : "FAIL", name, detail);
		}
		void Info(const std::string &name, const std::string &detail) { ++info; Line("INFO", name, detail); }
	};

	// Compare two fingerprints field by field; strict fields must match, the rest are reported as INFO
	void CompareFingerprints(Reporter &rep, const std::string &tag, const Fingerprint &a, const Fingerprint &b, int64 elapsed,
		bool strict_gems_skills)
	{
		rep.Check(tag + " classes", a.classes == b.classes, fmt::format("{} vs {}", TrioClassString(a.classes), TrioClassString(b.classes)));
		rep.Check(tag + " aa_points", a.aapoints == b.aapoints, fmt::format("{} vs {}", a.aapoints, b.aapoints));
		const auto aa_d = MapDiff(AaAsInt(a.aa), AaAsInt(b.aa));
		rep.Check(tag + " AA ranks", aa_d.empty(), aa_d.empty() ? fmt::format("{} abilities", a.aa.size()) : aa_d);
		rep.Check(tag + " AA DB rows", a.db_rows == b.db_rows && a.db_sum == b.db_sum,
			fmt::format("rows {} vs {}, ranks {} vs {}", a.db_rows, b.db_rows, a.db_sum, b.db_sum));
		const auto book_d = MapDiff(a.book, b.book);
		rep.Check(tag + " spellbook", book_d.empty(), book_d.empty() ? fmt::format("{} spells", a.book.size()) : book_d);
		const auto disc_d = MapDiff(a.discs, b.discs);
		rep.Check(tag + " disciplines", disc_d.empty(), disc_d.empty() ? fmt::format("{} discs", a.discs.size()) : disc_d);
		const auto worn_d = MapDiff(a.worn, b.worn);
		rep.Check(tag + " worn gear unchanged", worn_d.empty(), worn_d);
		rep.Check(tag + " cursor empty", b.cursor == 0, fmt::format("{} items", b.cursor));
		// Cooldowns: every running timer is still running, with at most the elapsed time (+2 s) gone
		std::vector<std::string> cd;
		for (const auto &kv : a.cooldowns) {
			auto it = b.cooldowns.find(kv.first);
			if (it == b.cooldowns.end()) {
				if ((int64) kv.second > elapsed + 2) { cd.push_back(fmt::format("timer {} gone ({} s left before)", kv.first, kv.second)); }
			} else if ((int64) it->second > (int64) kv.second || (int64) it->second < (int64) kv.second - elapsed - 2) {
				cd.push_back(fmt::format("timer {} {}->{}", kv.first, kv.second, it->second));
			}
		}
		rep.Check(tag + " AA cooldowns kept", cd.empty(), cd.empty() ? fmt::format("{} running", a.cooldowns.size()) : Strings::Implode(" ", cd));
		const auto gem_d = MapDiff(a.gems, b.gems);
		const auto skill_d = MapDiff(a.skills, b.skills);
		if (strict_gems_skills) {
			rep.Check(tag + " gems", gem_d.empty(), gem_d);
			rep.Check(tag + " skills", skill_d.empty(), skill_d);
		} else {
			rep.Info(tag + " gems", gem_d.empty() ? "identical" : "differ (by design: gems the new trio can't cast are forgotten) " + gem_d);
			rep.Info(tag + " skills", skill_d.empty() ? "identical" : "differ (by design: skills keep values, AutoLearn trains new classes) " + skill_d);
		}
		rep.Info(tag + " AA timer ids", fmt::format("{} ids (max {}) -> {} ids (max {})", a.timers, a.timer_max, b.timers, b.timer_max));
	}

	uint32 FindSpell(Client *c, uint32 must_bits, uint32 must_not_bits, bool buff, bool no_class)
	{
		const uint8 level = c->GetLevel();
		for (int id = 1; id < SPDAT_RECORDS; ++id) {
			if (!IsValidSpell(id) || !IsBeneficialSpell(id) || (buff && (!IsBuffSpell(id) || spells[id].buff_duration < 50))) {
				continue;
			}
			if (spells[id].target_type != ST_Self && spells[id].target_type != ST_Target && spells[id].target_type != ST_Group) {
				continue;
			}
			if (no_class) {
				if (!CastableBy(0xFFFF, id)) {
					return id;
				}
				continue;
			}
			bool ok = false;
			for (int cl = Class::Warrior; cl <= Class::Berserker; ++cl) {
				if ((must_bits & GetPlayerClassBit(cl)) && spells[id].classes[cl - 1] <= level) { ok = true; }
			}
			if (ok && !CastableBy(must_not_bits, id)) {
				return id;
			}
		}
		return 0;
	}

	void ResetRepeatGuard(Client *c) { last_swap.erase(c->CharacterID()); }

	// Zone::GetAAName takes a rank id; the test works with ability ids
	std::string AbilityName(uint32 ability_id)
	{
		auto *a = zone->GetAlternateAdvancementAbility(ability_id);
		return a ? zone->GetAAName(a->first_rank_id) : std::string();
	}

	// A long beneficial buff in the book that class `cls_bit` can cast at this level and classes `not_bits` can't
	uint32 FindBookBuff(Client *c, const std::map<int, uint32> &book, int cls, uint32 not_bits)
	{
		for (const auto &kv : book) {
			const uint32 id = kv.second;
			if (!IsValidSpell(id) || !IsBeneficialSpell(id) || !IsBuffSpell(id) || spells[id].buff_duration < 50 ||
				spells[id].short_buff_box || IsBardSong(id) || GetSpellEffectIndex(id, SE_DivineAura) != -1) {
				continue;
			}
			if (spells[id].classes[cls - 1] > c->GetLevel() || CastableBy(not_bits, id)) {
				continue;
			}
			return id;
		}
		return 0;
	}

	Buffs_Struct BuffFrom(Client *caster, uint32 spell_id)
	{
		Buffs_Struct b{};
		b.spellid  = spell_id;
		b.casterid = caster->GetID();
		strn0cpy(b.caster_name, caster->GetName(), sizeof(b.caster_name));
		return b;
	}

	void SelfTest(Client *c)
	{
		Reporter rep{c};
		const uint32 start_bits = c->GetClassesBits();
		const uint32 WAR = GetPlayerClassBit(Class::Warrior), CLR = GetPlayerClassBit(Class::Cleric);
		const uint32 PAL = GetPlayerClassBit(Class::Paladin), RNG = GetPlayerClassBit(Class::Ranger);
		rep.Info("start", fmt::format("{} ({}) level {} aa_points {}", TrioClassString(start_bits), start_bits, c->GetLevel(), c->GetPP().aapoints));
		if (start_bits != (WAR | PAL | RNG)) {
			rep.Check("precondition WAR/PAL/RNG", false, "run the self test on a disposable WAR/PAL/RNG test character (GM, test server only)");
			return;
		}
		if (zone->GetInstanceID() != 0) {
			rep.Check("precondition not in an instance", false, "");
			return;
		}
		const Fingerprint fp0 = TakeFingerprint(c);
		const time_t t0 = time(nullptr);

		// Gem records of the trios this test visits: stashed and cleared (first visit = no record), put back at the end
		const uint32 gem_trios[] = {
			WAR | PAL | RNG, WAR | CLR | RNG,
			static_cast<uint32>(CLR | GetPlayerClassBit(Class::Wizard) | GetPlayerClassBit(Class::Enchanter)),
			static_cast<uint32>(GetPlayerClassBit(Class::Monk) | GetPlayerClassBit(Class::Rogue) | GetPlayerClassBit(Class::Berserker)),
			static_cast<uint32>(GetPlayerClassBit(Class::ShadowKnight) | GetPlayerClassBit(Class::Necromancer) | GetPlayerClassBit(Class::Magician)),
		};
		std::map<uint32, std::string> gem_stash;
		for (uint32 b : gem_trios) {
			gem_stash[b] = c->GetBucket(TrioGemsKey(b));
			c->DeleteBucket(TrioGemsKey(b));
		}

		// ---- 1. Precheck rules (each fact alone refuses; nothing set = allowed) and trio validity
		{
			TrioFacts ok;
			const uint32 target = WAR | CLR | RNG;
			rep.Check("precheck all clear", TrioRefusal(ok, target, start_bits).empty(), TrioRefusal(ok, target, start_bits));
			std::vector<std::pair<std::string, std::function<void(TrioFacts &)>>> cases = {
				{"not connected", [](TrioFacts &f) { f.connected = false; }}, {"linkdead", [](TrioFacts &f) { f.linkdead = true; }},
				{"zoning", [](TrioFacts &f) { f.zoning = true; }}, {"dead", [](TrioFacts &f) { f.dead = true; }},
				{"own hate list", [](TrioFacts &f) { f.engaged = true; }}, {"on hate list", [](TrioFacts &f) { f.aggro = true; }},
				{"auto attack", [](TrioFacts &f) { f.auto_attack = true; }}, {"casting", [](TrioFacts &f) { f.casting = true; }},
				{"feigned", [](TrioFacts &f) { f.feigned = true; }}, {"stunned", [](TrioFacts &f) { f.stunned = true; }},
				{"mezzed", [](TrioFacts &f) { f.mezzed = true; }}, {"charmed", [](TrioFacts &f) { f.charmed = true; }},
				{"trading", [](TrioFacts &f) { f.trading = true; }}, {"merchant", [](TrioFacts &f) { f.merchant = true; }},
				{"bank", [](TrioFacts &f) { f.bank = true; }}, {"tradeskill", [](TrioFacts &f) { f.tradeskill = true; }},
				{"trader/buyer", [](TrioFacts &f) { f.trader = true; }}, {"cursor", [](TrioFacts &f) { f.cursor = true; }},
				{"instance", [](TrioFacts &f) { f.instance_id = 77; }}, {"Last Stand", [](TrioFacts &f) { f.last_stand = true; }},
				{"swap running", [](TrioFacts &f) { f.swap_running = true; }},
			};
			for (auto &cs : cases) {
				TrioFacts f;
				cs.second(f);
				const auto why = TrioRefusal(f, target, start_bits);
				rep.Check("precheck refuses: " + cs.first, !why.empty(), why);
			}
			rep.Check("refuses 2 classes", !TrioRefusal(ok, WAR | CLR, start_bits).empty());
			rep.Check("refuses 4 classes", !TrioRefusal(ok, WAR | CLR | RNG | PAL, start_bits).empty());
			rep.Check("refuses bit above Berserker", !TrioRefusal(ok, WAR | CLR | 0x10000, start_bits).empty());
			rep.Check("refuses current trio", !TrioRefusal(ok, start_bits, start_bits).empty());
			rep.Check("class string", TrioClassString(WAR | CLR | RNG) == "WAR/CLR/RNG", TrioClassString(WAR | CLR | RNG));
			rep.Check("parse WAR/CLR/RNG", TrioParseClasses("war/clr/rng") == (WAR | CLR | RNG), std::to_string(TrioParseClasses("war/clr/rng")));
		}

		// ---- 2. Real-state refusals: nothing changes
		auto refused_unchanged = [&](const std::string &name, bool keep_guard = false) {
			if (!keep_guard) {
				ResetRepeatGuard(c);
			}
			const bool swapped = TrioSwap(c, WAR | CLR | RNG, false);
			rep.Check(name, !swapped && c->GetClassesBits() == start_bits && c->GetPP().aapoints == fp0.aapoints,
				fmt::format("swapped={} classes={}", swapped, c->GetClassesBits()));
			if (swapped) {
				ResetRepeatGuard(c);
				c->ApplyClassesChange(start_bits, false);
			}
		};
		{
			const uint32 test_item = database.GetItem(13005) ? 13005 : 9990;
			c->SummonItem(test_item);
			refused_unchanged("refuses with an item on the cursor");
			c->SummonItem(test_item);
			c->SummonItem(test_item);
			// drop the first: the cursor slot still holds the queued ones
			c->DeleteItemInInventory(EQ::invslot::slotCursor, 0, true);
			rep.Info("cursor queue", fmt::format("{} item(s) still queued", c->GetInv().CursorEmpty() ? 0 : 1));
			refused_unchanged("refuses with items only in the cursor queue");
			for (int i = 0; i < 6 && !c->GetInv().CursorEmpty(); ++i) {
				c->DeleteItemInInventory(EQ::invslot::slotCursor, 0, true);
			}
			rep.Check("cursor cleaned up", c->GetInv().CursorEmpty());

			c->SetFeigned(true);
			refused_unchanged("refuses while feigned");
			c->SetFeigned(false);

			NPC *npc = nullptr;
			for (auto &kv : entity_list.GetNPCList()) {
				NPC *n = kv.second;
				if (n && !n->IsPet() && !n->GetOwnerID() && n->GetHP() > 0) {
					n->AddToHateList(c, 1, 0, false);
					if (c->GetAggroCount() > 0 || n->GetHateAmount(c) > 0) {
						npc = n;
						break;
					}
				}
			}
			if (npc) {
				rep.Info("combat", fmt::format("{} put us on its hate list (aggro count {})", npc->GetCleanName(), c->GetAggroCount()));
				refused_unchanged("refuses in combat (on an NPC hate list)");
				npc->WipeHateList();
				rep.Check("combat cleaned up", c->GetAggroCount() == 0, fmt::format("aggro count {}", c->GetAggroCount()));
			} else {
				rep.Info("combat", "no NPC in this zone accepted us on its hate list; covered by the injected precheck only");
			}

			swap_lock.insert(c->CharacterID());
			refused_unchanged("refuses while the swap lock is held");
			swap_lock.erase(c->CharacterID());
			last_swap[c->CharacterID()] = time(nullptr);
			refused_unchanged("refuses a repeat click within the guard time", true);
			ResetRepeatGuard(c);
		}

		// ---- 3. Remove a class (RNG) and add it back: AAs kept (prestige)
		uint32 rng_only = 0, shared = 0;
		for (const auto &kv : c->GetAAs()) {
			auto *a = zone->GetAlternateAdvancementAbility(kv.first);
			if (!a || a->grant_only || kv.second.first == 0) { continue; }
			const uint32 cls = (a->classes >> 1) & 0xFFFF;
			if (!rng_only && (cls & start_bits) == RNG) { rng_only = kv.first; }
			if (!shared && (cls & RNG) && (cls & PAL) && cls != 0xFFFF) { shared = kv.first; }
		}
		{
			const uint32 rng_rank = c->GetAAByAAID(rng_only), shared_rank = c->GetAAByAAID(shared);
			const uint16 archery = c->GetRawSkill(EQ::skills::SkillArchery);
			const auto before = TakeFingerprint(c);
			c->ApplyClassesChange(WAR | PAL, false); // the shared path RemoveExtraClass uses
			const auto mid = TakeFingerprint(c);
			rep.Check("remove RNG: points unchanged (no refund)", mid.aapoints == before.aapoints, fmt::format("{} -> {}", before.aapoints, mid.aapoints));
			rep.Check("remove RNG: AA rows kept in DB", mid.db_rows == before.db_rows && mid.db_sum == before.db_sum,
				fmt::format("{} -> {}", before.db_rows, mid.db_rows));
			rep.Check("remove RNG: RNG-only AA inactive", rng_only && c->GetAAByAAID(rng_only) == 0,
				fmt::format("{} ({}) rank {}", AbilityName(rng_only), rng_only, c->GetAAByAAID(rng_only)));
			rep.Check("remove RNG: shared PAL/RNG AA still active", shared && c->GetAAByAAID(shared) == shared_rank,
				fmt::format("{} ({}) rank {} -> {}", AbilityName(shared), shared, shared_rank, c->GetAAByAAID(shared)));
			rep.Check("remove RNG: spellbook kept", mid.book == before.book, fmt::format("{} -> {} spells", before.book.size(), mid.book.size()));
			rep.Check("remove RNG: Archery skill kept", c->GetRawSkill(EQ::skills::SkillArchery) == archery,
				fmt::format("{} -> {}", archery, c->GetRawSkill(EQ::skills::SkillArchery)));
			c->ApplyClassesChange(WAR | PAL | RNG, false);
			const auto after = TakeFingerprint(c);
			rep.Check("re-add RNG: RNG-only AA active at the same rank", c->GetAAByAAID(rng_only) == rng_rank,
				fmt::format("rank {} -> {}", rng_rank, c->GetAAByAAID(rng_only)));
			rep.Check("re-add RNG: no free points", after.aapoints == before.aapoints, fmt::format("{} -> {}", before.aapoints, after.aapoints));
			const auto aa_d = MapDiff(AaAsInt(before.aa), AaAsInt(after.aa));
			rep.Check("re-add RNG: AA set identical", aa_d.empty(), aa_d);
		}

		// ---- 4. Swap WAR/PAL/RNG -> WAR/CLR/RNG
		const uint32 pal_buff = FindSpell(c, PAL, WAR | CLR | RNG, true, false);
		const uint32 clicky   = FindSpell(c, 0, 0, true, true);
		if (pal_buff) { c->AddBuff(c, pal_buff); }
		if (clicky)   { c->AddBuff(c, clicky); }
		// A realistic bar: up to 11 book spells castable by WAR/PAL/RNG in gems 1-11 (PAL-only, RNG-only and shared);
		// the end restores the starting gems exactly
		{
			int g = 0;
			for (const auto &kv : fp0.book) {
				if (g >= EQ::spells::SPELL_GEM_COUNT - 1) { break; }
				if (c->GetSpellLevelForCaster(kv.second) <= c->GetLevel() && c->FindMemmedSpellBySpellID(kv.second) < 0 && !IsDisciplineBuff(kv.second)) {
					c->MemSpell(kv.second, g++, true);
				}
			}
			rep.Info("test bar", fmt::format("{} gems memorized for the gem tests", g));
		}
		uint32 pal_gem_spell = 0;
		int pal_gem = -1;
		for (const auto &kv : fp0.book) {
			if (CastableBy(PAL, kv.second) && !CastableBy(WAR | CLR | RNG, kv.second) && spells[kv.second].classes[Class::Paladin - 1] <= c->GetLevel()) {
				pal_gem_spell = kv.second;
				break;
			}
		}
		if (pal_gem_spell) {
			pal_gem = c->FindMemmedSpellBySpellID(pal_gem_spell);
			if (pal_gem < 0) {
				pal_gem = EQ::spells::SPELL_GEM_COUNT - 1;
				c->MemSpell(pal_gem_spell, pal_gem, true);
			}
		}
		// Cooldowns: one WAR AA and one PAL-only AA with a recast
		uint32 war_cd = 0, pal_cd = 0;
		for (const auto &kv : c->GetAAs()) {
			auto *a = zone->GetAlternateAdvancementAbility(kv.first);
			if (!a || !a->first || a->first->recast_time <= 0 || a->grant_only) { continue; }
			const uint32 cls = (a->classes >> 1) & 0xFFFF;
			if (!war_cd && (cls & WAR)) { war_cd = kv.first; }
			if (!pal_cd && (cls & start_bits) == PAL) { pal_cd = kv.first; }
		}
		std::vector<int> test_timers;
		for (uint32 aa : {war_cd, pal_cd}) {
			if (aa) {
				const int tid = c->GetDynamicAATimer(aa);
				c->GetPTimers().Start(pTimerAAStart + tid, 3600);
				test_timers.push_back(tid);
			}
		}
		// Review fixes: a pulsing BRD song, an own AA buff of a PAL-only AA, PAL/CLR book buffs for the hold rule
		uint32 brd_song = 0;
		for (int id = 1; id < SPDAT_RECORDS && !brd_song; ++id) {
			if (IsValidSpell(id) && IsBardSong(id) && IsBeneficialSpell(id) && spells[id].classes[Class::Bard - 1] <= c->GetLevel()) {
				brd_song = id;
			}
		}
		if (brd_song) {
			c->SetActiveSongForTest(brd_song, c->GetID());
		}
		uint32 pal_aa = 0, pal_aa_buff = 0;
		for (const auto &kv : c->GetAAs()) {
			auto *a = zone->GetAlternateAdvancementAbility(kv.first);
			if (!a || a->grant_only || kv.second.first == 0) { continue; }
			const uint32 cls = (a->classes >> 1) & 0xFFFF;
			if ((cls & start_bits) != PAL) { continue; }
			if (!pal_aa) { pal_aa = kv.first; }
			auto *rk = a->GetRankByPointsSpent(kv.second.first);
			if (!pal_aa_buff && rk && IsValidSpell(rk->spell) && IsBeneficialSpell(rk->spell) && IsBuffSpell(rk->spell) &&
				spells[rk->spell].buff_duration >= 10 && !CastableBy(0xFFFF, rk->spell) && !c->GetInv().HasClickEffect(rk->spell)) {
				pal_aa_buff = rk->spell;
			}
		}
		if (pal_aa_buff) {
			rep.Check("pre-swap: PAL-only AA spell counts as an active AA spell", c->HasActiveAASpell(pal_aa_buff),
				fmt::format("{} ({})", spells[pal_aa_buff].name, pal_aa_buff));
			c->AddBuff(c, pal_aa_buff);
		}
		const uint32 pal_book_buff = FindBookBuff(c, fp0.book, Class::Paladin, WAR | CLR | RNG);
		const uint32 clr_book_buff = FindBookBuff(c, fp0.book, Class::Cleric, 0);
		if (pal_book_buff) {
			rep.Check("pre-swap: own PAL book buff is held (group hold rule)", c->IsGroupSuspendableBuff(pal_book_buff, BuffFrom(c, pal_book_buff)),
				fmt::format("{} ({})", spells[pal_book_buff].name, pal_book_buff));
		}
		const Fingerprint fp1 = TakeFingerprint(c);
		const time_t t1 = time(nullptr);
		ResetRepeatGuard(c);
		const bool s1 = TrioSwap(c, WAR | CLR | RNG, false);
		rep.Check("swap WAR/PAL/RNG -> WAR/CLR/RNG", s1 && c->GetClassesBits() == (WAR | CLR | RNG), TrioClassString(c->GetClassesBits()));
		{
			const auto f = TakeFingerprint(c);
			rep.Check("swap: points unchanged", f.aapoints == fp1.aapoints, fmt::format("{} -> {}", fp1.aapoints, f.aapoints));
			rep.Check("swap: AA rows kept", f.db_rows == fp1.db_rows && f.db_sum == fp1.db_sum, fmt::format("{} -> {}", fp1.db_rows, f.db_rows));
			{
				// the spent figure sent to the client is recomputed (SaveAA) from the new trio's ranks before the AA packets
				uint32 expect_spent = c->GetEPP().expended_aa;
				for (const auto &kv : c->GetAAs()) {
					auto *a = zone->GetAlternateAdvancementAbility(kv.first);
					if (a && kv.second.first > 0) {
						auto *r = a->GetRankByPointsSpent(kv.second.first);
						if (r) { expect_spent += r->total_cost; }
					}
				}
				rep.Check("swap: AA spent recomputed for the new trio", (uint32) c->GetSpentAA() == expect_spent,
					fmt::format("spent {} expected {}", c->GetSpentAA(), expect_spent));
			}
			bool pal_inactive = true;
			for (const auto &kv : f.aa) {
				auto *a = zone->GetAlternateAdvancementAbility(kv.first);
				if (a && !c->CanUseAlternateAdvancementRank(a->first)) { pal_inactive = false; }
			}
			rep.Check("swap: no AA of an absent class active", pal_inactive);
			rep.Check("swap: spellbook kept", f.book == fp1.book, fmt::format("{} -> {}", fp1.book.size(), f.book.size()));
			rep.Check("swap: disciplines kept", f.discs == fp1.discs);
			if (pal_gem >= 0) {
				rep.Check("swap: gem with a PAL-only spell forgotten", !IsValidSpell(c->GetPP().mem_spells[pal_gem]),
					fmt::format("gem {} spell {} now {}", pal_gem + 1, pal_gem_spell, c->GetPP().mem_spells[pal_gem]));
			} else {
				rep.Info("swap: gem", "no PAL-only spell in the book to memorize");
			}
			bool other_gems_ok = true;
			for (const auto &kv : f.gems) {
				if (c->GetSpellLevelForCaster(kv.second) > c->GetLevel()) { other_gems_ok = false; }
			}
			rep.Check("swap: every memorized gem castable by the new trio", other_gems_ok);
			{
				std::map<int, uint32> expect;
				for (const auto &kv : fp1.gems) {
					if (CastableBy(WAR | CLR | RNG, kv.second) && c->GetSpellLevelForCaster(kv.second) <= c->GetLevel()) { expect[kv.first] = kv.second; }
				}
				const auto d = MapDiff(expect, f.gems);
				rep.Check("swap: first visit (no gem record) keeps the castable gems in place", d.empty(),
					d.empty() ? fmt::format("{} gems kept", f.gems.size()) : d);
				rep.Check("swap: departing trio's gems saved", !c->GetBucket(TrioGemsKey(WAR | PAL | RNG)).empty(),
					c->GetBucket(TrioGemsKey(WAR | PAL | RNG)));
			}
			if (pal_buff) {
				rep.Check("swap: own PAL-only buff faded", c->FindBuff(pal_buff) == false, fmt::format("{} ({})", spells[pal_buff].name, pal_buff));
			}
			if (clicky) {
				rep.Check("swap: classless (clicky) buff kept", c->FindBuff(clicky), fmt::format("{} ({})", spells[clicky].name, clicky));
			}
			rep.Check("swap: worn gear stays worn (not ejected)", f.worn == fp1.worn, MapDiff(fp1.worn, f.worn));
			rep.Check("swap: cursor empty", c->GetInv().CursorEmpty());
			std::vector<std::string> inert;
			for (int16 s = EQ::invslot::EQUIPMENT_BEGIN; s <= EQ::invslot::EQUIPMENT_END; ++s) {
				const auto *inst = c->GetInv().GetItem(s);
				if (inst && !inst->IsEquipable(c->GetBaseRace(), c->GetClassesBits())) { inert.push_back(inst->GetItem()->Name); }
			}
			rep.Info("swap: worn items the new trio can't use (AddItemBonuses gives them no stats)",
				inert.empty() ? "none" : Strings::Implode(", ", inert));
			rep.Check("swap: unusable-worn list matches the class check", TrioUnusableWorn(c).size() >= inert.size(),
				fmt::format("{} listed, {} by class/race", TrioUnusableWorn(c).size(), inert.size()));
			std::vector<std::string> untrained;
			for (const auto &s : EQ::skills::GetSkillTypeMap()) {
				if (EQ::skills::IsTradeskill(s.first)) { continue; }
				uint16 cap = c->GetHighestClassSkillCap(s.first, c->GetLevel());
				if (EQ::skills::IsSpecializedSkill(s.first)) { cap = std::min<uint16>(cap, RuleI(Skills, MaxTrainSpecializations)); }
				if (c->GetRawSkill(s.first) < cap) { untrained.push_back(fmt::format("{} {}/{}", s.second, c->GetRawSkill(s.first), cap)); }
			}
			rep.Check("swap: new classes' skills trained (AutoLearn)", untrained.empty(), Strings::Implode(", ", untrained));
			std::vector<std::string> cd;
			for (int tid : test_timers) {
				if (c->GetPTimers().Expired(&database, pTimerAAStart + tid, false)) { cd.push_back(std::to_string(tid)); }
			}
			rep.Check("swap: AA cooldowns still running (WAR + PAL-only)", cd.empty() && test_timers.size() == 2,
				cd.empty() ? fmt::format("{} timers", test_timers.size()) : "expired: " + Strings::Implode(",", cd));
			rep.Check("swap: fixed line text", fmt::format("Trio swap complete: {}", TrioClassString(c->GetClassesBits())) == "Trio swap complete: WAR/CLR/RNG");

			// ---- review M4: song pulse
			if (brd_song) {
				rep.Check("swap: pulsing BRD song stopped (new trio can't sing it)", !c->HasActiveSong(),
					fmt::format("{} ({}) active song now {}", spells[brd_song].name, brd_song, c->GetActiveSong()));
			} else {
				rep.Check("swap: BRD song for the pulse test found", false);
			}
			// ---- review M3: hold rule and own AA buffs
			if (pal_book_buff) {
				rep.Check("swap: own PAL book buff no longer held (still in the book, class gone)",
					!c->IsGroupSuspendableBuff(pal_book_buff, BuffFrom(c, pal_book_buff)), fmt::format("{}", spells[pal_book_buff].name));
			} else {
				rep.Check("swap: PAL book buff for the hold test found", false);
			}
			if (clr_book_buff) {
				rep.Check("swap: own CLR book buff is held (castable now)", c->IsGroupSuspendableBuff(clr_book_buff, BuffFrom(c, clr_book_buff)),
					fmt::format("{}", spells[clr_book_buff].name));
			} else {
				rep.Check("swap: CLR book buff for the hold test found", false);
			}
			if (pal_aa_buff) {
				rep.Check("swap: PAL-only AA spell no longer an active AA spell", !c->HasActiveAASpell(pal_aa_buff));
				rep.Check("swap: PAL-only AA buff no longer held", !c->IsGroupSuspendableBuff(pal_aa_buff, BuffFrom(c, pal_aa_buff)));
				rep.Check("swap: own PAL-only AA buff faded", !c->FindBuff(pal_aa_buff), fmt::format("{} ({})", spells[pal_aa_buff].name, pal_aa_buff));
			} else {
				rep.Info("swap: AA buff", "no owned PAL-only AA with a classless self buff; AA hold covered by the CLR/PAL book checks only");
			}
			// ---- review M1 / m2: dormant rows and no truncation
			if (pal_aa) {
				rep.Check("swap: PAL-only AA is dormant (row kept, not loaded)", c->IsDormantAA(pal_aa) && c->GetAAByAAID(pal_aa) == 0,
					fmt::format("{} ({})", AbilityName(pal_aa), pal_aa));
				auto *a = zone->GetAlternateAdvancementAbility(pal_aa);
				rep.Check("swap: dormant AA counts as already purchased", a && a->first && c->HasAlreadyPurchasedRank(a->first));
			}
			rep.Check("swap: every AA row is active or dormant (no silent truncation)",
				(int) (c->GetAAs().size() + c->DormantAACount()) == f.db_rows,
				fmt::format("{} active + {} dormant vs {} rows", c->GetAAs().size(), c->DormantAACount(), f.db_rows));
		}

		// ---- 5. ResetAA (in WAR/CLR/RNG, so the PAL rows are absent): refunds only paid points of every row,
		//         keeps grant_only/expendables; free points (character_aa_free_points) are never refunded
		{
			struct Row { uint32 aa_id, value, charges; };
			auto read_rows = [&]() {
				std::vector<Row> v;
				auto r = database.QueryDatabase(fmt::format("SELECT aa_id, aa_value, charges FROM character_alternate_abilities WHERE id = {}", c->CharacterID()));
				for (auto row : r) {
					v.push_back({Strings::ToUnsignedInt(row[0]), Strings::ToUnsignedInt(row[1]), Strings::ToUnsignedInt(row[2])});
				}
				return v;
			};
			const std::vector<Row> rows_orig = read_rows();
			std::map<uint32, int64> free_orig;
			const bool free_ok = c->GetFreeAAPoints(free_orig);
			rep.Check("free-points table character_aa_free_points readable", free_ok);

			// a free grant (as plugin::GrantClassAA does) is recorded and costs nothing
			AA::Ability *grant = nullptr;
			for (auto &kv : zone->aa_abilities) {
				AA::Ability *a = kv.second.get();
				if (!a || !a->first || a->grant_only || a->charges > 0 || a->first->cost <= 0 || !a->first->prereqs.empty()) { continue; }
				if (c->GetAAByAAID(a->id) || c->IsDormantAA(a->id)) { continue; }
				bool has_row = false;
				for (const auto &e : rows_orig) { if (e.aa_id == (uint32) a->first_rank_id) { has_row = true; } }
				if (has_row || !c->CanPurchaseAlternateAdvancementRank(a->first, false, false)) { continue; }
				grant = a;
				break;
			}
			int64 grant_cost = 0;
			if (grant && free_ok) {
				grant_cost = grant->first->cost;
				const uint32 p0 = c->GetPP().aapoints;
				const bool ok = c->GrantAlternateAdvancementAbility(grant->id, 1, true);
				std::map<uint32, int64> fm;
				c->GetFreeAAPoints(fm);
				const int64 before = free_orig.count(grant->id) ? free_orig[grant->id] : 0;
				rep.Check("free grant recorded at grant time, no points spent",
					ok && c->GetPP().aapoints == p0 && fm[grant->id] == before + grant_cost,
					fmt::format("{} ({}) cost {}: recorded {} points {} -> {}", AbilityName(grant->id), grant->id, grant_cost,
						fm[grant->id], p0, c->GetPP().aapoints));
			} else {
				rep.Check("ability for the free-grant test found", false);
			}

			const std::vector<Row> rows = read_rows();
			std::map<uint32, int64> free_now;
			c->GetFreeAAPoints(free_now);
			int64 expect_refund = 0, naive_refund = 0;
			std::set<uint32> expect_keep, kept_abilities;
			for (const auto &e : rows) {
				auto *first = zone->GetAlternateAdvancementRank(e.aa_id);
				auto *a = first ? first->base_ability : nullptr;
				if (!a || a->grant_only || (a->charges > 0 && e.charges < 1)) {
					expect_keep.insert(e.aa_id);
					if (a) { kept_abilities.insert(a->id); }
					continue;
				}
				if (auto *rk = a->GetRankByPointsSpent(e.value)) {
					naive_refund += rk->total_cost;
					expect_refund += std::max<int64>(0, (int64) rk->total_cost - (free_now.count(a->id) ? free_now[a->id] : 0));
				}
			}
			const uint32 pts_before = c->GetPP().aapoints;
			c->ResetAA();
			std::set<uint32> kept;
			auto r2 = database.QueryDatabase(fmt::format("SELECT aa_id FROM character_alternate_abilities WHERE id = {}", c->CharacterID()));
			for (auto row : r2) { kept.insert(Strings::ToUnsignedInt(row[0])); }
			rep.Check("ResetAA keeps exactly the grant_only / spent expendable rows", kept == expect_keep,
				fmt::format("{} rows kept, {} expected (of {})", kept.size(), expect_keep.size(), rows.size()));
			rep.Check("ResetAA refunds only paid points of every row incl. absent-class rows", (int64) c->GetPP().aapoints == (int64) pts_before + expect_refund,
				fmt::format("{} + {} = {}, got {}", pts_before, expect_refund, (int64) pts_before + expect_refund, c->GetPP().aapoints));
			rep.Check("ResetAA withholds the recorded free points (incl. the test grant)", naive_refund - expect_refund >= grant_cost && grant_cost > 0,
				fmt::format("{} free points withheld of {} total, test grant {}", naive_refund - expect_refund, naive_refund, grant_cost));
			std::map<uint32, int64> free_after;
			c->GetFreeAAPoints(free_after);
			bool only_kept = true;
			for (const auto &kv : free_after) { if (!kept_abilities.count(kv.first)) { only_kept = false; } }
			rep.Check("ResetAA drops the free-point records of the deleted rows", only_kept,
				fmt::format("{} records left", free_after.size()));
			rep.Check("ResetAA leaves no dormant marks for deleted rows", c->DormantAACount() <= kept.size(),
				fmt::format("{} dormant, {} rows kept", c->DormantAACount(), kept.size()));
			// restore the rows, the free-point records and the points exactly (without the test grant)
			database.QueryDatabase(fmt::format("DELETE FROM character_alternate_abilities WHERE id = {}", c->CharacterID()));
			std::vector<std::string> values;
			for (const auto &e : rows_orig) { values.push_back(fmt::format("({},{},{},{})", c->CharacterID(), e.aa_id, e.value, e.charges)); }
			if (!values.empty()) {
				database.QueryDatabase("INSERT INTO character_alternate_abilities (id, aa_id, aa_value, charges) VALUES " + Strings::Implode(",", values));
			}
			database.QueryDatabase(fmt::format("DELETE FROM character_aa_free_points WHERE character_id = {}", c->CharacterID()));
			std::vector<std::string> fvalues;
			for (const auto &kv : free_orig) { fvalues.push_back(fmt::format("({},{},{})", c->CharacterID(), kv.first, kv.second)); }
			if (!fvalues.empty()) {
				database.QueryDatabase("INSERT INTO character_aa_free_points (character_id, aa_id, points) VALUES " + Strings::Implode(",", fvalues));
			}
			c->GetPP().aapoints = pts_before;
			memset(&c->GetPP().aa_array[0], 0, sizeof(AA_Array) * MAX_PP_AA_ARRAY);
			database.LoadAlternateAdvancement(c);
			c->SaveAA();
			c->CalcBonuses();
			c->SendClearPlayerAA();
			c->SendAlternateAdvancementTable();
			c->SendAlternateAdvancementPoints();
			c->SendAlternateAdvancementStats();
			c->Save();
			const auto f = TakeFingerprint(c);
			std::map<uint32, int64> free_restored;
			c->GetFreeAAPoints(free_restored);
			rep.Check("ResetAA test restored", f.db_rows == fp1.db_rows && f.db_sum == fp1.db_sum && f.aapoints == fp1.aapoints && free_restored == free_orig,
				fmt::format("rows {} points {} free records {}", f.db_rows, f.aapoints, free_restored.size()));

			// the one-time orphan cleanup must refuse on a server where the prestige world has booted
			auto g = database.QueryDatabase("SELECT (SELECT COUNT(*) FROM rule_values WHERE rule_name LIKE 'Custom:TrioSwap%') + "
				"(SELECT COUNT(*) FROM data_buckets WHERE `key` = 'trio_prestige_orphan_cleanup_done' OR `key` = 'trio_saved' OR `key` LIKE 'trio\\_gems\\_%')");
			int64 guard_hits = 0;
			for (auto row : g) { guard_hits = Strings::ToBigInt(row[0]); }
			rep.Check("orphan cleanup guard condition is active here (it would refuse)", guard_hits > 0, fmt::format("{} guard hits", guard_hits));
		}

		// ---- 6. Swap back WAR/CLR/RNG -> WAR/PAL/RNG: identical to before the swap
		ResetRepeatGuard(c);
		const bool s2 = TrioSwap(c, start_bits, false);
		rep.Check("swap back -> WAR/PAL/RNG", s2 && c->GetClassesBits() == start_bits, TrioClassString(c->GetClassesBits()));
		CompareFingerprints(rep, "round trip", fp1, TakeFingerprint(c), time(nullptr) - t1, false);
		{
			const auto d = MapDiff(fp1.gems, TakeFingerprint(c).gems);
			rep.Check("round trip: PAL gem layout restored exactly", d.empty(), d.empty() ? fmt::format("{} gems", fp1.gems.size()) : d);
		}

		// ---- 6b. Saved gem record with a PAL-only spell, a spell not in the book and a CLR spell from the book
		{
			uint32 not_in_book = 0, clr_spell = 0;
			for (int id = 1; id < SPDAT_RECORDS && !not_in_book; ++id) {
				if (IsValidSpell(id) && id <= 0xFFFF && spells[id].classes[Class::Cleric - 1] <= c->GetLevel() && !c->HasSpellScribed(id)) {
					not_in_book = id;
				}
			}
			for (const auto &kv : fp0.book) {
				if (spells[kv.second].classes[Class::Cleric - 1] <= c->GetLevel() && !CastableBy(PAL, kv.second) &&
					c->FindMemmedSpellBySpellID(kv.second) < 0) {
					clr_spell = kv.second;
					break;
				}
			}
			rep.Info("gem record test spells", fmt::format("PAL-only {} not-in-book {} CLR {}", pal_gem_spell, not_in_book, clr_spell));
			if (pal_gem_spell && not_in_book && clr_spell) {
				std::vector<std::string> rec(EQ::spells::SPELL_GEM_COUNT, "0");
				rec[0] = std::to_string(pal_gem_spell);
				rec[1] = std::to_string(not_in_book);
				rec[2] = std::to_string(clr_spell);
				c->SetBucket(TrioGemsKey(WAR | CLR | RNG), Strings::Implode(",", rec));
				const auto before = TakeFingerprint(c);
				ResetRepeatGuard(c);
				const bool ok = TrioSwap(c, WAR | CLR | RNG, false);
				const auto f = TakeFingerprint(c);
				rep.Check("gem record: swap to WAR/CLR/RNG", ok && f.classes == (WAR | CLR | RNG));
				rep.Check("gem record: uncastable (PAL-only) spell not memorized", !f.gems.count(0) && c->FindMemmedSpellBySpellID(pal_gem_spell) < 0,
					fmt::format("gem 1 = {}", f.gems.count(0) ? f.gems.at(0) : 0));
				rep.Check("gem record: spell not in the book skipped", !f.gems.count(1) && c->FindMemmedSpellBySpellID(not_in_book) < 0,
					fmt::format("gem 2 = {}", f.gems.count(1) ? f.gems.at(1) : 0));
				rep.Check("gem record: CLR spell from the book memorized in its saved gem", f.gems.count(2) && f.gems.at(2) == clr_spell,
					fmt::format("gem 3 = {} want {}", f.gems.count(2) ? f.gems.at(2) : 0, clr_spell));
				rep.Check("gem record: empty saved gems left empty", f.gems.size() == 1, fmt::format("{} gems memorized", f.gems.size()));
				bool castable = true;
				for (const auto &kv : f.gems) {
					if (c->GetSpellLevelForCaster(kv.second) > c->GetLevel()) { castable = false; }
				}
				rep.Check("gem record: every memorized gem castable", castable);
				ResetRepeatGuard(c);
				TrioSwap(c, start_bits, false);
				const auto d = MapDiff(before.gems, TakeFingerprint(c).gems);
				rep.Check("gem record: back to WAR/PAL/RNG restores the PAL gem layout exactly", d.empty(),
					d.empty() ? fmt::format("{} gems", before.gems.size()) : d);
				// TrioSaveGems / NPC "save current trio": the record matches the live gems
				TrioSaveGems(c, start_bits);
				const auto parts = Strings::Split(c->GetBucket(TrioGemsKey(start_bits)), ',');
				bool same = (int) parts.size() == EQ::spells::SPELL_GEM_COUNT;
				for (int g = 0; same && g < EQ::spells::SPELL_GEM_COUNT; ++g) {
					const uint32 live = IsValidSpell(c->GetPP().mem_spells[g]) ? c->GetPP().mem_spells[g] : 0;
					same = Strings::ToUnsignedInt(parts[g]) == live;
				}
				rep.Check("TrioSaveGems record matches the live gems", same, c->GetBucket(TrioGemsKey(start_bits)));
			} else {
				rep.Check("gem record test spells found", false, "need a PAL-only spell, a CLR spell not in the book and a CLR-only spell in the book");
			}
		}

		// ---- 6c. Review M1: a dormant Fury of Magic rank 19 row (no pure caster) can't be bought / granted over
		{
			auto *fury = zone->GetAlternateAdvancementRank(637) ? zone->GetAlternateAdvancementRank(637)->base_ability : nullptr;
			auto existing = database.QueryDatabase(fmt::format("SELECT aa_value, charges FROM character_alternate_abilities WHERE id = {} AND aa_id = 637", c->CharacterID()));
			int orig_value = -1, orig_charges = 0;
			for (auto row : existing) { orig_value = Strings::ToInt(row[0]); orig_charges = Strings::ToInt(row[1]); }
			if (!fury) {
				rep.Check("Fury of Magic ability loaded", false);
			} else {
				rep.Info("Fury of Magic", orig_value < 0 ? "no row: a rank 19 row is added for the test" : fmt::format("own row rank {} raised to 19 for the test", orig_value));
				database.QueryDatabase(fmt::format("REPLACE INTO character_alternate_abilities (id, aa_id, aa_value, charges) VALUES ({}, 637, 19, 0)", c->CharacterID()));
				memset(&c->GetPP().aa_array[0], 0, sizeof(AA_Array) * MAX_PP_AA_ARRAY);
				database.LoadAlternateAdvancement(c);
				const uint32 pts = c->GetPP().aapoints;
				rep.Check("Fury 19 without a pure caster: dormant, not active", c->IsDormantAA(fury->id) && c->GetAAByAAID(fury->id) == 0,
					fmt::format("dormant {} rank {}", c->IsDormantAA(fury->id), c->GetAAByAAID(fury->id)));
				rep.Check("Fury rank 1 itself is usable by this trio (the trap the guard closes)", c->CanUseAlternateAdvancementRank(fury->first));
				const bool granted = c->GrantAlternateAdvancementAbility(fury->id, 1, true);
				c->PurchaseAlternateAdvancementRank(fury->first->id);
				auto after = database.QueryDatabase(fmt::format("SELECT aa_value FROM character_alternate_abilities WHERE id = {} AND aa_id = 637", c->CharacterID()));
				uint32 stored = 0;
				for (auto row : after) { stored = Strings::ToUnsignedInt(row[0]); }
				rep.Check("Fury dormant: grant refused", !granted);
				rep.Check("Fury dormant: purchase refused, stored rank 19 kept, no points spent", stored == 19 && c->GetPP().aapoints == pts,
					fmt::format("stored {} points {} -> {}", stored, pts, c->GetPP().aapoints));
				// a pure caster brings it back at rank 19
				ResetRepeatGuard(c);
				const uint32 cwe = static_cast<uint32>(CLR | GetPlayerClassBit(Class::Wizard) | GetPlayerClassBit(Class::Enchanter));
				TrioSwap(c, cwe, false);
				rep.Check("Fury 19 active again with a pure caster (CLR/WIZ/ENC)", c->GetAAByAAID(fury->id) == 19, fmt::format("rank {}", c->GetAAByAAID(fury->id)));
				ResetRepeatGuard(c);
				TrioSwap(c, start_bits, false);
				if (orig_value < 0) {
					database.QueryDatabase(fmt::format("DELETE FROM character_alternate_abilities WHERE id = {} AND aa_id = 637", c->CharacterID()));
				} else {
					database.QueryDatabase(fmt::format("REPLACE INTO character_alternate_abilities (id, aa_id, aa_value, charges) VALUES ({}, 637, {}, {})",
						c->CharacterID(), orig_value, orig_charges));
				}
				memset(&c->GetPP().aa_array[0], 0, sizeof(AA_Array) * MAX_PP_AA_ARRAY);
				database.LoadAlternateAdvancement(c);
				c->SaveAA();
				c->CalcBonuses();
				c->SendClearPlayerAA();
				c->SendAlternateAdvancementTable();
				c->SendAlternateAdvancementPoints();
				c->SendAlternateAdvancementStats();
				const auto fr = TakeFingerprint(c);
				rep.Check("Fury test cleaned up", fr.db_rows == fp1.db_rows && fr.db_sum == fp1.db_sum && c->GetPP().aapoints == fp1.aapoints,
					fmt::format("rows {} ranks {} points {}", fr.db_rows, fr.db_sum, c->GetPP().aapoints));
			}
		}

		// ---- 6d. Review m1 / m6 in CLR/WIZ/ENC (the WAR gear is unusable there)
		{
			const uint32 cwe = static_cast<uint32>(CLR | GetPlayerClassBit(Class::Wizard) | GetPlayerClassBit(Class::Enchanter));
			uint32 charm = 0;
			for (int id = 1; id < SPDAT_RECORDS && !charm; ++id) {
				if (IsValidSpell(id) && IsEffectInSpell(id, SE_Charm) && spells[id].classes[Class::Enchanter - 1] <= c->GetLevel() &&
					!c->GetInv().HasClickEffect(id)) {
					charm = id;
				}
			}
			if (charm) {
				rep.Check("charm of an absent class (ENC) breaks on swap (WAR/PAL/RNG)", !c->TrioKeepsCasterEffect(charm),
					fmt::format("{} ({})", spells[charm].name, charm));
			}
			ResetRepeatGuard(c);
			const bool ok = TrioSwap(c, cwe, false);
			rep.Check("swap to CLR/WIZ/ENC", ok && c->GetClassesBits() == cwe);
			if (charm) {
				rep.Check("charm kept when the new trio can cast it (CLR/WIZ/ENC)", c->TrioKeepsCasterEffect(charm));
			}
			// sympathetics only from usable weapons
			std::vector<uint16> syms;
			NmsAddItemSympathetics(c, syms);
			int usable_weapons = 0, unusable_weapons = 0;
			for (const int16 slot : {EQ::invslot::slotPrimary, EQ::invslot::slotSecondary, EQ::invslot::slotRange}) {
				const auto *inst = c->GetInv().GetItem(slot);
				if (!inst) { continue; }
				(inst->IsEquipable(c->GetBaseRace(), c->GetClassesBits()) && c->GetLevel() >= inst->GetItemRequiredLevel(true)) ? ++usable_weapons : ++unusable_weapons;
			}
			rep.Check("unusable weapons give no sympathetic", (int) syms.size() <= usable_weapons,
				fmt::format("{} sympathetics, {} usable / {} unusable weapons", syms.size(), usable_weapons, unusable_weapons));
			// focus: an unusable worn item's focus must not be counted
			int focus_items = 0, checked = 0, failed = 0;
			std::string detail;
			for (int16 slot = EQ::invslot::EQUIPMENT_BEGIN; slot <= EQ::invslot::EQUIPMENT_END && checked < 3; ++slot) {
				const auto *inst = c->GetInv().GetItem(slot);
				if (!inst || inst->IsEquipable(c->GetBaseRace(), c->GetClassesBits()) || !IsValidSpell(inst->GetItem()->Focus.Effect)) { continue; }
				++focus_items;
				const uint16 focus = inst->GetItem()->Focus.Effect;
				bool found = false;
				for (int i = 0; i < EFFECT_COUNT && !found; ++i) {
					const auto type = static_cast<focusType>(c->IsFocusEffect(focus, i));
					if (!type || c->CanFocusUseRandomEffectivenessByType(type)) { continue; }
					for (int sp = 1; sp < SPDAT_RECORDS && !found; ++sp) {
						if (!IsValidSpell(sp)) { continue; }
						const int64 item_value = c->CalcFocusEffect(type, focus, sp);
						if (item_value <= 0) { continue; }
						const int64 got = c->GetFocusEffectForTest(type, sp);
						found = true;
						++checked;
						if (got >= item_value) {
							detail += fmt::format("{}: type {} spell {} item {} got {}; ", inst->GetItem()->Name, (int) type, sp, item_value, got);
							++failed;
						}
					}
				}
			}
			if (checked == 0) {
				rep.Info("unusable worn focus", fmt::format("{} unusable worn item(s) with a focus, none applies to a non-random focus type", focus_items));
			} else {
				rep.Check("unusable worn items give no focus (value below the item's own)", failed == 0,
					failed ? detail : fmt::format("{} item focus(es) checked", checked));
			}
			ResetRepeatGuard(c);
			TrioSwap(c, start_bits, false);
			rep.Check("back to WAR/PAL/RNG after the CLR/WIZ/ENC checks", c->GetClassesBits() == start_bits);
		}

		// ---- 6e. Skills of absent classes come back unchanged (in memory and in character_skills, i.e. after a relog)
		{
			using EQ::skills::SkillType;
			const uint32 cwe = static_cast<uint32>(CLR | GetPlayerClassBit(Class::Wizard) | GetPlayerClassBit(Class::Enchanter));
			auto db_skill = [&](SkillType sk) -> int {
				auto r = database.QueryDatabase(fmt::format("SELECT value FROM character_skills WHERE id = {} AND skill_id = {}", c->CharacterID(), (int) sk));
				int v = -1;
				for (auto row : r) { v = Strings::ToInt(row[0]); }
				return v;
			};
			const std::vector<std::pair<SkillType, std::string>> cases = {
				{EQ::skills::SkillTracking, "Tracking (RNG)"}, {EQ::skills::SkillKick, "Kick (WAR)"}, {EQ::skills::SkillDualWield, "Dual Wield (WAR/RNG)"},
			};
			std::map<SkillType, uint16> orig, cap;
			for (auto &cs : cases) {
				orig[cs.first] = c->GetRawSkill(cs.first);
				cap[cs.first]  = c->GetHighestClassSkillCap(cs.first, c->GetLevel());
			}
			std::string auto_train;
			RuleManager::Instance()->GetRule("Custom:AutoTrainSkills", auto_train);
			auto round_trip = [&](const std::map<SkillType, uint16> &set, const std::string &tag, bool expect_cap_raise) {
				for (auto &kv : set) { c->SetSkill(kv.first, kv.second); }
				ResetRepeatGuard(c);
				TrioSwap(c, cwe, false);
				for (auto &cs : cases) {
					if (!set.count(cs.first)) { continue; }
					const uint16 want = set.at(cs.first);
					const bool absent = c->GetHighestClassSkillCap(cs.first, c->GetLevel()) == 0;
					rep.Check(fmt::format("skills {}: {} kept while its class is absent (memory + DB)", tag, cs.second),
						c->GetRawSkill(cs.first) == want && db_skill(cs.first) == want,
						fmt::format("set {} -> memory {} DB {} (absent in CLR/WIZ/ENC: {})", want, c->GetRawSkill(cs.first), db_skill(cs.first), absent));
				}
				ResetRepeatGuard(c);
				TrioSwap(c, start_bits, false);
				for (auto &cs : cases) {
					if (!set.count(cs.first)) { continue; }
					const uint16 want = expect_cap_raise ? std::max<uint16>(set.at(cs.first), cap[cs.first]) : set.at(cs.first);
					rep.Check(fmt::format("skills {}: {} back exactly", tag, cs.second),
						c->GetRawSkill(cs.first) == want && db_skill(cs.first) == want,
						fmt::format("set {} -> memory {} DB {} expected {}", set.at(cs.first), c->GetRawSkill(cs.first), db_skill(cs.first), want));
				}
			};
			// a) below the cap with AutoTrainSkills off: exact
			RuleManager::Instance()->SetRule("Custom:AutoTrainSkills", "false");
			round_trip({{EQ::skills::SkillTracking, 150}, {EQ::skills::SkillKick, 150}, {EQ::skills::SkillDualWield, 150}}, "below cap, AutoTrain off", false);
			RuleManager::Instance()->SetRule("Custom:AutoTrainSkills", auto_train.empty() ? "false" : auto_train);
			// b) above the cap (AA-raised, e.g. Tracking Mastery) with the server's AutoTrainSkills: exact
			round_trip({{EQ::skills::SkillTracking, static_cast<uint16>(cap[EQ::skills::SkillTracking] + 37)}}, "above cap", false);
			// c) below the cap with the server's AutoTrainSkills: on -> raised to the cap when the class returns (same as at
			//    every login and level-up, by design); off -> exact
			round_trip({{EQ::skills::SkillKick, 150}}, fmt::format("below cap, AutoTrain {}", auto_train), auto_train == "true");
			for (auto &kv : orig) { c->SetSkill(kv.first, kv.second); }
			bool restored = true;
			for (auto &kv : orig) { if (c->GetRawSkill(kv.first) != kv.second || db_skill(kv.first) != kv.second) { restored = false; } }
			rep.Check("skills test restored", restored);
		}

		// ---- 7. Timer ids stay bounded across 20 swaps through five trios
		{
			const uint32 trios[] = { // class bits
				WAR | CLR | RNG,
				static_cast<uint32>(CLR | GetPlayerClassBit(Class::Wizard) | GetPlayerClassBit(Class::Enchanter)),
				static_cast<uint32>(GetPlayerClassBit(Class::Monk) | GetPlayerClassBit(Class::Rogue) | GetPlayerClassBit(Class::Berserker)),
				static_cast<uint32>(GetPlayerClassBit(Class::ShadowKnight) | GetPlayerClassBit(Class::Necromancer) | GetPlayerClassBit(Class::Magician)),
				start_bits,
			};
			std::vector<std::string> trace;
			int max_id = 0, count_after_cycle = 0, count_end = 0;
			bool all_ok = true;
			for (int i = 0; i < 20; ++i) {
				ResetRepeatGuard(c);
				const uint32 t = trios[i % 5];
				if (!TrioSwap(c, t, false)) { all_ok = false; }
				const auto f = TakeFingerprint(c);
				max_id = std::max(max_id, f.timer_max);
				if (i == 4) { count_after_cycle = f.timers; }
				count_end = f.timers;
				trace.push_back(fmt::format("{}:{}/{}", i + 1, f.timers, f.timer_max));
			}
			rep.Check("20 swaps all succeeded", all_ok);
			rep.Check("timer ids stay under 100", max_id < 100, fmt::format("max id {}", max_id));
			rep.Check("timer ids don't grow after the first cycle", count_end <= count_after_cycle,
				fmt::format("after 5: {}, after 20: {}", count_after_cycle, count_end));
			rep.Info("timer ids per swap (count/max)", Strings::Implode(" ", trace));
			const auto f = TakeFingerprint(c);
			rep.Check("after 20 swaps: back at WAR/PAL/RNG", f.classes == start_bits);
			rep.Check("after 20 swaps: points unchanged", f.aapoints == fp1.aapoints, fmt::format("{} -> {}", fp1.aapoints, f.aapoints));
			const auto aa_d = MapDiff(AaAsInt(fp1.aa), AaAsInt(f.aa));
			rep.Check("after 20 swaps: AA ranks identical", aa_d.empty(), aa_d);
			rep.Check("after 20 swaps: AA rows identical", f.db_rows == fp1.db_rows && f.db_sum == fp1.db_sum);
			rep.Check("after 20 swaps: spellbook identical", f.book == fp1.book);
			const auto gd = MapDiff(fp1.gems, f.gems);
			rep.Check("after 20 swaps: PAL gem layout identical", gd.empty(), gd);
		}

		// ---- clean up the test cooldowns and buffs
		for (int tid : test_timers) {
			c->GetPTimers().Clear(&database, pTimerAAStart + tid);
		}
		if (clicky) { c->BuffFadeBySpellID(clicky); }
		if (pal_buff) { c->BuffFadeBySpellID(pal_buff); }
		for (const auto &kv : gem_stash) {
			if (kv.second.empty()) { c->DeleteBucket(TrioGemsKey(kv.first)); } else { c->SetBucket(TrioGemsKey(kv.first), kv.second); }
		}
		for (int g = 0; g < EQ::spells::SPELL_GEM_COUNT; ++g) {
			auto it = fp0.gems.find(g);
			if (it != fp0.gems.end()) {
				if (c->GetPP().mem_spells[g] != it->second) { c->MemSpell(static_cast<uint16>(it->second), g, true); }
			} else if (IsValidSpell(c->GetPP().mem_spells[g])) {
				c->UnmemSpell(g, true);
			}
		}
		ResetRepeatGuard(c);
		c->Save();

		CompareFingerprints(rep, "end vs start", fp0, TakeFingerprint(c), time(nullptr) - t0, false);
		rep.Line(rep.fail ? "FAIL" : "PASS", "SUMMARY", fmt::format("{} passed, {} failed, {} info", rep.pass, rep.fail, rep.info));
	}
}

void command_trio(Client *c, const Seperator *sep)
{
	const std::string sub = Strings::ToLower(sep->arg[1]);
	Client *t = c;
	if (c->GetTarget() && c->GetTarget()->IsClient()) {
		t = c->GetTarget()->CastToClient();
	}

	if (sub == "swap" || sub == "swapnz") {
		const uint32 bits = TrioParseClasses(sep->arg[2]);
		if (!bits) {
			c->Message(Chat::White, "Usage: #trio swap WAR/CLR/RNG (or a class bitmask)");
			return;
		}
		TrioSwap(t, bits, sub == "swap");
		return;
	}
	if (sub == "check") {
		const uint32 bits = TrioParseClasses(sep->arg[2]);
		const auto why = TrioRefusal(TrioGatherFacts(t), bits, t->GetClassesBits());
		c->Message(Chat::White, fmt::format("[Trio] {} -> {}: {}", TrioClassString(t->GetClassesBits()), TrioClassString(bits),
			why.empty() ? "allowed" : why).c_str());
		return;
	}
	if (sub == "info") {
		const auto f = TakeFingerprint(t);
		c->Message(Chat::White, fmt::format(
			"[Trio] {} {} ({}) aa_points {} active AAs {} AA rows {} (ranks {}) timer ids {} (max {}) running AA cooldowns {} book {} gems {} discs {} cursor {}",
			t->GetCleanName(), TrioClassString(f.classes), f.classes, f.aapoints, f.aa.size(), f.db_rows, f.db_sum, f.timers, f.timer_max,
			f.cooldowns.size(), f.book.size(), f.gems.size(), f.discs.size(), f.cursor).c_str());
		return;
	}
	if (sub == "snap" || sub == "cmp") {
		const std::string tag = sep->arg[2][0] ? sep->arg[2] : "default";
		const std::string key = "trio_snap_" + tag;
		if (sub == "snap") {
			t->SetBucket(key, FingerprintToJson(TakeFingerprint(t)));
			c->Message(Chat::White, fmt::format("[TrioTest] snapshot '{}' saved for {}", tag, t->GetCleanName()).c_str());
			LogInfo("[TrioTest] snapshot [{}] saved for [{}]", tag, t->GetCleanName());
			return;
		}
		Fingerprint a;
		int64 at = 0;
		if (!FingerprintFromJson(t->GetBucket(key), a, at)) {
			c->Message(Chat::Red, fmt::format("[TrioTest] no snapshot '{}'", tag).c_str());
			return;
		}
		Reporter rep{c};
		CompareFingerprints(rep, "cmp " + tag, a, TakeFingerprint(t), time(nullptr) - at, sep->arg[3][0] == 's');
		rep.Line(rep.fail ? "FAIL" : "PASS", "SUMMARY cmp " + tag, fmt::format("{} passed, {} failed, {} info", rep.pass, rep.fail, rep.info));
		return;
	}
	if (sub == "selftest") {
		if (t != c) {
			c->Message(Chat::Red, "[TrioTest] the self test runs on yourself only (clear your target).");
			return;
		}
		SelfTest(c);
		return;
	}
	c->Message(Chat::White, "Usage: #trio swap|swapnz WAR/CLR/RNG | check WAR/CLR/RNG | info | snap [tag] | cmp [tag] [strict] | selftest  (acts on your client target if any)");
}
