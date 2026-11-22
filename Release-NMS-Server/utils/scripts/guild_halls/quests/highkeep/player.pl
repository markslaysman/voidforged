# highkeep player script: guild hall commands (place provisioner, decor). Only acts in a guild's own hall (version 60); open-world highkeep is untouched.
# Deploy to: quests/highkeep/player.pl. Logic: plugins/guild_halls.pl.

sub EVENT_SAY {
	return if $instanceversion != 60;
	return if plugin::GuildHallPlaceAmenity($client, $text);
	return if plugin::GuildDecorCommand($client, $text);
	plugin::GuildTrophyCommand($client, $text);
}
