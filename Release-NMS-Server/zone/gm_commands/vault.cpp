#include "../client.h"
#include "../nms_vault.h"
#include "../nms_loot_offers.h"
#include "../../common/eq_packet.h"
#include "../../common/eq_packet_structs.h"

void command_vault_page(Client *c, const Seperator *sep)
{
	int page = 1;
	if (sep->IsNumber(1)) {
		page = Strings::ToInt(sep->arg[1]);
	}
	NmsVaultHandlePage(c, page);
}

void command_vault_deposit(Client *c, const Seperator *sep)
{
	if (!sep->IsNumber(1)) {
		c->Message(Chat::White, "Usage: #vault_deposit [slot]");
		return;
	}
	NmsVaultHandleDeposit(c, Strings::ToInt(sep->arg[1]));
}

void command_vault_withdraw(Client *c, const Seperator *sep)
{
	if (!sep->IsNumber(1)) {
		c->Message(Chat::White, "Usage: #vault_withdraw [slot] [1]");
		return;
	}
	const int quantity = sep->IsNumber(2) ? Strings::ToInt(sep->arg[2]) : 0;
	NmsVaultHandleWithdraw(c, Strings::ToInt(sep->arg[1]), quantity);
}

void command_vault_bank(Client *c, const Seperator *sep)
{
	(void) sep;
	NmsVaultHandleBank(c);
}

void command_vault_merchant(Client *c, const Seperator *sep)
{
	(void) sep;
	NmsVaultHandleMerchant(c);
}

void command_vault_deposit_bagitem_specific(Client *c, const Seperator *sep)
{
	if (!sep->IsNumber(1) || !sep->IsNumber(2)) {
		c->Message(Chat::White, "Usage: #vault_deposit_bagitem_specific [slot] [bagslot]");
		return;
	}
	// The add-ons count a bag's slots from 0, the vault from 1
	NmsVaultHandleDepositBagItem(c, Strings::ToInt(sep->arg[1]), Strings::ToInt(sep->arg[2]) + 1);
}

void command_vault_withdraw_bagitem(Client *c, const Seperator *sep)
{
	if (!sep->IsNumber(1) || !sep->IsNumber(2)) {
		c->Message(Chat::White, "Usage: #vault_withdraw_bagitem [slot] [bagslot] [1]");
		return;
	}
	const int quantity = sep->IsNumber(3) ? Strings::ToInt(sep->arg[3]) : 0;
	NmsVaultHandleWithdrawBagItem(c, Strings::ToInt(sep->arg[1]), Strings::ToInt(sep->arg[2]) + 1, quantity);
}

void command_nmsloot_decide(Client *c, const Seperator *sep)
{
	if (!sep->IsNumber(1) || !sep->IsNumber(2)) {
		c->Message(Chat::White, "Usage: #nmsloot_decide [offer_id] [action 1-7 or 9] [pass_to]");
		return;
	}

	NmsLootDecision_Struct decision{};
	decision.offer_id = Strings::ToUnsignedInt(sep->arg[1]);
	decision.action = static_cast<uint8>(Strings::ToUnsignedInt(sep->arg[2]));
	if (sep->arg[3] && sep->arg[3][0]) {
		strn0cpy(decision.name, sep->arg[3], sizeof(decision.name));
	}

	auto app = new EQApplicationPacket(OP_NmsLootDecision, sizeof(NmsLootDecision_Struct));
	memcpy(app->pBuffer, &decision, sizeof(decision));
	NmsLootOfferHandleDecision(c, app);
	safe_delete(app);
}

// What Vault Resonance carries (the stats window can't show it). "#vaultres" lists it for the player;
// "#vaultres data [request_id]" sends the same as VAULTRES| lines for an add-on (NmsVaultResonanceData).
void command_vaultres(Client *c, const Seperator *sep)
{
	if (strcasecmp(sep->arg[1], "data") != 0) {
		NmsVaultResonanceReport(c);
		return;
	}
	if (sep->arg[3][0]) {
		c->Message(Chat::White, "Usage: #vaultres data [request_id]");
		return;
	}
	// Strict unsigned decimal, optional (0 for a manual request); no signed conversion or overflow.
	uint64 request_id = 0;
	for (const char *p = sep->arg[2]; *p; ++p) {
		if (*p < '0' || *p > '9') {
			c->Message(Chat::White, "Usage: #vaultres data [request_id]");
			return;
		}
		request_id = request_id * 10 + static_cast<uint64>(*p - '0');
		if (request_id > 0xffffffffULL) {
			c->Message(Chat::White, "Usage: #vaultres data [request_id]");
			return;
		}
	}
	NmsVaultResonanceData(c, static_cast<uint32>(request_id));
}
