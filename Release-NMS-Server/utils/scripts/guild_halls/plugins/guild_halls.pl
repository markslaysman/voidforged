# Guild halls, phase 1: Infamy, the guild treasury and the T1 hall. See docs/guild_halls/GUILD_HALLS.md.
#
# Off until a GM turns it on at the Guild Steward in the Bazaar (data bucket guild_halls_enabled = 1).
# While off, only GM accounts earn Infamy, see guild messages, or get served by the Steward and the
# porter, so it can be tested without players seeing anything.
#
# Called from global_npc.pl (EVENT_DEATH_COMPLETE), global_player.pl (EVENT_LEVEL_UP) and
# raid_portal.pl (RaidPortalDeath). Tables: nms_guild_* (sql/2026_11_13_01_guild_halls_phase1.sql).

my $GH_ENABLED_KEY      = 'guild_halls_enabled';
my $GH_GM_STATUS        = 80;      # accounts at or above this count as GMs while the switch is off
my $GH_RIFT_GUARDIAN    = 1200001; # Rift_Guardian
my $GH_RIFT_DIVISOR     = 10;      # rift clear: tier / 10 Infamy per guild member (at least 1)
my $GH_RAID_PER_TIER    = 25;      # raid portal boss: 25 x raid tier per guild member
my $GH_RAID_VERSION     = 50;      # raid portal instances; their bosses pay through raid_portal.pl
my $GH_FIRST_KILL_MULT  = 5;       # a guild's first kill of a boss pays 5x, once per boss
my $GH_MAX_LEVEL_INFAMY = 100;     # a member reaching Character:MaxLevel, once per character
my $GH_BOSS_LOCKOUT     = 1800;    # multi-phase bosses: one award per boss per zone copy per 30 minutes

# Open-world raid bosses pay by era (nms_guild_infamy_bosses.era = zone.expansion)
my %GH_ERA_INFAMY = (0 => 10, 1 => 15, 2 => 20, 3 => 25, 4 => 30);

# Hall tiers that can be bought, and where each hall is: a private instance per guild of that zone's guild
# hall version. Members arrive outside the keep, between its two front doors (x -70), facing them (heading 384);
# z is a little above the ground there so they settle onto it. T1 is Highkeep's third floor (sql/2026_11_13_03_highkeep_hall.sql); T2-T5 are not built yet.
my %GH_HALL_TIERS = (
	1 => { infamy => 1000, platinum => 250000, name => 'the High Keep hall',
		zone => 'highkeep', zone_id => 6, version => 60, x => -45, y => -9, z => 18, h => 384 },
);
# The T1 hall in its own zone: highpasskeep (412), High Keep with its decorations stripped from the client files
# (sql/2026_11_20_01_highpasskeep_hall.sql). GMs (status 80+) go there now, to test on a client that has the files;
# set $GH_HALL_412_LIVE to 1 once the files ship in a client patch, and everyone goes there.
my $GH_HALL_412_LIVE = 0;
my $GH_HALL_412 = { zone => 'highpasskeep', zone_id => 412, version => 60,
	x => -45, y => -9, z => 18, h => 384 };
my $GH_HALL_SECONDS = 90 * 86400;   # a hall instance lives 90 days, renewed every time a member enters

# No levitation (owner 2026-11-13: no Spirit of Eagle). Guild Hall Mystic buff tiers, bought in order at the Steward (needs a hall). Hailing the Mystic applies every
# spell of the guild's tier to the member and their pet, at normal duration, with normal stacking rules.
my %GH_BUFF_TIERS = (
	1 => { infamy => 2500,  platinum => 100000,
		spells => [3692, 168, 174, 172, 356, 278] },          # Temperance, Talisman of Altuna, Clarity, Swift Like the Wind, Shield of Thorns, Spirit of Wolf
	2 => { infamy => 7500,  platinum => 250000,
		spells => [1447, 1585, 1693, 1709, 1560, 278] },      # Aegolism, Talisman of Kragg, Clarity II, Wondrous Rapidity, Shield of Blades, Spirit of Wolf
	3 => { infamy => 15000, platinum => 500000,
		spells => [3467, 1432, 1410, 1710, 3198, 278] },      # Virtue, Focus of Spirit, Gift of Brilliance, Visions of Grandeur, Flameshield of Ro, Spirit of Wolf
	4 => { infamy => 30000, platinum => 1000000,
		spells => [3467, 3235, 3360, 3240, 3486, 3234, 278] }, # Virtue, Focus of Soul, Voice of Quellious, Speed of Vallon, Maelstrom of Ro, Protection of the Nine, Spirit of Wolf
	5 => { infamy => 50000, platinum => 2000000,
		spells => [5257, 3235, 5513, 5507, 5358, 3463, 3417, 278] }, # Conviction, Focus of Soul, Clairvoyance, Speed of Salik, Nettle Shield, Ferocity, Spirit of the Predator, Spirit of Wolf
);
my $GH_BUFF_UNLOCK = 'buffs';

# Hall amenities, one level each, bought by the leader at the Steward (nms_guild_unlocks.unlock_id = the key).
# Draft prices from docs/guild_halls/GUILD_HALLS.md. The Hall Doorman checks every 30 seconds and spawns what the
# guild owns (GuildHallAmenitiesSpawn); the Void way is an option on the Doorman itself.
my %GH_AMENITIES = (
	void     => { order => 1, min_tier => 1, infamy => 1500, platinum => 100000,
		name => 'the way to The Void', desc => 'the Hall Doorman also sends members to The Void' },
	merchant => { order => 2, min_tier => 1, infamy => 2000, platinum => 100000,
		name => 'a Hall Provisioner', desc => 'a merchant with food, drink and spell reagents' },
);
# Amenity NPCs and where they stand in the T1 hall by default (out front, at the end of the line of hall NPCs west
# of the arrival point). The leader can move one: /say "place <word>" in the hall saves their own spot (GuildHallPlaceAmenity).
my %GH_AMENITY_SPAWNS = (
	merchant => { npc => 1200125, word => 'provisioner', x => -30, y => 21, z => 18, h => 384 },
);
my $GH_HALL_VERSION = 60;   # every hall zone uses this version
my $GH_VOID = { zone_id => 459, x => 25.33, y => 78.03, z => 1.21, h => 241.75 };   # rift_config.lua hub

my %gh_bosses;          # npc id => era, loaded once per zone process
my $gh_bosses_loaded = 0;

sub GuildHallsEnabled {
	return quest::get_data($GH_ENABLED_KEY) eq '1';
}

sub GuildHallsSetEnabled {
	my $on = shift;
	quest::set_data($GH_ENABLED_KEY, $on ? '1' : '0');
}

# perlbind only accepts an integer argument from an integer scalar
sub GuildHallsInt {
	return sprintf("%d", shift) + 0;
}

# A message to the guild, everywhere in the world. While the switch is off only GMs see it.
sub GuildHallsTell {
	my ($guild_id, $message) = @_;
	my $min_status = plugin::GuildHallsEnabled() ? 0 : $GH_GM_STATUS;
	quest::gmsay($message, 15, 1, plugin::GuildHallsInt($guild_id), plugin::GuildHallsInt($min_status));
}

# Whether this client may use guild hall features right now
sub GuildHallsServes {
	my $client = shift;
	return plugin::GuildHallsEnabled() || $client->Admin() >= $GH_GM_STATUS;
}

sub GuildHallsDB {
	return plugin::LoadMysqlServer();
}

# The guild's row: (infamy, treasury, hall_tier), zeros when it has none yet
sub GuildHallsGetGuild {
	my ($dbh, $guild_id) = @_;
	my $row = $dbh->selectrow_arrayref(
		"SELECT infamy, treasury, hall_tier FROM nms_guild_halls WHERE guild_id = ?", undef, $guild_id);
	return $row ? @$row : (0, 0, 0);
}

sub GuildHallsGuildName {
	my ($dbh, $guild_id) = @_;
	my $row = $dbh->selectrow_arrayref("SELECT name FROM guilds WHERE id = ?", undef, $guild_id);
	return $row ? $row->[0] : "your guild";
}

sub GuildHallsIsLeader {
	my ($dbh, $guild_id, $char_id) = @_;
	my $row = $dbh->selectrow_arrayref("SELECT leader FROM guilds WHERE id = ?", undef, $guild_id);
	return $row && $row->[0] == $char_id;
}

sub GuildHallsCommify {
	my $n = reverse shift;
	$n =~ s/(\d{3})(?=\d)/$1,/g;
	return scalar reverse $n;
}

# Pays $per_member Infamy for each credited character to that character's guild.
# $first_key: a boss key; the guild's first kill of it pays $GH_FIRST_KILL_MULT times as much.
sub GuildInfamyAward {
	my ($char_ids, $per_member, $source, $first_key, $label) = @_;
	return if !$char_ids || !@$char_ids || $per_member <= 0;

	my $dbh = plugin::GuildHallsDB() or return;
	my $enabled = plugin::GuildHallsEnabled();

	my $marks = join(',', ('?') x @$char_ids);
	my $sth = $dbh->prepare(
		"SELECT gm.char_id, gm.guild_id, a.status FROM guild_members gm
		 JOIN character_data c ON c.id = gm.char_id JOIN account a ON a.id = c.account_id
		 WHERE gm.char_id IN ($marks)");
	$sth->execute(@$char_ids);

	my %members;
	while (my ($char_id, $guild_id, $status) = $sth->fetchrow_array()) {
		next if !$guild_id;
		next if !$enabled && $status < $GH_GM_STATUS;
		$members{$guild_id}++;
	}

	foreach my $guild_id (keys %members) {
		my $amount = $per_member * $members{$guild_id};
		my $first  = 0;
		if ($first_key) {
			my $rows = $dbh->do(
				"INSERT IGNORE INTO nms_guild_first_kills (guild_id, boss_key) VALUES (?, ?)", undef, $guild_id, $first_key);
			if ($rows == 1) {
				$amount *= $GH_FIRST_KILL_MULT;
				$first = 1;
			}
		}

		$dbh->do(
			"INSERT INTO nms_guild_halls (guild_id, infamy) VALUES (?, ?)
			 ON DUPLICATE KEY UPDATE infamy = infamy + VALUES(infamy)", undef, $guild_id, $amount);
		$dbh->do(
			"INSERT INTO nms_guild_infamy_log (guild_id, amount, members, source, detail) VALUES (?, ?, ?, ?, ?)",
			undef, $guild_id, $amount, $members{$guild_id}, $source, substr($label, 0, 128));

		my ($infamy) = plugin::GuildHallsGetGuild($dbh, $guild_id);
		my $who = $members{$guild_id} == 1 ? "1 member" : "$members{$guild_id} members";
		plugin::GuildHallsTell($guild_id, sprintf("Your guild earns %s Infamy: %s, %s%s. Infamy: %s.",
			plugin::GuildHallsCommify($amount), $label, $who, ($first ? ", first kill x$GH_FIRST_KILL_MULT" : ""),
			plugin::GuildHallsCommify($infamy)));
	}

	$dbh->disconnect();
}

# global_npc.pl EVENT_DEATH_COMPLETE: rift clears and open-world raid bosses
sub GuildInfamyNPCDeath {
	my ($npc, $killer_id) = @_;
	my $npc_id      = $npc->GetNPCTypeID();
	my $instance_id = plugin::val('$instanceid') || 0;

	# Rift Guardian: rift_core.lua's rift.complete marks the instance cleared before this runs
	if ($npc_id == $GH_RIFT_GUARDIAN) {
		return if !$instance_id;
		my $tier = quest::get_data("gr_cleared_$instance_id");
		return if $tier eq '' || quest::get_data("gh_rift_paid_$instance_id") ne '';
		quest::set_data("gh_rift_paid_$instance_id", "1", "3600");

		my $per = int($tier / $GH_RIFT_DIVISOR);
		$per = 1 if $per < 1;
		# Everyone in the zone plus every member still assigned to the rift (dead at bind, camped)
		my %seen = map { $_->CharacterID() => 1 } plugin::val('$entity_list')->GetClientList();
		$seen{$_} = 1 foreach (quest::GetCharactersInInstance($instance_id) =~ /\((\d+)\)/g);
		my @char_ids = keys %seen;
		plugin::GuildInfamyAward(\@char_ids, $per, 'rift', '', "Tier $tier rift cleared");
		return;
	}

	return if !plugin::GuildInfamyIsBoss($npc_id);
	# Raid portal copies pay through raid_portal.pl; rift instances have their own reward
	return if plugin::val('$instanceversion') == $GH_RAID_VERSION;
	return if $instance_id && quest::get_data("gr_tier_$instance_id") ne '';

	my $key = $npc->GetCleanName();
	$key =~ s/^#//;
	$key =~ s/_+$//;
	$key =~ s/[^A-Za-z0-9]+/_/g;
	my $lock = "gh_boss_" . lc($key) . "_" . plugin::val('$zoneid') . "_$instance_id";
	return if quest::get_data($lock) ne '';
	quest::set_data($lock, "1", "$GH_BOSS_LOCKOUT");

	my @char_ids = plugin::GuildInfamyKillers($killer_id);
	my $era = $gh_bosses{$npc_id};
	plugin::GuildInfamyAward(\@char_ids, $GH_ERA_INFAMY{$era} || 10, 'boss', "boss:" . lc($key), $npc->GetCleanName());
}

sub GuildInfamyIsBoss {
	my $npc_id = shift;
	if (!$gh_bosses_loaded) {
		$gh_bosses_loaded = 1;
		my $dbh = plugin::GuildHallsDB() or return 0;
		my $rows = $dbh->selectall_arrayref("SELECT npc_id, era FROM nms_guild_infamy_bosses");
		$gh_bosses{$_->[0]} = $_->[1] foreach @{ $rows || [] };
		$dbh->disconnect();
	}
	return exists $gh_bosses{$npc_id};
}

# The killer (a pet's owner counts) and their raid or group members in this zone
sub GuildInfamyKillers {
	my $killer_id   = shift;
	my $entity_list = plugin::val('$entity_list');
	my $killer      = $killer_id ? $entity_list->GetMobByID($killer_id) : undef;
	return () if !$killer;

	if (!$killer->IsClient() && $killer->GetOwner()) {
		$killer = $killer->GetOwner();
	}
	return () if !$killer->IsClient();
	$killer = $killer->CastToClient();

	my %seen = ($killer->CharacterID() => 1);
	my $raid = $killer->GetRaid();
	if ($raid) {
		for my $i (0 .. 71) {
			my $member = $raid->GetMember($i);
			$seen{$member->CharacterID()} = 1 if $member && $member->IsClient();
		}
	} elsif (my $group = $killer->GetGroup()) {
		for my $i (0 .. 5) {
			my $member = $group->GetMember($i);
			$seen{$member->CastToClient()->CharacterID()} = 1 if $member && $member->IsClient();
		}
	}
	return keys %seen;
}

# raid_portal.pl RaidPortalDeath, once per paid raid
sub GuildInfamyRaid {
	my ($char_ids, $tier, $boss_id, $boss_name) = @_;
	plugin::GuildInfamyAward($char_ids, $GH_RAID_PER_TIER * $tier, 'raid', "raid:$boss_id",
		"$boss_name, raid tier $tier");
	plugin::GuildTrophyRecord($char_ids, $tier, $boss_id);
}

# global_player.pl EVENT_LEVEL_UP: once per character, at the server's max level
sub GuildInfamyMaxLevel {
	my $client = shift;
	return if $client->GetLevel() < quest::get_rule("Character:MaxLevel");
	return if !$client->GuildID() || !plugin::GuildHallsServes($client);

	my $dbh = plugin::GuildHallsDB() or return;
	my $rows = $dbh->do("INSERT IGNORE INTO nms_guild_max_level (char_id, guild_id) VALUES (?, ?)",
		undef, $client->CharacterID(), $client->GuildID());
	$dbh->disconnect();
	return if $rows != 1;

	plugin::GuildInfamyAward([$client->CharacterID()], $GH_MAX_LEVEL_INFAMY, 'level', '',
		$client->GetCleanName() . " reached level " . $client->GetLevel());
}

# Guild Steward: platinum handed in goes to the treasury. Returns the amount kept.
sub GuildTreasuryDonate {
	my ($client, $platinum) = @_;
	return 0 if $platinum <= 0;

	my $dbh = plugin::GuildHallsDB() or return 0;
	my $guild_id = $client->GuildID();
	$dbh->do(
		"INSERT INTO nms_guild_halls (guild_id, treasury) VALUES (?, ?)
		 ON DUPLICATE KEY UPDATE treasury = treasury + VALUES(treasury)", undef, $guild_id, $platinum);
	$dbh->do("INSERT INTO nms_guild_treasury_log (guild_id, char_id, amount, reason) VALUES (?, ?, ?, 'donation')",
		undef, $guild_id, $client->CharacterID(), $platinum);
	my (undef, $treasury) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	$dbh->disconnect();

	plugin::GuildHallsTell($guild_id, sprintf("%s donates %s platinum to the guild treasury. Treasury: %s platinum.",
		$client->GetCleanName(), plugin::GuildHallsCommify($platinum), plugin::GuildHallsCommify($treasury)));
	return $platinum;
}

# Guild Steward: the leader buys the next hall tier. Returns an error message, or '' on success.
sub GuildHallBuy {
	my $client   = shift;
	my $guild_id = $client->GuildID();
	my $dbh = plugin::GuildHallsDB() or return "The ledgers are closed. Try again later.";

	if (!plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID())) {
		$dbh->disconnect();
		return "Only your guild's leader may buy a hall.";
	}

	my ($infamy, $treasury, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	my $next = $tier + 1;
	my $cost = $GH_HALL_TIERS{$next};
	if (!$cost) {
		$dbh->disconnect();
		return "There is no larger hall to buy yet.";
	}
	if ($infamy < $cost->{infamy} || $treasury < $cost->{platinum}) {
		$dbh->disconnect();
		return sprintf("Hall tier %d needs %s Infamy and %s platinum in the treasury. You have %s Infamy and %s platinum.",
			$next, plugin::GuildHallsCommify($cost->{infamy}), plugin::GuildHallsCommify($cost->{platinum}),
			plugin::GuildHallsCommify($infamy), plugin::GuildHallsCommify($treasury));
	}

	# Guarded update, so two purchases can't both spend the same platinum
	my $rows = $dbh->do(
		"UPDATE nms_guild_halls SET treasury = treasury - ?, hall_tier = ?, hall_bought_at = NOW()
		 WHERE guild_id = ? AND hall_tier = ? AND infamy >= ? AND treasury >= ?",
		undef, $cost->{platinum}, $next, $guild_id, $tier, $cost->{infamy}, $cost->{platinum});
	if ($rows != 1) {
		$dbh->disconnect();
		return "The ledgers changed while you were speaking. Ask again.";
	}
	$dbh->do("INSERT INTO nms_guild_treasury_log (guild_id, char_id, amount, reason) VALUES (?, ?, ?, ?)",
		undef, $guild_id, $client->CharacterID(), -$cost->{platinum}, "hall tier $next");
	$dbh->disconnect();

	plugin::GuildHallsTell($guild_id, sprintf("%s buys %s (hall tier %d) for %s platinum. The Guild Hall Porter in the Bazaar will take you there.",
		$client->GetCleanName(), $cost->{name}, $next, plugin::GuildHallsCommify($cost->{platinum})));
	return '';
}

# The level a guild owns of an unlock (amenity), 0 for none
sub GuildHallsUnlockLevel {
	my ($dbh, $guild_id, $unlock_id) = @_;
	my $row = $dbh->selectrow_arrayref(
		"SELECT level FROM nms_guild_unlocks WHERE guild_id = ? AND unlock_id = ?", undef, $guild_id, $unlock_id);
	return $row ? $row->[0] : 0;
}

# Guild Steward: the leader buys level $next of an unlock (Mystic tier or amenity) with Infamy and treasury platinum.
# $cost: { infamy, platinum, min_tier (optional) }; $label starts the "needs" message; $what names it in the guild
# message; $reason goes to the treasury log. Returns an error message, or '' on success.
sub GuildUnlockPurchase {
	my ($client, $unlock_id, $next, $cost, $label, $what, $reason) = @_;
	my $guild_id = $client->GuildID();
	my $dbh = plugin::GuildHallsDB() or return "The ledgers are closed. Try again later.";

	if (!plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID())) {
		$dbh->disconnect();
		return "Only your guild's leader may buy $what.";
	}

	my ($infamy, $treasury, $hall) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	if (!$hall) {
		$dbh->disconnect();
		return "That serves in a guild hall. Buy a hall first.";
	}
	if ($hall < ($cost->{min_tier} || 1)) {
		$dbh->disconnect();
		return "$label needs hall tier $cost->{min_tier}.";
	}
	if ($infamy < $cost->{infamy} || $treasury < $cost->{platinum}) {
		$dbh->disconnect();
		return sprintf("%s needs %s Infamy and %s platinum in the treasury. You have %s Infamy and %s platinum.",
			$label, plugin::GuildHallsCommify($cost->{infamy}), plugin::GuildHallsCommify($cost->{platinum}),
			plugin::GuildHallsCommify($infamy), plugin::GuildHallsCommify($treasury));
	}

	# Pay and record in one transaction; the guarded update stops two purchases spending the same platinum
	$dbh->begin_work();
	my $paid = $dbh->do(
		"UPDATE nms_guild_halls SET treasury = treasury - ? WHERE guild_id = ? AND infamy >= ? AND treasury >= ?",
		undef, $cost->{platinum}, $guild_id, $cost->{infamy}, $cost->{platinum});
	my $set = $paid == 1 ? $dbh->do(
		"INSERT INTO nms_guild_unlocks (guild_id, unlock_id, level) VALUES (?, ?, ?)
		 ON DUPLICATE KEY UPDATE level = IF(level = ? - 1, VALUES(level), level)",
		undef, $guild_id, $unlock_id, $next, $next) : 0;
	# MariaDB reports 2 rows for an update through ON DUPLICATE KEY, 1 for a new row, 0 if level didn't match
	if ($paid != 1 || ($set != 1 && $set != 2)) {
		$dbh->rollback();
		$dbh->disconnect();
		return "The ledgers changed while you were speaking. Ask again.";
	}
	$dbh->do("INSERT INTO nms_guild_treasury_log (guild_id, char_id, amount, reason) VALUES (?, ?, ?, ?)",
		undef, $guild_id, $client->CharacterID(), -$cost->{platinum}, $reason);
	$dbh->commit();
	$dbh->disconnect();

	plugin::GuildHallsTell($guild_id, sprintf("%s buys %s for %s platinum.",
		$client->GetCleanName(), $what, plugin::GuildHallsCommify($cost->{platinum})));
	return '';
}

# Guild Steward: the leader buys the next Mystic buff tier. Returns an error message, or '' on success.
sub GuildBuffBuy {
	my $client = shift;
	my $dbh = plugin::GuildHallsDB() or return "The ledgers are closed. Try again later.";
	my $level = plugin::GuildHallsUnlockLevel($dbh, $client->GuildID(), $GH_BUFF_UNLOCK);
	$dbh->disconnect();

	my $next = $level + 1;
	my $cost = $GH_BUFF_TIERS{$next} or return "Your guild already has the Mystic's highest blessings.";
	return plugin::GuildUnlockPurchase($client, $GH_BUFF_UNLOCK, $next, $cost, "Blessings tier $next",
		"the Guild Hall Mystic's blessings, tier $next", "mystic blessings tier $next");
}

# Guild Steward: the leader buys a hall amenity. Returns an error message, or '' on success.
sub GuildAmenityBuy {
	my ($client, $id) = @_;
	my $amenity = $GH_AMENITIES{lc $id} or return "I have nothing like that for sale.";
	return "Your guild already has $amenity->{name}." if plugin::GuildHasAmenity($client->GuildID(), lc $id);
	return plugin::GuildUnlockPurchase($client, lc $id, 1, $amenity, ucfirst($amenity->{name}),
		$amenity->{name}, "amenity " . lc $id);
}

sub GuildHasAmenity {
	my ($guild_id, $id) = @_;
	return 0 if !$guild_id;
	my $dbh = plugin::GuildHallsDB() or return 0;
	my $level = plugin::GuildHallsUnlockLevel($dbh, $guild_id, $id);
	$dbh->disconnect();
	return $level >= 1;
}

# Guild Steward: every amenity in store order, with whether the guild owns it
sub GuildAmenityList {
	my $guild_id = shift;
	my $dbh = plugin::GuildHallsDB() or return ();
	my @list;
	foreach my $id (sort { $GH_AMENITIES{$a}{order} <=> $GH_AMENITIES{$b}{order} } keys %GH_AMENITIES) {
		push @list, { %{ $GH_AMENITIES{$id} }, id => $id,
			owned => plugin::GuildHallsUnlockLevel($dbh, $guild_id, $id) >= 1 };
	}
	$dbh->disconnect();
	return @list;
}

# Hall Doorman's timer: spawn the amenity NPCs the hall's guild owns and that aren't up yet.
# The guild comes from gh_hall_guild_<instance>, set by GuildHallEnter.
sub GuildHallAmenitiesSpawn {
	my $instance_id = shift;
	return if !$instance_id;
	plugin::GuildHallDecorSpawn($instance_id);
	plugin::GuildHallTrophySpawn($instance_id);
	my $guild_id = quest::get_data("gh_hall_guild_$instance_id") or return;
	my $entity_list = plugin::val('$entity_list');
	my @missing = grep { !$entity_list->GetNPCByNPCTypeID(plugin::GuildHallsInt($GH_AMENITY_SPAWNS{$_}{npc})) }
		sort keys %GH_AMENITY_SPAWNS;
	return if !@missing;

	my $dbh = plugin::GuildHallsDB() or return;
	foreach my $id (@missing) {
		next if plugin::GuildHallsUnlockLevel($dbh, $guild_id, $id) < 1;
		plugin::GuildHallSpawnAmenity($guild_id, $id);
	}
	$dbh->disconnect();
}

# Spawn one amenity NPC at the guild's saved spot, or the default one
sub GuildHallSpawnAmenity {
	my ($guild_id, $id) = @_;
	my $s = $GH_AMENITY_SPAWNS{$id} or return;
	my ($x, $y, $z, $h) = ($s->{x}, $s->{y}, $s->{z}, $s->{h});
	my $saved = quest::get_data("gh_amenity_pos_${guild_id}_$id");
	($x, $y, $z, $h) = split(/,/, $saved) if $saved =~ /^-?[\d.]+,-?[\d.]+,-?[\d.]+,[\d.]+$/;
	quest::spawn2(plugin::GuildHallsInt($s->{npc}), 0, 0, $x, $y, $z, $h);
}

# Hall player script EVENT_SAY: the leader says "place <word>" (e.g. "place provisioner") in their own hall to move
# that amenity NPC to where they stand, facing the way they face. Returns 1 if the text was a place command.
sub GuildHallPlaceAmenity {
	my ($client, $text) = @_;
	return 0 if $text !~ /^place (\w+)$/i;
	my $word = lc $1;
	my ($id) = grep { $GH_AMENITY_SPAWNS{$_}{word} eq $word } keys %GH_AMENITY_SPAWNS;
	return 0 if !$id;

	my $instance_id = plugin::val('$instanceid') || 0;
	my $guild_id    = $client->GuildID();
	if (!$instance_id || plugin::val('$instanceversion') != $GH_HALL_VERSION
		|| !$guild_id || quest::get_data("gh_hall_guild_$instance_id") ne "$guild_id") {
		$client->Message(13, "You can only place that in your own guild's hall.");
		return 1;
	}

	my $dbh = plugin::GuildHallsDB() or return 1;
	my $leader = plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID());
	my $owned  = plugin::GuildHallsUnlockLevel($dbh, $guild_id, $id) >= 1;
	$dbh->disconnect();
	if (!$leader) {
		$client->Message(13, "Only your guild's leader can place the hall's helpers.");
		return 1;
	}
	if (!$owned) {
		$client->Message(13, "Your guild has no \u$word yet. The Guild Steward in the Bazaar sells it.");
		return 1;
	}

	quest::set_data("gh_amenity_pos_${guild_id}_$id",
		sprintf("%.2f,%.2f,%.2f,%.1f", $client->GetX(), $client->GetY(), $client->GetZ(), $client->GetHeading()));
	my $npc = plugin::val('$entity_list')->GetNPCByNPCTypeID(plugin::GuildHallsInt($GH_AMENITY_SPAWNS{$id}{npc}));
	$npc->Depop() if $npc;
	plugin::GuildHallSpawnAmenity($guild_id, $id);
	$client->Message(15, "The \u$word now stands here.");
	return 1;
}

# Hall Doorman: send a member to The Void if their guild owns that way. Returns 1 if sent.
sub GuildHallToVoid {
	my $client = shift;
	return 0 if !plugin::GuildHasAmenity($client->GuildID(), 'void');
	$client->MovePC(plugin::GuildHallsInt($GH_VOID->{zone_id}), $GH_VOID->{x}, $GH_VOID->{y}, $GH_VOID->{z}, $GH_VOID->{h});
	return 1;
}

# Guild Hall Mystic: buff the member and their pet with the guild's tier. Returns the tier used (0 = none).
sub GuildBuffApply {
	my $client = shift;
	my $dbh = plugin::GuildHallsDB() or return 0;
	my $level = plugin::GuildHallsUnlockLevel($dbh, $client->GuildID(), $GH_BUFF_UNLOCK);
	$dbh->disconnect();
	my $tier = $GH_BUFF_TIERS{$level} or return 0;

	my @targets = ($client);
	my $pet = $client->GetPet();
	push @targets, $pet if $pet;
	foreach my $target (@targets) {
		$target->ApplySpellBuff(plugin::GuildHallsInt($_)) foreach @{ $tier->{spells} };
	}
	return $level;
}

# The guild's Mystic tier and the next tier's cost (undef at the top)
sub GuildBuffInfo {
	my $guild_id = shift;
	my $dbh = plugin::GuildHallsDB() or return (0, undef);
	my $level = plugin::GuildHallsUnlockLevel($dbh, $guild_id, $GH_BUFF_UNLOCK);
	$dbh->disconnect();
	return ($level, $GH_BUFF_TIERS{$level + 1});
}

# Guild Hall Porter: send a member to their guild's hall instance, creating it if it's gone.
# Returns an error message, or '' once the member is on their way.
sub GuildHallEnter {
	my $client   = shift;
	my $guild_id = $client->GuildID();
	my $tier     = plugin::GuildHallTier($guild_id);
	my $hall;
	for (my $t = $tier; $t >= 1 && !$hall; $t--) {
		$hall = $GH_HALL_TIERS{$t};
	}
	return "Your guild has no hall yet. Its leader can buy one from the Guild Steward." if !$hall;
	$hall = $GH_HALL_412 if $hall == $GH_HALL_TIERS{1} && ($GH_HALL_412_LIVE || $client->Admin() >= 80);

	# One instance per guild and hall zone; a new one if it expired or the guild moved up a tier
	my $key = "gh_hall_instance_${guild_id}_$hall->{zone}_$hall->{version}";
	my $instance_id = quest::get_data($key) || 0;
	if (!$instance_id || quest::GetInstanceTimerByID(plugin::GuildHallsInt($instance_id)) <= 0) {
		$instance_id = quest::CreateInstance($hall->{zone}, plugin::GuildHallsInt($hall->{version}),
			plugin::GuildHallsInt($GH_HALL_SECONDS));
		return "The way to your hall will not open. Try again." if !$instance_id || $instance_id <= 0;
		quest::set_data($key, "$instance_id");
	} else {
		quest::UpdateInstanceTimer(plugin::GuildHallsInt($instance_id), plugin::GuildHallsInt($GH_HALL_SECONDS));
	}

	# The hall's Doorman reads this to spawn the guild's amenities
	quest::set_data("gh_hall_guild_$instance_id", "$guild_id");

	# Decorations placed in another hall zone (an older tier) go back to storage
	plugin::GuildDecorReturnOthers($guild_id, $hall->{zone});
	plugin::GuildTrophyReturnOthers($guild_id, $hall->{zone});

	# The guild's current hall copy, "<instance>:<time>", read by the server: the guild bank only opens there
	# (GuildBankManager::CanUseHere) and the Waypoints map's Guild Hall entry goes there (nms_waypoints.cpp).
	# Re-stamped only when the copy changes; a new stamp makes a zone reload its copy of the bank.
	my ($current) = split(/:/, quest::get_data("gh_hall_current_$guild_id"));
	quest::set_data("gh_hall_current_$guild_id", "$instance_id:" . time()) if ($current || 0) != $instance_id;

	$instance_id = plugin::GuildHallsInt($instance_id);
	quest::AssignToInstanceByCharID($instance_id, plugin::GuildHallsInt($client->CharacterID()));
	$client->MovePCInstance(plugin::GuildHallsInt($hall->{zone_id}), $instance_id, $hall->{x}, $hall->{y}, $hall->{z}, $hall->{h});
	return '';
}

# The guild's hall tier, 0 for none
sub GuildHallTier {
	my $guild_id = shift;
	return 0 if !$guild_id;
	my $dbh = plugin::GuildHallsDB() or return 0;
	my (undef, undef, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	$dbh->disconnect();
	return $tier;
}

# Steward's status lines for the hailer's guild
sub GuildHallsStatus {
	my $client   = shift;
	my $guild_id = $client->GuildID();
	my $dbh = plugin::GuildHallsDB() or return ();
	my ($infamy, $treasury, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	my $name   = plugin::GuildHallsGuildName($dbh, $guild_id);
	my $leader = plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID());
	my $recent = $dbh->selectall_arrayref(
		"SELECT amount, detail FROM nms_guild_infamy_log WHERE guild_id = ? ORDER BY id DESC LIMIT 5", undef, $guild_id);
	$dbh->disconnect();

	my $next = $GH_HALL_TIERS{$tier + 1};
	return {
		name     => $name,
		infamy   => $infamy,
		treasury => $treasury,
		tier     => $tier,
		leader   => $leader,
		next     => $next,
		next_tier => $tier + 1,
		recent   => $recent || [],
	};
}

# ---------------------------------------------------------------------------------------------------------------
# Decorations (Phase 3, 2026-11-21). sql/2026_11_21_01_guild_decor.sql: nms_guild_decor_catalog (the store),
# nms_guild_decor_owned (pieces bought and stored), nms_guild_decor_placed (pieces standing in a hall zone).
# The leader buys at the Guild Steward (GuildDecorStore); the leader and officers place them in their own hall with
# /say decor (GuildDecorCommand, from the hall zones' player.pl). Placed pieces are static ground objects with the
# item's model, tagged with the entity variable gh_decor = placed id, spawned by the Hall Doorman's timer.
# ---------------------------------------------------------------------------------------------------------------
my %GH_DECOR_CAP  = (1 => 25, 2 => 50, 3 => 75, 4 => 110, 5 => 150);   # placed pieces per hall, by hall tier
my $GH_DECOR_PAGE = 10;
my $GH_DECOR_NEAR = 40;      # "decor near" radius
my $GH_DECOR_STEP_MAX = 10;  # "decor raise" feet per click, up or down
my $GH_DECOR_VAR  = 'gh_decor';

sub GuildDecorLink {
	my ($text, $label) = @_;
	return "[" . quest::silent_saylink($text, $label) . "]";
}

# Officers and up (rank 1 leader, 2 senior officer, 3 officer)
sub GuildDecorIsOfficer {
	my $client = shift;
	my $rank = $client->GuildRank();
	return $client->GuildID() && $rank >= 1 && $rank <= 3;
}

sub GuildDecorCategories {
	my $dbh = shift;
	my $rows = $dbh->selectall_arrayref(
		"SELECT category, COUNT(*) FROM nms_guild_decor_catalog GROUP BY category ORDER BY category = 'Other', category");
	return @{ $rows || [] };
}

sub GuildDecorPieceLine {
	my ($client, $row, $leader, $tier) = @_;   # row: id, name, platinum, min_tier
	my ($id, $name, $platinum, $min_tier) = @$row;
	my $line = sprintf("  %s - %s platinum", $name, plugin::GuildHallsCommify($platinum));
	if ($tier < $min_tier) {
		$line .= " (needs hall tier $min_tier)";
	} elsif ($leader) {
		$line .= " " . plugin::GuildDecorLink("decor buy $id", "buy");
	}
	$client->Message(0, $line);
}

# Guild Steward: the decoration store. Returns 1 if $text was a store command.
sub GuildDecorStore {
	my ($client, $text) = @_;
	return 0 if $text !~ /^(decorations|decor list \d+ \d+|decor buy \d+|decor stored|find .+)$/i;
	my $guild_id = $client->GuildID() or return 0;
	my $dbh = plugin::GuildHallsDB() or return 1;
	my (undef, $treasury, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	my $leader = plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID());
	my @cats = plugin::GuildDecorCategories($dbh);

	if ($text =~ /^decorations$/i) {
		my @buttons = map { plugin::GuildDecorLink("decor list $_ 1", "$cats[$_][0] ($cats[$_][1])") } 0 .. $#cats;
		$client->Message(15, "Decorations for your hall, bought from the treasury and placed by your leader or officers. "
			. "Say 'find' and a word to search, e.g. 'find bench'.");
		$client->Message(0, join("  ", @buttons, plugin::GuildDecorLink("decor stored", "your stored pieces")));

	} elsif ($text =~ /^decor list (\d+) (\d+)$/i) {
		my ($cat, $page) = ($1, $2);
		if ($cat <= $#cats) {
			my $name  = $cats[$cat][0];
			my $pages = int(($cats[$cat][1] + $GH_DECOR_PAGE - 1) / $GH_DECOR_PAGE);
			$page = 1 if $page < 1;
			$page = $pages if $page > $pages;
			my $rows = $dbh->selectall_arrayref(
				"SELECT id, name, platinum, min_tier FROM nms_guild_decor_catalog WHERE category = ? ORDER BY name LIMIT ? OFFSET ?",
				undef, $name, $GH_DECOR_PAGE, ($page - 1) * $GH_DECOR_PAGE);
			$client->Message(15, "$name, page $page of $pages:");
			plugin::GuildDecorPieceLine($client, $_, $leader, $tier) foreach @{ $rows || [] };
			my @nav;
			push @nav, plugin::GuildDecorLink("decor list $cat " . ($page - 1), "< back") if $page > 1;
			push @nav, plugin::GuildDecorLink("decor list $cat " . ($page + 1), "next >") if $page < $pages;
			push @nav, plugin::GuildDecorLink("decorations", "categories");
			$client->Message(0, join("  ", @nav));
		}

	} elsif ($text =~ /^find (.+)$/i) {
		my $word = substr($1, 0, 40);
		$word =~ s/[%_]//g;
		my $rows = $dbh->selectall_arrayref(
			"SELECT id, name, platinum, min_tier FROM nms_guild_decor_catalog WHERE name LIKE ? ORDER BY name LIMIT 20",
			undef, "%$word%");
		$client->Message(15, @$rows ? "Decorations matching '$word'" . (@$rows == 20 ? " (first 20)" : "") . ":"
			: "No decorations match '$word'.");
		plugin::GuildDecorPieceLine($client, $_, $leader, $tier) foreach @$rows;

	} elsif ($text =~ /^decor stored$/i) {
		my $rows = $dbh->selectall_arrayref(
			"SELECT c.name, o.stored FROM nms_guild_decor_owned o JOIN nms_guild_decor_catalog c ON c.id = o.catalog_id
			 WHERE o.guild_id = ? AND o.stored > 0 ORDER BY c.name", undef, $guild_id);
		$client->Message(15, @$rows ? "Your guild's stored decorations (place them in your hall with /say decor):"
			: "Your guild has no stored decorations.");
		$client->Message(0, "  $_->[0] x$_->[1]") foreach @$rows;

	} elsif ($text =~ /^decor buy (\d+)$/i) {
		my $error = plugin::GuildDecorBuy($dbh, $client, $1, $tier);
		$client->Message($error ? 13 : 15, $error || "Bought. It waits in your guild's storage: place it in your hall with /say decor.");
	}

	$dbh->disconnect();
	return 1;
}

# Returns an error message, or '' on success
sub GuildDecorBuy {
	my ($dbh, $client, $catalog_id, $tier) = @_;
	my $guild_id = $client->GuildID();
	return "Only your guild's leader may buy decorations." if !plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID());
	return "Decorations go in a guild hall. Buy a hall first." if !$tier;
	my $piece = $dbh->selectrow_hashref("SELECT id, name, platinum, min_tier FROM nms_guild_decor_catalog WHERE id = ?",
		undef, $catalog_id) or return "I don't sell that.";
	return "$piece->{name} needs hall tier $piece->{min_tier}." if $tier < $piece->{min_tier};

	$dbh->begin_work();
	my $paid = $dbh->do("UPDATE nms_guild_halls SET treasury = treasury - ? WHERE guild_id = ? AND treasury >= ?",
		undef, $piece->{platinum}, $guild_id, $piece->{platinum});
	if ($paid != 1) {
		$dbh->rollback();
		return sprintf("%s costs %s platinum, more than your treasury holds.", $piece->{name},
			plugin::GuildHallsCommify($piece->{platinum}));
	}
	$dbh->do("INSERT INTO nms_guild_decor_owned (guild_id, catalog_id, stored) VALUES (?, ?, 1)
		ON DUPLICATE KEY UPDATE stored = stored + 1", undef, $guild_id, $piece->{id});
	$dbh->do("INSERT INTO nms_guild_treasury_log (guild_id, char_id, amount, reason) VALUES (?, ?, ?, ?)",
		undef, $guild_id, $client->CharacterID(), -$piece->{platinum}, substr("decor $piece->{name}", 0, 64));
	$dbh->commit();
	plugin::GuildHallsTell($guild_id, sprintf("%s buys a decoration for the hall: %s, %s platinum.",
		$client->GetCleanName(), $piece->{name}, plugin::GuildHallsCommify($piece->{platinum})));
	return '';
}

# The objects tagged as decorations in this zone: placed id => object
sub GuildDecorObjects {
	my %objects;
	foreach my $obj (plugin::val('$entity_list')->GetObjectList()) {
		next if !$obj || !$obj->EntityVariableExists($GH_DECOR_VAR);
		$objects{ $obj->GetEntityVariable($GH_DECOR_VAR) } = $obj;
	}
	return %objects;
}

sub GuildDecorSpawnOne {
	my $row = shift;   # placed id, model, x, y, z, heading
	my ($pid, $model, $x, $y, $z, $h) = @$row;
	my $ent = quest::creategroundobjectfrommodel($model, $x, $y, $z, $h, 0, 0);
	my $obj = $ent ? plugin::val('$entity_list')->GetObjectByID($ent) : undef;
	$obj->SetEntityVariable($GH_DECOR_VAR, "$pid") if $obj;
	return $obj;
}

# Hall Doorman's timer: make the hall's objects match the guild's placed pieces for this zone
sub GuildHallDecorSpawn {
	my $instance_id = shift;
	return if !$instance_id;
	my $guild_id = quest::get_data("gh_hall_guild_$instance_id") or return;
	my $dbh = plugin::GuildHallsDB() or return;
	my $rows = $dbh->selectall_arrayref(
		"SELECT p.id, c.model, p.x, p.y, p.z, p.heading FROM nms_guild_decor_placed p
		 JOIN nms_guild_decor_catalog c ON c.id = p.catalog_id WHERE p.guild_id = ? AND p.zone = ?",
		undef, $guild_id, plugin::val('$zonesn'));
	$dbh->disconnect();

	my %objects = plugin::GuildDecorObjects();
	my %want = map { $_->[0] => $_ } @{ $rows || [] };
	foreach my $pid (keys %objects) {
		$objects{$pid}->Depop() if !$want{$pid};
	}
	foreach my $pid (keys %want) {
		plugin::GuildDecorSpawnOne($want{$pid}) if !$objects{$pid};
	}
}

# Hall player script EVENT_SAY: "decor" commands for the leader and officers in their own hall.
# Returns 1 if $text was a decor command.
sub GuildDecorCommand {
	my ($client, $text) = @_;
	return 0 if $text !~ /^decor(?:\s|$)/i;

	my $instance_id = plugin::val('$instanceid') || 0;
	my $guild_id    = $client->GuildID();
	if (!$instance_id || plugin::val('$instanceversion') != $GH_HALL_VERSION
		|| !$guild_id || quest::get_data("gh_hall_guild_$instance_id") ne "$guild_id") {
		$client->Message(13, "Decorations can only be placed in your own guild's hall.");
		return 1;
	}
	if (!plugin::GuildDecorIsOfficer($client)) {
		$client->Message(13, "Only your guild's leader and officers can place decorations.");
		return 1;
	}

	my $zone = plugin::val('$zonesn');
	my $dbh = plugin::GuildHallsDB() or return 1;
	my (undef, undef, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	my $cap = $GH_DECOR_CAP{$tier} || $GH_DECOR_CAP{1};

	if ($text =~ /^decor(?: (\d+))?$/i) {
		# Stored pieces, with [place] links
		my $page = $1 || 1;
		my ($placed) = $dbh->selectrow_array("SELECT COUNT(*) FROM nms_guild_decor_placed WHERE guild_id = ? AND zone = ?",
			undef, $guild_id, $zone);
		my $rows = $dbh->selectall_arrayref(
			"SELECT c.id, c.name, o.stored FROM nms_guild_decor_owned o JOIN nms_guild_decor_catalog c ON c.id = o.catalog_id
			 WHERE o.guild_id = ? AND o.stored > 0 ORDER BY c.name", undef, $guild_id) || [];
		my $pages = int((@$rows + $GH_DECOR_PAGE - 1) / $GH_DECOR_PAGE) || 1;
		$page = $pages if $page > $pages;
		$client->Message(15, sprintf("Placed in this hall: %d of %d. Stand where a piece should go, facing the way it "
			. "should face, and click [place].", $placed, $cap));
		if (!@$rows) {
			$client->Message(0, "  Nothing in storage. The Guild Steward in the Bazaar sells decorations.");
		}
		foreach my $r (@$rows[($page - 1) * $GH_DECOR_PAGE .. ($page * $GH_DECOR_PAGE > @$rows ? $#$rows : $page * $GH_DECOR_PAGE - 1)]) {
			$client->Message(0, "  $r->[1] x$r->[2] " . plugin::GuildDecorLink("decor place $r->[0]", "place"));
		}
		my @nav;
		push @nav, plugin::GuildDecorLink("decor " . ($page - 1), "< back") if $page > 1;
		push @nav, plugin::GuildDecorLink("decor " . ($page + 1), "next >") if $page < $pages;
		push @nav, plugin::GuildDecorLink("decor near", "pieces near me");
		$client->Message(0, join("  ", @nav));

	} elsif ($text =~ /^decor place (\d+)$/i) {
		my $catalog_id = $1;
		my ($placed) = $dbh->selectrow_array("SELECT COUNT(*) FROM nms_guild_decor_placed WHERE guild_id = ? AND zone = ?",
			undef, $guild_id, $zone);
		if ($placed >= $cap) {
			$client->Message(13, "This hall holds $cap decorations at its tier. Remove one first.");
		} else {
			$dbh->begin_work();
			my $took = $dbh->do("UPDATE nms_guild_decor_owned SET stored = stored - 1 WHERE guild_id = ? AND catalog_id = ? AND stored > 0",
				undef, $guild_id, $catalog_id);
			if ($took != 1) {
				$dbh->rollback();
				$client->Message(13, "Your guild has none of those in storage.");
			} else {
				$dbh->do("INSERT INTO nms_guild_decor_placed (guild_id, catalog_id, zone, x, y, z, heading, placed_by)
					VALUES (?, ?, ?, ?, ?, ?, ?, ?)", undef, $guild_id, $catalog_id, $zone,
					$client->GetX(), $client->GetY(), $client->GetZ(), $client->GetHeading(), $client->CharacterID());
				my $pid = $dbh->last_insert_id(undef, undef, undef, undef);
				$dbh->commit();
				my $row = $dbh->selectrow_arrayref(
					"SELECT p.id, c.model, p.x, p.y, p.z, p.heading FROM nms_guild_decor_placed p
					 JOIN nms_guild_decor_catalog c ON c.id = p.catalog_id WHERE p.id = ?", undef, $pid);
				plugin::GuildDecorSpawnOne($row) if $row;
				plugin::GuildDecorPieceMenu($client, $pid, "Placed.");
			}
		}

	} elsif ($text =~ /^decor near$/i) {
		my $rows = $dbh->selectall_arrayref(
			"SELECT p.id, c.name, p.x, p.y FROM nms_guild_decor_placed p JOIN nms_guild_decor_catalog c ON c.id = p.catalog_id
			 WHERE p.guild_id = ? AND p.zone = ?", undef, $guild_id, $zone) || [];
		my ($cx, $cy) = ($client->GetX(), $client->GetY());
		my @near = sort { $a->[4] <=> $b->[4] } grep { $_->[4] <= $GH_DECOR_NEAR }
			map { [@$_, sqrt(($_->[2] - $cx) ** 2 + ($_->[3] - $cy) ** 2)] } @$rows;
		$client->Message(15, @near ? "Decorations near you, closest first:" : "No decorations within $GH_DECOR_NEAR feet of you.");
		foreach my $r (@near[0 .. ($#near > 9 ? 9 : $#near)]) {
			$client->Message(0, sprintf("  %s (%d ft) %s", $r->[1], $r->[4], plugin::GuildDecorLink("decor edit $r->[0]", "edit")));
		}

	} elsif ($text =~ /^decor edit (\d+)$/i) {
		plugin::GuildDecorPieceMenu($client, $1, "");

	} elsif ($text =~ /^decor (turn|move|remove|raise) (\d+)(?: (-?\d+))?$/i) {
		my ($action, $pid, $amount) = (lc $1, $2, $3 || 0);
		my $row = $dbh->selectrow_hashref("SELECT * FROM nms_guild_decor_placed WHERE id = ? AND guild_id = ? AND zone = ?",
			undef, $pid, $guild_id, $zone);
		if (!$row) {
			$client->Message(13, "That decoration isn't in this hall.");
		} else {
			my %objects = plugin::GuildDecorObjects();
			$objects{$pid}->Depop() if $objects{$pid};
			if ($action eq 'remove') {
				$dbh->begin_work();
				$dbh->do("DELETE FROM nms_guild_decor_placed WHERE id = ?", undef, $pid);
				$dbh->do("INSERT INTO nms_guild_decor_owned (guild_id, catalog_id, stored) VALUES (?, ?, 1)
					ON DUPLICATE KEY UPDATE stored = stored + 1", undef, $guild_id, $row->{catalog_id});
				$dbh->commit();
				$client->Message(15, "Removed. It's back in your guild's storage.");
			} else {
				if ($action eq 'turn') {
					# headings run 0-512 for a full circle; $amount is in degrees
					my $h = ($row->{heading} + $amount * 512 / 360) % 512;
					$dbh->do("UPDATE nms_guild_decor_placed SET heading = ? WHERE id = ?", undef, $h, $pid);
				} elsif ($action eq 'raise') {
					# up (or down, negative) by $amount feet, a few feet at a time: banners and shields slide up a wall
					$amount = $amount > $GH_DECOR_STEP_MAX ? $GH_DECOR_STEP_MAX : $amount < -$GH_DECOR_STEP_MAX ? -$GH_DECOR_STEP_MAX : $amount;
					$dbh->do("UPDATE nms_guild_decor_placed SET z = z + ? WHERE id = ?", undef, $amount, $pid);
				} else {
					$dbh->do("UPDATE nms_guild_decor_placed SET x = ?, y = ?, z = ?, heading = ? WHERE id = ?", undef,
						$client->GetX(), $client->GetY(), $client->GetZ(), $client->GetHeading(), $pid);
				}
				my $spawn = $dbh->selectrow_arrayref(
					"SELECT p.id, c.model, p.x, p.y, p.z, p.heading FROM nms_guild_decor_placed p
					 JOIN nms_guild_decor_catalog c ON c.id = p.catalog_id WHERE p.id = ?", undef, $pid);
				plugin::GuildDecorSpawnOne($spawn) if $spawn;
				plugin::GuildDecorPieceMenu($client, $pid, $action eq 'turn' ? "Turned."
					: $action eq 'raise' ? ($amount > 0 ? "Raised $amount ft." : "Lowered " . -$amount . " ft.")
					: "Moved to where you stand.");
			}
		}
	} else {
		$client->Message(13, "Say 'decor' for your stored pieces, or 'decor near' for the ones around you.");
	}

	$dbh->disconnect();
	return 1;
}

# One placed piece's controls
sub GuildDecorPieceMenu {
	my ($client, $pid, $prefix) = @_;
	$client->Message(15, ($prefix ? "$prefix " : "") . "Adjust it:");
	$client->Message(0, join("  ",
		plugin::GuildDecorLink("decor turn $pid -45", "turn left"),
		plugin::GuildDecorLink("decor turn $pid 45", "turn right"),
		plugin::GuildDecorLink("decor turn $pid 180", "turn around"),
		plugin::GuildDecorLink("decor raise $pid 1", "up 1"),
		plugin::GuildDecorLink("decor raise $pid 5", "up 5"),
		plugin::GuildDecorLink("decor raise $pid -1", "down 1"),
		plugin::GuildDecorLink("decor raise $pid -5", "down 5"),
		plugin::GuildDecorLink("decor move $pid", "move here"),
		plugin::GuildDecorLink("decor remove $pid", "remove"),
		plugin::GuildDecorLink("decor", "stored pieces")));
}

# Pieces the guild placed in any zone but $zone go back to its storage (the guild moved to another hall zone)
sub GuildDecorReturnOthers {
	my ($guild_id, $zone) = @_;
	my $dbh = plugin::GuildHallsDB() or return;
	my $rows = $dbh->selectall_arrayref(
		"SELECT catalog_id, COUNT(*) FROM nms_guild_decor_placed WHERE guild_id = ? AND zone <> ? GROUP BY catalog_id",
		undef, $guild_id, $zone);
	if ($rows && @$rows) {
		$dbh->begin_work();
		foreach my $r (@$rows) {
			$dbh->do("INSERT INTO nms_guild_decor_owned (guild_id, catalog_id, stored) VALUES (?, ?, ?)
				ON DUPLICATE KEY UPDATE stored = stored + VALUES(stored)", undef, $guild_id, $r->[0], $r->[1]);
		}
		$dbh->do("DELETE FROM nms_guild_decor_placed WHERE guild_id = ? AND zone <> ?", undef, $guild_id, $zone);
		$dbh->commit();
	}
	$dbh->disconnect();
}

# ---------------------------------------------------------------------------------------------------------------
# Boss trophies (Phase 3, 2026-11-21). sql/2026_11_21_02_guild_trophies.sql: nms_guild_trophy_bosses (one per raid
# portal boss, with the boss's model), nms_guild_trophy_records (each guild's kills and best raid tier, from
# GuildInfamyRaid), nms_guild_trophies (trophies bought; zone NULL = in storage). A placed trophy is the Hall Trophy
# NPC wearing the boss's model; its look follows the guild's record and the Hall Doorman's timer refreshes it.
# ---------------------------------------------------------------------------------------------------------------
my $GH_TROPHY_NPC   = 1200127;
my $GH_TROPHY_PRICE = 50000;
my $GH_TROPHY_VAR   = 'gh_trophy';        # boss id
my $GH_TROPHY_LOOK  = 'gh_trophy_look';   # the look it was spawned with; a changed record respawns it
my %GH_TROPHY_TIER  = (   # best raid tier: name plate and armor tint (player-race bosses only)
	1 => { name => 'Bronze',   tint => 0xCD7F32 },
	2 => { name => 'Silver',   tint => 0xC0C0C0 },
	3 => { name => 'Gold',     tint => 0xFFD700 },
	4 => { name => 'Platinum', tint => 0xE5E4E2 },
	5 => { name => 'Void',     tint => 0x7B2FBE },
);
my @GH_TROPHY_SIZE  = ([25, 1.5], [10, 1.25]);   # [kills, size multiplier], biggest first
my @GH_TROPHY_GLOW  = ([100, 13], [50, 95]);     # [kills, nimbus effect], strongest first (armor_set_nimbus effects)
my %GH_PLAYER_RACES = map { $_ => 1 } (1 .. 12, 128, 130, 330, 522);

# Raid portal kill: +1 kill and the best tier for each guild with credited members (same switch rule as Infamy)
sub GuildTrophyRecord {
	my ($char_ids, $tier, $boss_id) = @_;
	return if !$char_ids || !@$char_ids || !$boss_id;
	my $dbh = plugin::GuildHallsDB() or return;
	my ($known) = $dbh->selectrow_array("SELECT COUNT(*) FROM nms_guild_trophy_bosses WHERE boss_id = ?", undef, $boss_id);
	if ($known) {
		my $enabled = plugin::GuildHallsEnabled();
		my $marks = join(',', ('?') x @$char_ids);
		my $sth = $dbh->prepare(
			"SELECT gm.guild_id, a.status FROM guild_members gm
			 JOIN character_data c ON c.id = gm.char_id JOIN account a ON a.id = c.account_id
			 WHERE gm.char_id IN ($marks)");
		$sth->execute(@$char_ids);
		my %guilds;
		while (my ($guild_id, $status) = $sth->fetchrow_array()) {
			next if !$guild_id || (!$enabled && $status < $GH_GM_STATUS);
			$guilds{$guild_id} = 1;
		}
		foreach my $guild_id (keys %guilds) {
			$dbh->do("INSERT INTO nms_guild_trophy_records (guild_id, boss_id, best_tier, kills, last_kill) VALUES (?, ?, ?, 1, NOW())
				ON DUPLICATE KEY UPDATE kills = kills + 1, best_tier = GREATEST(best_tier, VALUES(best_tier)), last_kill = NOW()",
				undef, $guild_id, $boss_id, $tier);
		}
	}
	$dbh->disconnect();
}

# A trophy's look from its row (boss_id, name, race, gender, texture, helmtexture, size, best_tier, kills)
sub GuildTrophyLook {
	my $r = shift;
	my ($boss_id, $name, $race, $gender, $texture, $helm, $size, $tier, $kills) = @$r;
	$tier = 5 if $tier > 5;
	$tier = 1 if $tier < 1;
	my $base = $size * 0.25;
	$base = 3 if $base < 3;
	$base = 6 if $base > 6;
	my ($mult) = map { $_->[1] } grep { $kills >= $_->[0] } @GH_TROPHY_SIZE;
	my ($glow) = map { $_->[1] } grep { $kills >= $_->[0] } @GH_TROPHY_GLOW;
	return {
		race => $race, gender => $gender, texture => $texture, helm => $helm,
		size => sprintf("%.2f", $base * ($mult || 1)), glow => $glow || 0, tier => $tier,
		name => $name,
		last => sprintf("%s - %d kill%s", $GH_TROPHY_TIER{$tier}{name}, $kills, $kills == 1 ? '' : 's'),
	};
}

sub GuildTrophyLookKey {
	my $l = shift;
	return join(',', @$l{qw(race gender texture helm size glow tier name last)});
}

# The trophy NPCs in this zone: boss id => npc
sub GuildTrophyNPCs {
	my %npcs;
	foreach my $npc (plugin::val('$entity_list')->GetNPCList()) {
		next if !$npc || $npc->GetNPCTypeID() != $GH_TROPHY_NPC || !$npc->EntityVariableExists($GH_TROPHY_VAR);
		$npcs{ $npc->GetEntityVariable($GH_TROPHY_VAR) } = $npc;
	}
	return %npcs;
}

my $GH_TROPHY_SQL = "SELECT t.boss_id, b.name, b.race, b.gender, b.texture, b.helmtexture, b.size,
	COALESCE(r.best_tier, 1), COALESCE(r.kills, 0), t.x, t.y, t.z, t.heading
	FROM nms_guild_trophies t JOIN nms_guild_trophy_bosses b ON b.boss_id = t.boss_id
	LEFT JOIN nms_guild_trophy_records r ON r.guild_id = t.guild_id AND r.boss_id = t.boss_id";

sub GuildTrophySpawnOne {
	my $r = shift;   # $GH_TROPHY_SQL row
	my ($x, $y, $z, $h) = @$r[9 .. 12];
	my $look = plugin::GuildTrophyLook($r);
	my $id  = quest::spawn2($GH_TROPHY_NPC, 0, 0, $x, $y, $z, $h);
	my $npc = $id ? plugin::val('$entity_list')->GetNPCByID($id) : undef;
	return if !$npc;
	$npc->SetEntityVariable($GH_TROPHY_VAR, "$r->[0]");
	$npc->SetEntityVariable($GH_TROPHY_LOOK, plugin::GuildTrophyLookKey($look));
	$npc->SendIllusion(plugin::GuildHallsInt($look->{race}), plugin::GuildHallsInt($look->{gender}),
		plugin::GuildHallsInt($look->{texture}), plugin::GuildHallsInt($look->{helm}));
	$npc->ChangeSize($look->{size} + 0);
	(my $plate = $look->{name}) =~ s/[^A-Za-z' `-]//g;
	$plate =~ s/ /_/g;
	$npc->TempName($plate);
	$npc->ChangeLastName($look->{last});
	if ($GH_PLAYER_RACES{ $look->{race} }) {
		$npc->WearChange($_, plugin::GuildHallsInt($look->{texture}), $GH_TROPHY_TIER{ $look->{tier} }{tint}) foreach 0 .. 6;
	}
	$npc->AddNimbusEffect($look->{glow}) if $look->{glow};
}

# Hall Doorman's timer: make the hall's trophies match the guild's placed ones and their records
sub GuildHallTrophySpawn {
	my $instance_id = shift;
	return if !$instance_id;
	my $guild_id = quest::get_data("gh_hall_guild_$instance_id") or return;
	my $dbh = plugin::GuildHallsDB() or return;
	my $rows = $dbh->selectall_arrayref("$GH_TROPHY_SQL WHERE t.guild_id = ? AND t.zone = ?",
		undef, $guild_id, plugin::val('$zonesn'));
	$dbh->disconnect();

	my %npcs = plugin::GuildTrophyNPCs();
	my %want = map { $_->[0] => $_ } @{ $rows || [] };
	foreach my $boss_id (keys %npcs) {
		my $r = $want{$boss_id};
		if (!$r || $npcs{$boss_id}->GetEntityVariable($GH_TROPHY_LOOK) ne plugin::GuildTrophyLookKey(plugin::GuildTrophyLook($r))) {
			$npcs{$boss_id}->Depop();
			delete $npcs{$boss_id};
		}
	}
	foreach my $boss_id (keys %want) {
		plugin::GuildTrophySpawnOne($want{$boss_id}) if !$npcs{$boss_id};
	}
}

# Guild Steward: the trophies the guild has earned. Returns 1 if $text was a trophy store command.
sub GuildTrophyStore {
	my ($client, $text) = @_;
	return 0 if $text !~ /^(trophies|trophy buy \d+)$/i;
	my $guild_id = $client->GuildID() or return 0;
	my $dbh = plugin::GuildHallsDB() or return 1;
	my (undef, $treasury, $tier) = plugin::GuildHallsGetGuild($dbh, $guild_id);
	my $leader = plugin::GuildHallsIsLeader($dbh, $guild_id, $client->CharacterID());

	if ($text =~ /^trophies$/i) {
		my $rows = $dbh->selectall_arrayref(
			"SELECT b.boss_id, b.name, r.best_tier, r.kills, t.boss_id IS NOT NULL, t.zone
			 FROM nms_guild_trophy_records r JOIN nms_guild_trophy_bosses b ON b.boss_id = r.boss_id
			 LEFT JOIN nms_guild_trophies t ON t.guild_id = r.guild_id AND t.boss_id = r.boss_id
			 WHERE r.guild_id = ? ORDER BY r.best_tier DESC, b.name", undef, $guild_id) || [];
		$client->Message(15, sprintf("Boss trophies: one for each raid portal boss your guild has slain, %s platinum each. "
			. "A trophy shows the guild's best raid tier (Bronze to Void), grows at 10 and 25 kills and glows at 50 and 100.",
			plugin::GuildHallsCommify($GH_TROPHY_PRICE)));
		$client->Message(0, "  Your guild hasn't slain a raid portal boss yet.") if !@$rows;
		foreach my $r (@$rows) {
			my ($boss_id, $name, $best, $kills, $owned, $zone) = @$r;
			my $line = sprintf("  %s: %s, %d kill%s", $name, $GH_TROPHY_TIER{$best > 5 ? 5 : $best}{name}, $kills, $kills == 1 ? '' : 's');
			if ($owned) {
				$line .= $zone ? " (in your hall)" : " (in storage: place it with /say trophy)";
			} elsif ($leader && $tier) {
				$line .= " " . plugin::GuildDecorLink("trophy buy $boss_id", "buy");
			}
			$client->Message(0, $line);
		}

	} elsif ($text =~ /^trophy buy (\d+)$/i) {
		my $boss_id = $1;
		my $error = '';
		my ($name) = $dbh->selectrow_array(
			"SELECT b.name FROM nms_guild_trophy_records r JOIN nms_guild_trophy_bosses b ON b.boss_id = r.boss_id
			 WHERE r.guild_id = ? AND r.boss_id = ?", undef, $guild_id, $boss_id);
		$error = "Only your guild's leader may buy trophies." if !$leader;
		$error ||= "Trophies go in a guild hall. Buy a hall first." if !$tier;
		$error ||= "Your guild hasn't slain that one in the raid portal." if !$name;
		if (!$error) {
			$dbh->begin_work();
			my $new = $dbh->do("INSERT IGNORE INTO nms_guild_trophies (guild_id, boss_id) VALUES (?, ?)", undef, $guild_id, $boss_id);
			my $paid = $new == 1 ? $dbh->do("UPDATE nms_guild_halls SET treasury = treasury - ? WHERE guild_id = ? AND treasury >= ?",
				undef, $GH_TROPHY_PRICE, $guild_id, $GH_TROPHY_PRICE) : 0;
			if ($new != 1) {
				$error = "Your guild already has that trophy.";
			} elsif ($paid != 1) {
				$error = sprintf("A trophy costs %s platinum, more than your treasury holds.", plugin::GuildHallsCommify($GH_TROPHY_PRICE));
			}
			if ($error) {
				$dbh->rollback();
			} else {
				$dbh->do("INSERT INTO nms_guild_treasury_log (guild_id, char_id, amount, reason) VALUES (?, ?, ?, ?)",
					undef, $guild_id, $client->CharacterID(), -$GH_TROPHY_PRICE, substr("trophy $name", 0, 64));
				$dbh->commit();
				plugin::GuildHallsTell($guild_id, sprintf("%s buys a trophy for the hall: %s, %s platinum.",
					$client->GetCleanName(), $name, plugin::GuildHallsCommify($GH_TROPHY_PRICE)));
			}
		}
		$client->Message($error ? 13 : 15, $error || "Bought. It waits in your guild's storage: place it in your hall with /say trophy.");
	}

	$dbh->disconnect();
	return 1;
}

# Hall player script EVENT_SAY: "trophy" commands for the leader and officers in their own hall.
# Returns 1 if $text was a trophy command.
sub GuildTrophyCommand {
	my ($client, $text) = @_;
	return 0 if $text !~ /^troph(?:y|ies)(?:\s|$)/i;

	my $instance_id = plugin::val('$instanceid') || 0;
	my $guild_id    = $client->GuildID();
	if (!$instance_id || plugin::val('$instanceversion') != $GH_HALL_VERSION
		|| !$guild_id || quest::get_data("gh_hall_guild_$instance_id") ne "$guild_id") {
		$client->Message(13, "Trophies can only be placed in your own guild's hall.");
		return 1;
	}
	if (!plugin::GuildDecorIsOfficer($client)) {
		$client->Message(13, "Only your guild's leader and officers can place trophies.");
		return 1;
	}

	my $zone = plugin::val('$zonesn');
	my $dbh = plugin::GuildHallsDB() or return 1;

	if ($text =~ /^troph(?:y|ies)$/i) {
		my $rows = $dbh->selectall_arrayref(
			"SELECT t.boss_id, b.name, t.zone FROM nms_guild_trophies t JOIN nms_guild_trophy_bosses b ON b.boss_id = t.boss_id
			 WHERE t.guild_id = ? ORDER BY b.name", undef, $guild_id) || [];
		$client->Message(15, @$rows ? "Your guild's trophies. Stand where one should go, facing the way it should face:"
			: "Your guild has no trophies. The Guild Steward in the Bazaar sells them for raid portal bosses you've slain.");
		foreach my $r (@$rows) {
			my ($boss_id, $name, $at) = @$r;
			$client->Message(0, "  $name " . (defined $at && $at eq $zone
				? plugin::GuildDecorLink("trophy edit $boss_id", "edit")
				: "(stored) " . plugin::GuildDecorLink("trophy move $boss_id", "place")));
		}

	} elsif ($text =~ /^trophy edit (\d+)$/i) {
		plugin::GuildTrophyMenu($client, $1, "");

	} elsif ($text =~ /^trophy (turn|move|remove) (\d+)(?: (-?\d+))?$/i) {
		my ($action, $boss_id, $amount) = (lc $1, $2, $3 || 0);
		my $row = $dbh->selectrow_hashref("SELECT * FROM nms_guild_trophies WHERE guild_id = ? AND boss_id = ?",
			undef, $guild_id, $boss_id);
		if (!$row) {
			$client->Message(13, "Your guild doesn't have that trophy.");
		} elsif ($action ne 'move' && (!defined $row->{zone} || $row->{zone} ne $zone)) {
			$client->Message(13, "That trophy isn't in this hall.");
		} else {
			my %npcs = plugin::GuildTrophyNPCs();
			$npcs{$boss_id}->Depop() if $npcs{$boss_id};
			if ($action eq 'remove') {
				$dbh->do("UPDATE nms_guild_trophies SET zone = NULL WHERE guild_id = ? AND boss_id = ?", undef, $guild_id, $boss_id);
				$client->Message(15, "Removed. It's back in your guild's storage.");
			} else {
				if ($action eq 'turn') {
					my $h = ($row->{heading} + $amount * 512 / 360) % 512;
					$dbh->do("UPDATE nms_guild_trophies SET heading = ? WHERE guild_id = ? AND boss_id = ?", undef, $h, $guild_id, $boss_id);
				} else {
					$dbh->do("UPDATE nms_guild_trophies SET zone = ?, x = ?, y = ?, z = ?, heading = ? WHERE guild_id = ? AND boss_id = ?",
						undef, $zone, $client->GetX(), $client->GetY(), $client->GetZ(), $client->GetHeading(), $guild_id, $boss_id);
				}
				my $spawn = $dbh->selectrow_arrayref("$GH_TROPHY_SQL WHERE t.guild_id = ? AND t.boss_id = ?", undef, $guild_id, $boss_id);
				plugin::GuildTrophySpawnOne($spawn) if $spawn;
				plugin::GuildTrophyMenu($client, $boss_id, $action eq 'turn' ? "Turned." : "It stands where you stand.");
			}
		}
	} else {
		$client->Message(13, "Say 'trophy' for your guild's trophies.");
	}

	$dbh->disconnect();
	return 1;
}

sub GuildTrophyMenu {
	my ($client, $boss_id, $prefix) = @_;
	$client->Message(15, ($prefix ? "$prefix " : "") . "Adjust it:");
	$client->Message(0, join("  ",
		plugin::GuildDecorLink("trophy turn $boss_id -45", "turn left"),
		plugin::GuildDecorLink("trophy turn $boss_id 45", "turn right"),
		plugin::GuildDecorLink("trophy turn $boss_id 180", "turn around"),
		plugin::GuildDecorLink("trophy move $boss_id", "move here"),
		plugin::GuildDecorLink("trophy remove $boss_id", "remove"),
		plugin::GuildDecorLink("trophy", "all trophies")));
}

# Trophies placed in any zone but $zone go back to storage (the guild moved to another hall zone)
sub GuildTrophyReturnOthers {
	my ($guild_id, $zone) = @_;
	my $dbh = plugin::GuildHallsDB() or return;
	$dbh->do("UPDATE nms_guild_trophies SET zone = NULL WHERE guild_id = ? AND zone IS NOT NULL AND zone <> ?", undef, $guild_id, $zone);
	$dbh->disconnect();
}
