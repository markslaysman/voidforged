# Hall Doorman (guild hall, version 60): the way out, back to the Bazaar beside the Guild Hall Porter, and to The Void
# once the guild buys that amenity. Also spawns the guild's amenity NPCs (plugin::GuildHallAmenitiesSpawn).
# Deploy to: quests/highpasskeep/Hall_Doorman.pl   (npc_types.id 1200123). Always answers, so nobody is ever stuck.

sub EVENT_SPAWN {
	quest::settimer("amenities", 5);
}

sub EVENT_TIMER {
	if ($timer eq "amenities") {
		quest::stoptimer("amenities");
		quest::settimer("amenities", 30);
		plugin::GuildHallAmenitiesSpawn($instanceid);
	}
}

sub EVENT_SAY {
	if ($text =~ /hail/i) {
		my $void = plugin::GuildHasAmenity($client->GuildID(), 'void')
			? " [" . quest::silent_saylink("go to The Void") . "]" : "";
		plugin::NPCTell("Leaving already? [" . quest::silent_saylink("return to the Bazaar") . "]$void");
	} elsif ($text =~ /^return to the bazaar$/i) {
		$client->MovePC(151, -135.00, -790.00, 3.75, 128.00);
	} elsif ($text =~ /^go to the void$/i) {
		plugin::NPCTell("Your guild has no way to The Void yet.") if !plugin::GuildHallToVoid($client);
	}
}
