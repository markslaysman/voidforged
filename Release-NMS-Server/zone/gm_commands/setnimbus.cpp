#include "../client.h"
#include "../command.h"
#include "../../common/strings.h"

// #setnimbus [on|off|1-5|auto]: show or hide your own full armor set nimbus (armor_set_nimbus table), or pick a
// lower tier's nimbus of your set's class (2026-11-30). Saved per character.
void command_setnimbus(Client *c, const Seperator *sep)
{
	const std::string arg = Strings::ToLower(sep->arg[1]);

	if (arg == "on" || arg == "off") {
		c->SetSetNimbusHidden(arg == "off");
		c->Message(
			Chat::White,
			arg == "off" ? "Your armor set nimbus is now hidden." : "Your armor set nimbus is now shown while a tier set has its full bonus."
		);
		return;
	}

	if (arg == "auto" || arg == "0") {
		c->SetSetNimbusTier(0);
		c->Message(Chat::White, "Your armor set nimbus now matches the tier of the set you wear.");
		return;
	}

	if (arg.size() == 1 && arg[0] >= '1' && arg[0] <= '5') {
		const int tier = arg[0] - '0';
		c->SetSetNimbusTier(tier);
		c->Message(
			Chat::White,
			fmt::format(
				"Your armor set nimbus will show tier {}. It needs your own class's full set of tier {} or higher; "
				"in a lower tier set it shows that set's tier.", tier, tier
			).c_str()
		);
		return;
	}

	const int picked = c->GetSetNimbusTier();
	c->Message(
		Chat::White,
		fmt::format(
			"Your armor set nimbus is {}, {}. Usage: #setnimbus [on|off|1-5|auto]",
			c->IsSetNimbusHidden() ? "hidden" : "shown",
			picked > 0 ? fmt::format("tier {} picked", picked) : std::string("matching your set's tier")
		).c_str()
	);
}
