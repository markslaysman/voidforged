#include "../client.h"
#include "../command.h"
#include "../dynamic_items.h"
#include "../../common/rulesys.h"
#include "../../common/say_link.h"
#include "../../common/strings.h"
#include "../entity.h"

#include <algorithm>

// #reforge: pay platinum and Chronal Shards to replace one random line of a dynamic item, Diablo
// enchanting style. Each paid reforge offers two replacements; take one or keep the current line.
// Only one line per item can ever be reforged, and each reforge of the same item costs more.
namespace {
	constexpr float REFORGE_RANGE = 30.0f;

	struct ReforgeCost {
		uint64 platinum = 0;
		uint32 currency = 0;
	};

	// Tier N costs (2N - 1) x the base, so the price follows the rift income of the tiers that unlock it
	ReforgeCost GetReforgeCost(const DynamicItemDef &def, uint32 count)
	{
		const uint64 tier_mult = 2ull * std::max<uint8>(def.tier, 1) - 1;
		const uint64 pct       = std::min<uint64>(
			100ull + static_cast<uint64>(std::max(RuleI(Custom, ReforgeCostGrowthPct), 0)) * count,
			static_cast<uint64>(std::max(RuleI(Custom, ReforgeCostMaxPct), 100))
		);

		ReforgeCost cost;
		cost.platinum = static_cast<uint64>(std::max(RuleI(Custom, ReforgePlatBase), 0)) * tier_mult * pct / 100;
		cost.currency = static_cast<uint32>(static_cast<uint64>(std::max(RuleI(Custom, ReforgeCurrencyBase), 0)) * tier_mult * pct / 100);
		return cost;
	}

	std::string CostText(const ReforgeCost &cost)
	{
		return fmt::format("{} platinum and {} Chronal Shards", Strings::Commify(cost.platinum), Strings::Commify(cost.currency));
	}

	bool AtReforgeNPC(Client *c)
	{
		const int npc_id = RuleI(Custom, ReforgeNPCID);
		if (npc_id <= 0) {
			return true;
		}

		auto t = c->GetTarget();
		return t && t->IsNPC() && t->GetNPCTypeID() == static_cast<uint32>(npc_id) &&
			c->CalculateDistance(t) <= REFORGE_RANGE;
	}

	// Equipped items and the general inventory and its bags (not the cursor or the bank)
	bool IsReforgeSlot(int16 slot_id)
	{
		return (slot_id >= EQ::invslot::POSSESSIONS_BEGIN && slot_id < EQ::invslot::slotCursor) ||
			(slot_id >= EQ::invbag::GENERAL_BAGS_BEGIN && slot_id <= EQ::invbag::GENERAL_BAGS_END);
	}

	EQ::ItemInstance *GetReforgeItem(Client *c, int16 slot_id)
	{
		if (!IsReforgeSlot(slot_id)) {
			return nullptr;
		}

		auto inst = c->GetInv().GetItem(slot_id);
		return inst && DynamicItemsManager::Instance()->IsDynamicItem(inst->GetID()) ? inst : nullptr;
	}

	void SaveReforgedItem(Client *c, int16 slot_id, EQ::ItemInstance *inst)
	{
		database.SaveInventory(c->CharacterID(), inst, slot_id);
		c->SendItemPacket(slot_id, inst, ItemPacketTrade);
		c->CalcBonuses();
	}

	// The line of this item that's reforged now (or the seed's original line, if kept so far)
	EQ::eDynamicAffixID CurrentAffix(const DynamicEnchant &e)
	{
		return e.to != EQ::AFFIX_NONE ? e.to : e.from;
	}

	std::string DataField(std::string s)
	{
		std::replace(s.begin(), s.end(), '|', '/');
		std::replace(s.begin(), s.end(), ',', ';');
		return s;
	}

	// #reforge data: what the reforge window of a client add-on (Hailstone's dynitems) shows, as tagged chat lines the
	// add-on reads and hides, like #dyninfo data. A field never holds '|' (nor a name ','):
	// DYNDATA|reforge|begin|<here>|<shards>|<platinum>|<artificer>
	//     here: 1 when paying and choosing work now (the Artificer targeted and close, or no Artificer needed);
	//     shards: the player's Chronal Shards; platinum: the money carried, in whole platinum; artificer: the NPC's
	//     name when it is in this zone (for the add-on to check the target itself), else empty
	// DYNDATA|raffix|<affix>|<label>|<is %>                  each affix on the lines below
	// DYNDATA|ritem|<slot>|<item id>|<icon>|<name>|<worn>|<tier>|<count>|<platinum>|<shards>|<locked>|<lines>|<offer from>|<options>|<pool>
	//     count: reforges paid for so far; platinum / shards: the next one's cost; locked: the affix that is the only
	//     line reforgeable from now on (0: any random line); lines: <affix>:<value>:<guaranteed>:<reforged>:<low>:<high>,
	//     comma separated, in #reforge's line order (#reforge <slot> <n> pays for line n); offer from: the affix a
	//     paid reforge is waiting on (0: none), options: its choices as <affix>:<value>:<low>:<high> (take 1, 2 ..);
	//     pool: <affix>:<weight>:<low>:<high>, every random affix a reforge of this item could offer before the
	//     item's other lines are left out
	// DYNDATA|reforge|end
	void SendReforgeData(Client *c)
	{
		auto mgr = DynamicItemsManager::Instance();

		struct Entry {
			int16                         slot_id;
			const EQ::ItemInstance       *inst;
			const DynamicItemDef         *def;
		};
		std::vector<Entry> entries;
		auto add = [&](int16 slot_id) {
			auto inst = GetReforgeItem(c, slot_id);
			const auto def = inst ? mgr->GetItem(inst->GetUnscaledItem()->ID) : nullptr;
			if (def) {
				entries.push_back({ slot_id, inst, def });
			}
		};
		for (int16 slot_id = EQ::invslot::POSSESSIONS_BEGIN; slot_id < EQ::invslot::slotCursor; ++slot_id) {
			add(slot_id);
		}
		for (int16 slot_id = EQ::invbag::GENERAL_BAGS_BEGIN; slot_id <= EQ::invbag::GENERAL_BAGS_END; ++slot_id) {
			add(slot_id);
		}

		std::string artificer;
		if (const int npc_id = RuleI(Custom, ReforgeNPCID); npc_id > 0) {
			if (auto npc = entity_list.GetNPCByNPCTypeID(static_cast<uint32>(npc_id))) {
				artificer = npc->GetCleanName();
			}
		}

		const auto currency_id = static_cast<uint32>(RuleI(Custom, ReforgeCurrencyID));
		c->Message(Chat::White, "%s", fmt::format(
			"DYNDATA|reforge|begin|{}|{}|{}|{}",
			AtReforgeNPC(c) ? 1 : 0,
			c->GetAlternateCurrencyValue(currency_id),
			c->GetCarriedMoney() / 1000,
			DataField(artificer)
		).c_str());

		struct Item {
			const Entry             *e;
			std::vector<RolledAffix> lines;
			EQ::eDynamicAffixID      offer_from = EQ::AFFIX_NONE;
			std::vector<RolledAffix> options;
			std::vector<ReforgeCandidate> pool;
		};
		std::vector<Item> items;
		std::vector<EQ::eDynamicAffixID> affixes;
		auto note = [&](EQ::eDynamicAffixID a) {
			if (std::find(affixes.begin(), affixes.end(), a) == affixes.end()) {
				affixes.push_back(a);
			}
		};
		for (const auto &e : entries) {
			Item it{ &e, mgr->Roll(*e.inst) };
			uint64 seed = 0;
			if (DynamicItemsManager::GetReforgeOffer(*e.inst, it.offer_from, seed)) {
				it.options = mgr->GetReforgeOptions(*e.inst, it.offer_from, seed);
			}
			if (const auto pool = mgr->GetClassPool(e.def->class_id)) {
				std::vector<DynamicAffixDef> current;
				for (const auto &line : *pool) {
					if (line.IsCurrent()) {
						current.push_back(line);
					}
				}
				it.pool = ReforgePool(*e.def, current, e.inst->GetUnscaledItem()->Slots);
			}
			for (const auto &l : it.lines) note(l.affix);
			for (const auto &l : it.options) note(l.affix);
			for (const auto &l : it.pool) note(l.affix);
			items.push_back(std::move(it));
		}

		std::sort(affixes.begin(), affixes.end());
		for (const auto affix : affixes) {
			std::string name   = DynamicItemsManager::AffixName(affix);
			const bool  is_pct = name.size() > 2 && name.ends_with(" %");
			if (is_pct) {
				name.resize(name.size() - 2);
			}
			c->Message(Chat::White, "%s", fmt::format("DYNDATA|raffix|{}|{}|{}", static_cast<int>(affix), DataField(name), is_pct ? 1 : 0).c_str());
		}

		for (const auto &it : items) {
			const auto &e      = *it.e;
			const auto  ench   = DynamicItemsManager::GetEnchant(*e.inst);
			const auto  cost   = GetReforgeCost(*e.def, ench.count);
			const auto  locked = ench.from != EQ::AFFIX_NONE ? CurrentAffix(ench) : EQ::AFFIX_NONE;

			std::vector<std::string> lines, options, pool;
			for (const auto &l : it.lines) {
				lines.push_back(fmt::format("{}:{}:{}:{}:{}:{}", static_cast<int>(l.affix), l.value, l.guaranteed ? 1 : 0, l.reforged ? 1 : 0, l.low, l.high));
			}
			for (const auto &l : it.options) {
				options.push_back(fmt::format("{}:{}:{}:{}", static_cast<int>(l.affix), l.value, l.low, l.high));
			}
			for (const auto &l : it.pool) {
				pool.push_back(fmt::format("{}:{}:{}:{}", static_cast<int>(l.affix), l.weight, l.low, l.high));
			}

			const auto item = e.inst->GetItem();
			c->Message(Chat::White, "%s", fmt::format(
				"DYNDATA|ritem|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}",
				e.slot_id,
				e.inst->GetID(),
				item->Icon,
				DataField(item->Name),
				e.slot_id <= EQ::invslot::EQUIPMENT_END ? 1 : 0,
				e.def->tier,
				ench.count,
				cost.platinum,
				cost.currency,
				static_cast<int>(locked),
				Strings::Join(lines, ","),
				static_cast<int>(it.offer_from),
				Strings::Join(options, ","),
				Strings::Join(pool, ",")
			).c_str());
		}

		c->Message(Chat::White, "DYNDATA|reforge|end");
	}

	void ListItems(Client *c)
	{
		auto mgr   = DynamicItemsManager::Instance();
		int  found = 0;
		auto list  = [&](int16 slot_id) {
			auto inst = GetReforgeItem(c, slot_id);
			if (!inst) {
				return;
			}

			const auto def = mgr->GetItem(inst->GetUnscaledItem()->ID);
			const auto e   = DynamicItemsManager::GetEnchant(*inst);
			c->Message(
				Chat::White,
				"%s",
				fmt::format(
					"{} {} (Tier {}{})",
					Saylink::Create(fmt::format("#reforge {}", slot_id), true, "Reforge"),
					inst->GetItem()->Name,
					def ? def->tier : 0,
					e.count ? fmt::format(", reforged {}x", e.count) : ""
				).c_str()
			);
			found++;
		};

		for (int16 slot_id = EQ::invslot::POSSESSIONS_BEGIN; slot_id < EQ::invslot::slotCursor; ++slot_id) {
			list(slot_id);
		}

		for (int16 slot_id = EQ::invbag::GENERAL_BAGS_BEGIN; slot_id <= EQ::invbag::GENERAL_BAGS_END; ++slot_id) {
			list(slot_id);
		}

		if (!found) {
			c->Message(Chat::White, "You aren't carrying any dynamic items. Equip them or put them in your bags (not the bank).");
		}
	}

	void ShowOffer(Client *c, int16 slot_id, const EQ::ItemInstance &inst, EQ::eDynamicAffixID from, uint64 seed)
	{
		auto       mgr     = DynamicItemsManager::Instance();
		const auto e       = DynamicItemsManager::GetEnchant(inst);
		const auto current = e.from == from ? CurrentAffix(e) : from;
		const auto options = mgr->GetReforgeOptions(inst, from, seed);

		c->Message(Chat::Yellow, "%s", fmt::format("Reforging {}: choose one.", inst.GetItem()->Name).c_str());
		for (const auto &line : mgr->Roll(inst)) {
			if (line.affix == current) {
				c->Message(
					Chat::White,
					"%s",
					fmt::format("{} {} (current)", Saylink::Create(fmt::format("#reforge {} keep", slot_id), true, "Keep"), DynamicItemsManager::FormatLine(line)).c_str()
				);
			}
		}

		for (size_t i = 0; i < options.size(); ++i) {
			c->Message(
				Chat::White,
				"%s",
				fmt::format("{} {}", Saylink::Create(fmt::format("#reforge {} take {}", slot_id, i + 1), true, "Take"), DynamicItemsManager::FormatLine(options[i])).c_str()
			);
		}
	}

	void ShowItem(Client *c, int16 slot_id, const EQ::ItemInstance &inst)
	{
		auto       mgr = DynamicItemsManager::Instance();
		const auto def = mgr->GetItem(inst.GetUnscaledItem()->ID);
		if (!def) {
			return;
		}

		EQ::eDynamicAffixID from = EQ::AFFIX_NONE;
		uint64              seed = 0;
		if (DynamicItemsManager::GetReforgeOffer(inst, from, seed)) {
			ShowOffer(c, slot_id, inst, from, seed);
			return;
		}

		const auto e      = DynamicItemsManager::GetEnchant(inst);
		const auto locked = e.from != EQ::AFFIX_NONE ? CurrentAffix(e) : EQ::AFFIX_NONE;
		const auto rolled = mgr->Roll(inst);

		c->Message(
			Chat::Yellow,
			"%s",
			fmt::format("{}: the next reforge costs {}.", inst.GetItem()->Name, CostText(GetReforgeCost(*def, e.count))).c_str()
		);

		for (size_t i = 0; i < rolled.size(); ++i) {
			const auto &line     = rolled[i];
			const bool  can      = !line.guaranteed && (locked == EQ::AFFIX_NONE || line.affix == locked);
			const auto  link     = can ? Saylink::Create(fmt::format("#reforge {} {}", slot_id, i + 1), true, "Reforge") + " " : std::string();
			c->Message(
				Chat::White,
				"%s",
				fmt::format("{}{}{}", link, DynamicItemsManager::FormatLine(line), line.reforged ? " (reforged)" : "").c_str()
			);
		}

		c->Message(
			Chat::White,
			locked == EQ::AFFIX_NONE
				? "Only random (*) lines can be reforged, and once you reforge one, it's the only line on this item that can be reforged again."
				: "Only the line reforged before can be reforged on this item."
		);
	}

	// quiet (the add-on's window): on success, the window's data instead of the offer in chat
	void PayForReforge(Client *c, int16 slot_id, EQ::ItemInstance *inst, uint32 line_number, bool quiet)
	{
		auto       mgr = DynamicItemsManager::Instance();
		const auto def = mgr->GetItem(inst->GetUnscaledItem()->ID);
		if (!def) {
			return;
		}

		EQ::eDynamicAffixID pending_from = EQ::AFFIX_NONE;
		uint64              pending_seed = 0;
		if (DynamicItemsManager::GetReforgeOffer(*inst, pending_from, pending_seed)) {
			c->Message(Chat::Red, "Take one of the choices you already paid for, or keep the current line, first.");
			ShowOffer(c, slot_id, *inst, pending_from, pending_seed);
			return;
		}

		const auto rolled = mgr->Roll(*inst);
		if (line_number < 1 || line_number > rolled.size() || rolled[line_number - 1].guaranteed) {
			c->Message(Chat::Red, "That line can't be reforged.");
			return;
		}

		auto       e    = DynamicItemsManager::GetEnchant(*inst);
		const auto line = rolled[line_number - 1];
		if (e.from != EQ::AFFIX_NONE && line.affix != CurrentAffix(e)) {
			c->Message(Chat::Red, "Only the line reforged before can be reforged on this item.");
			return;
		}

		const auto cost        = GetReforgeCost(*def, e.count);
		const auto currency_id = static_cast<uint32>(RuleI(Custom, ReforgeCurrencyID));
		if (c->GetAlternateCurrencyValue(currency_id) < cost.currency) {
			c->Message(Chat::Red, "%s", fmt::format("You need {} to reforge this.", CostText(cost)).c_str());
			return;
		}

		if (!c->TakeMoneyFromPP(cost.platinum * 1000, true)) {
			c->Message(Chat::Red, "%s", fmt::format("You need {} to reforge this.", CostText(cost)).c_str());
			return;
		}

		if (cost.currency) {
			c->AddAlternateCurrencyValue(currency_id, -static_cast<int>(cost.currency));
		}

		// The line is locked from the first paid reforge on, even if the current line is kept
		if (e.from == EQ::AFFIX_NONE) {
			e.from = line.affix;
		}
		e.count++;

		DynamicItemsManager::SetEnchant(*inst, e);
		DynamicItemsManager::SetReforgeOffer(*inst, e.from, GenerateNewItemSeed());
		SaveReforgedItem(c, slot_id, inst);

		LogInfo(
			"[{}] paid [{}] platinum and [{}] currency [{}] to reforge [{}] on [{}] (slot [{}], reforge [{}])",
			c->GetCleanName(), cost.platinum, cost.currency, currency_id, DynamicItemsManager::AffixCode(line.affix),
			inst->GetItem()->Name, slot_id, e.count
		);

		if (quiet) {
			SendReforgeData(c);
			return;
		}

		EQ::eDynamicAffixID from = EQ::AFFIX_NONE;
		uint64              seed = 0;
		DynamicItemsManager::GetReforgeOffer(*inst, from, seed);
		ShowOffer(c, slot_id, *inst, from, seed);
	}

	void Choose(Client *c, int16 slot_id, EQ::ItemInstance *inst, uint32 choice, bool quiet)
	{
		auto                mgr  = DynamicItemsManager::Instance();
		EQ::eDynamicAffixID from = EQ::AFFIX_NONE;
		uint64              seed = 0;
		if (!DynamicItemsManager::GetReforgeOffer(*inst, from, seed)) {
			c->Message(Chat::Red, "There's no reforge waiting on that item.");
			return;
		}

		if (choice > 0) {
			const auto options = mgr->GetReforgeOptions(*inst, from, seed);
			if (choice > options.size()) {
				c->Message(Chat::Red, "There's no such choice.");
				return;
			}

			auto e = DynamicItemsManager::GetEnchant(*inst);
			e.from = from;
			e.to   = options[choice - 1].affix;
			e.seed = seed;
			DynamicItemsManager::ClearReforgeOffer(*inst);
			DynamicItemsManager::SetEnchant(*inst, e); // rebuilds the item's stats
		}
		else {
			DynamicItemsManager::ClearReforgeOffer(*inst);
		}

		SaveReforgedItem(c, slot_id, inst);
		if (quiet) {
			SendReforgeData(c);
			return;
		}
		mgr->SendSummary(c, *inst);
	}
}

void command_reforge(Client *c, const Seperator *sep)
{
	if (sep->argnum == 0) {
		ListItems(c);
		return;
	}

	if (!strcasecmp(sep->arg[1], "data")) {
		SendReforgeData(c);
		return;
	}

	if (!sep->IsNumber(1)) {
		c->Message(Chat::White, "Usage: #reforge - list your dynamic items | #reforge [slot] - an item's lines and cost | #reforge [slot] [line] - pay to reforge a line | #reforge [slot] take [1-2] / keep");
		return;
	}

	const auto slot_id = static_cast<int16>(Strings::ToInt(sep->arg[1]));
	auto       inst    = GetReforgeItem(c, slot_id);
	if (!inst) {
		c->Message(Chat::Red, "There's no dynamic item in that slot. Type #reforge to list them.");
		return;
	}

	if (sep->argnum == 1) {
		ShowItem(c, slot_id, *inst);
		return;
	}

	// A trailing "quiet" (the add-on's window): the window's data after it, instead of the chat lines
	const bool quiet = sep->argnum >= 3 && !strcasecmp(sep->arg[sep->argnum], "quiet");

	// Looking is free anywhere; paying and choosing happen at the Artificer
	if (!AtReforgeNPC(c)) {
		c->Message(Chat::Red, "Target the Chronal Artificer in The Void, and stand close, to reforge.");
		return;
	}

	if (!strcasecmp(sep->arg[2], "keep")) {
		Choose(c, slot_id, inst, 0, quiet);
		return;
	}

	if (!strcasecmp(sep->arg[2], "take") && sep->IsNumber(3) && Strings::ToInt(sep->arg[3]) >= 1) {
		Choose(c, slot_id, inst, static_cast<uint32>(Strings::ToInt(sep->arg[3])), quiet);
		return;
	}

	if (sep->IsNumber(2)) {
		PayForReforge(c, slot_id, inst, static_cast<uint32>(std::max(Strings::ToInt(sep->arg[2]), 0)), quiet);
		return;
	}

	c->Message(Chat::White, "Usage: #reforge [slot] [line] | #reforge [slot] take [1-2] | #reforge [slot] keep");
}
