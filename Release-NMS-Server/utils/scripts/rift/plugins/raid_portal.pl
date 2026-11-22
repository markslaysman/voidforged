# Raid portal scaling and payout, called from global_npc.pl for every NPC in a version 50 instance.
# The settings match rift_config.lua at the raid tier's solo tier. See docs/raids/RAID_PORTAL.md.

my $RAID_CONTROLLER = 1200070;
my $RAID_EXIT       = 1200009;  # Rift_Portal: hail to return to The Void
my $RAID_CURRENCY   = 3;        # Chronal Prisms
my $RAID_VERSION    = 50;
my $RAID_EXPIRES    = "7200";

# Bosses fought together: the portal boss and its partners must all be dead before the raid is paid.
# Vallon Zek calls Tallon Zek in at 50% (quests/potimeb/v50).
my %RAID_PARTNERS = (
	223078 => [223077],  # Vallon Zek: Tallon Zek
);

sub RaidPortalInfo {
	my $instance_id = shift;
	return () if !$instance_id;
	my $raw = quest::get_data("raid_instance_$instance_id");
	return ($raw =~ /^(\d+),(\d+),(\d+),(\d+)$/) ? ($1, $2, $3, $4) : ();
}

sub RaidPortalByTier {
	my ($base, $per_tier, $max, $solo_tier) = @_;
	my $value = int($base + $per_tier * $solo_tier);
	return plugin::RaidPortalInt($value > $max ? $max : $value);
}

# perlbind only accepts an integer argument from an integer scalar, and int() can leave a float
sub RaidPortalInt {
	return sprintf("%d", shift) + 0;
}

sub RaidPortalSpawn {
	my $npc = shift;
	return if plugin::val('$instanceversion') != $RAID_VERSION;

	my ($tier, $size, $boss_id, $spellscale) = plugin::RaidPortalInfo(plugin::val('$instanceid'));
	return if !$tier;

	my $npc_id = $npc->GetNPCTypeID();
	return if $npc_id == $RAID_CONTROLLER || $npc_id == $RAID_EXIT;
	# Player pets (summoned, charmed-to-pet, swarm) spawn here too: leave them alone
	return if $npc->IsPet() || $npc->GetOwnerID() || $npc->GetSwarmOwner();

	# The solo Rift Guardian at tier x 100, then raised by raid size: HP x members, melee damage
	# +10% per member after the first (at most +100%). Spells scale with the tier only, like a
	# Guardian's (spellscale 100 x its damage factor); the bucket's spellscale field is not used.
	my $solo_tier  = $tier * 100;
	my $steps      = $solo_tier - 1;
	my $dmg_factor = 1 + 0.10 * $steps;
	my $size_dmg   = 1 + 0.10 * ($size - 1);
	$size_dmg = 2 if $size_dmg > 2;

	# HP x20 and AC x2 over the Guardian curve (2026-11-21: a 6-member T1 boss died in 10 seconds)
	my $hp  = int(34500 * (1 + 0.25 * $steps) * $size * 20);
	my $min = int(92 * $dmg_factor * $size_dmg);
	my $max = int(320 * $dmg_factor * $size_dmg);
	my $ac  = int(344 * (1 + 0.03 * $steps) * 2);
	$spellscale = int(100 * $dmg_factor);

	# Adds and helpers are set against the boss
	if ($npc_id != $boss_id) {
		$hp  = int($hp * 0.02);
		$min = int($min * 0.5);
		$max = int($max * 0.5);
	}

	$npc->ClearItemList();
	$npc->SetEntityVariable("no_loot_offers", "1"); # the loot window rolls from the loot table, not the item list
	$npc->RemoveCash();

	my $resist_add = plugin::RaidPortalByTier(0, 0.25, 100, $solo_tier);
	$npc->ModifyNPCStat("level", "70");
	$npc->ModifyNPCStat("max_hp", "$hp");
	$npc->ModifyNPCStat("min_hit", "$min");
	$npc->ModifyNPCStat("max_hit", "$max");
	$npc->ModifyNPCStat("ac", "$ac");
	$npc->ModifyNPCStat("spellscale", "$spellscale");
	$npc->ModifyNPCStat("mr", "" . ($npc->GetMR() + $resist_add));
	$npc->ModifyNPCStat("fr", "" . ($npc->GetFR() + $resist_add));
	$npc->ModifyNPCStat("cr", "" . ($npc->GetCR() + $resist_add));
	$npc->ModifyNPCStat("pr", "" . ($npc->GetPR() + $resist_add));
	$npc->ModifyNPCStat("dr", "" . ($npc->GetDR() + $resist_add));
	$npc->ModifyNPCStat("heroic_strikethrough", "" . plugin::RaidPortalByTier(0, 0.05, 25, $solo_tier));

	$npc->SetSpecialAbility(43, 1);  # Casting Resist Difficulty
	$npc->SetSpecialAbilityParam(43, 0, 0 - plugin::RaidPortalByTier(400, 2.8, 1200, $solo_tier));
	$npc->SetSpecialAbility(44, 1);  # Counter Avoid Damage
	$npc->SetSpecialAbilityParam(44, 0, plugin::RaidPortalByTier(0, 0.1, 20, $solo_tier));

	# Every NPC in a raid instance: no charm, fear or blind (blind needs the zone build of 2026-11-20)
	$npc->SetSpecialAbility(14, 1);  # Charm Immunity
	$npc->SetSpecialAbility(17, 1);  # Fear Immunity
	$npc->SetSpecialAbility(21, 1);  # Fleeing Immunity: no running at low health (2026-11-22)
	$npc->SetEntityVariable("immune_blind", "1");

	# The portal boss and its partners are KOS: faction -4 attacks every player on sight (aggro range, line of
	# sight) whatever their faction standing, and is allied with other -4 NPCs.
	if ($npc_id == $boss_id || grep { $_ == $npc_id } map { @$_ } values %RAID_PARTNERS) {
		$npc->SetNPCFactionID(-4);
	}

	$npc->Heal();
}

# Only the portal boss pays, once, to every member assigned when the instance was created.
# A member who isn't in the zone collects on their next zone-in (RaidPortalClaim).
sub RaidPortalDeath {
	my ($npc, $x, $y, $z) = @_;
	return if plugin::val('$instanceversion') != $RAID_VERSION;

	my $instance_id = plugin::RaidPortalInt(plugin::val('$instanceid'));
	my ($tier, $size, $boss_id, $spellscale) = plugin::RaidPortalInfo($instance_id);
	return if !$tier;

	# The portal boss or one of its partners; pay only once none of the others is still up
	my $dead_id = $npc->GetNPCTypeID();
	my @group   = ($boss_id, @{ $RAID_PARTNERS{$boss_id} || [] });
	return if !grep { $_ == $dead_id } @group;
	my $entity_list = plugin::val('$entity_list');
	foreach my $id (@group) {
		next if $id == $dead_id;
		return if $entity_list->IsMobSpawnedByNpcTypeID($id);
	}

	return if quest::get_data("raid_paid_$instance_id") ne '';
	quest::set_data("raid_paid_$instance_id", "1", $RAID_EXPIRES);

	my @char_ids = (quest::GetCharactersInInstance($instance_id) =~ /\((\d+)\)/g);

	# The whole server hears about it, in yellow. The number is the raid tier's solo tier (tier x 100).
	my $players = scalar(@char_ids);
	quest::worldwidemessage(15, $npc->GetCleanName() . " Rift (" . ($tier * 100) . ") has been defeated by $players "
		. ($players == 1 ? "player" : "players"));

	my $amount      = 1 << $tier;
	foreach my $char_id (@char_ids) {
		quest::delete_data("raid_active_$char_id");

		my $member = $entity_list->GetClientByCharID($char_id + 0);
		if ($member) {
			$member->AddAlternateCurrencyValue($RAID_CURRENCY, $amount);
			$member->Message(15, "You receive $amount Chronal Prisms. Hail the portal to return to The Void.");
			plugin::RaidPortalRecordClear($member, $tier);
			plugin::RaidPortalAddScore($member, $tier);
		} else {
			my $pending = quest::get_data("raid_fragments_pending_$char_id") || 0;
			quest::set_data("raid_fragments_pending_$char_id", "" . ($pending + $amount));
			my $cleared = quest::get_data("raid_cleared_pending_$char_id") || 0;
			quest::set_data("raid_cleared_pending_$char_id", "$tier") if $tier > $cleared;
			my $score = quest::get_data("raid_score_pending_$char_id") || 0;
			quest::set_data("raid_score_pending_$char_id", "" . ($score + $tier));
		}
	}

	quest::spawn2($RAID_EXIT, 0, 0, $x + 5, $y + 5, $z, $npc->GetHeading());

	# Guild Infamy for every assigned member, by guild (plugins/guild_halls.pl)
	plugin::GuildInfamyRaid(\@char_ids, $tier, $boss_id, $npc->GetCleanName());
}

# Character-scoped raid_cleared (highest raid tier cleared) unlocks that tier at the Prism_Augmenter
sub RaidPortalRecordClear {
	my ($client, $tier) = @_;
	my $cleared = $client->GetBucket("raid_cleared") || 0;
	return if $tier <= $cleared;
	$client->SetBucket("raid_cleared", "$tier");
	my $rift_need = $tier * 100;
	$client->Message(15, "Raid tier $tier cleared: the Prism Augmenter in The Void offers tier $tier augments once your deepest Fracture reaches Tier $rift_need.");
	plugin::RaidPortalSyncVendor($client);
}

# The Prism Augmenter sells raid tier N once BOTH raid tier N is cleared AND the character's deepest rift is at least
# tier N x 100. Merchant lists check one bucket, so raid_vendor_tier holds the lower of the two. Synced on every
# zone-in (RaidPortalClaim) and on a raid clear; a new rift depth lands on the next zone-in (back to The Void).
sub RaidPortalSyncVendor {
	my $client  = shift;
	my $raid    = ($client->GetBucket("raid_cleared") || 0) + 0;
	my $deepest = (quest::get_data("gr_deepest_" . $client->CharacterID()) || 0) + 0;
	my $rift    = ($client->GetBucket("rift_deepest") || 0) + 0;
	$deepest = $rift if $rift > $deepest;
	my $by_rift = int($deepest / 100);
	my $tier    = $raid < $by_rift ? $raid : $by_rift;
	my $old     = $client->GetBucket("raid_vendor_tier");
	$client->SetBucket("raid_vendor_tier", "$tier") if !defined($old) || $old eq '' || $old + 0 != $tier;
}

# Character-scoped raid_score: every raid portal clear adds its raid tier. It grows the Prismatic Core (the Chronal
# Heart's augment, built by the server: zone/dynamic_items.cpp RaidCorePower), held to 100 x raid_cleared.
sub RaidPortalAddScore {
	my ($client, $amount) = @_;
	my $score = ($client->GetBucket("raid_score") || 0) + $amount;
	$client->SetBucket("raid_score", "$score");
	# SyncRiftHeart is new in the 2026-11-21 server build
	eval { $client->SyncRiftHeart(); };
}

sub RaidPortalClaim {
	my $client  = shift;
	my $char_id = $client->CharacterID();

	my $tier = quest::get_data("raid_cleared_pending_$char_id");
	if ($tier) {
		quest::delete_data("raid_cleared_pending_$char_id");
		plugin::RaidPortalRecordClear($client, $tier + 0);
	}

	my $score = quest::get_data("raid_score_pending_$char_id");
	if ($score) {
		quest::delete_data("raid_score_pending_$char_id");
		plugin::RaidPortalAddScore($client, $score + 0);
	}

	plugin::RaidPortalSyncVendor($client);

	my $key    = "raid_fragments_pending_$char_id";
	my $amount = quest::get_data($key);
	return if !$amount;
	$amount += 0;

	quest::delete_data($key);
	$client->AddAlternateCurrencyValue($RAID_CURRENCY, $amount);
	$client->Message(15, "You receive $amount Chronal Prisms from a raid you helped finish.");
}

# Greater Rift clears owed to a member who wasn't in the zone when the Guardian died (rift_core.lua
# rift.add_pending). Pays the shards, platinum and deepest-tier progress the in-zone members got.
sub RiftClaim {
	my $client  = shift;
	my $char_id = $client->CharacterID();
	my $key     = "gr_pending_$char_id";
	my $raw     = quest::get_data($key);
	return if !$raw;
	quest::delete_data($key);

	# Lowest tier first, so the deepest tier can climb one step per clear
	my @entries = sort { $a->[0] <=> $b->[0] } map { [split /,/] } grep { $_ ne '' } split /;/, $raw;
	foreach my $entry (@entries) {
		my ($tier, $shards, $platinum, $instance_id, $fortune_id, $fortune_pct, $max_tier, $announce_every,
			$currency, $deepest_bucket) = @$entry;
		next if !$tier;

		# Chronal Fortune bought for that rift: bucket "<instance id>|<tribute id>:<tier>,..."
		my $bonus = 0;
		my $tributes = $client->GetBucket("chronal_tributes") || '';
		if ($fortune_id && $fortune_pct && $tributes =~ /^(\d+)\|(.*)$/ && $1 == $instance_id) {
			foreach my $pair (split /,/, $2) {
				my ($id, $t) = split /:/, $pair;
				$bonus = int($shards * $t * $fortune_pct / 100) if $id && $id == $fortune_id;
			}
		}
		$shards += $bonus;

		$client->AddAlternateCurrencyValue($currency + 0, $shards + 0);
		$client->AddMoneyToPP(0, 0, 0, $platinum + 0, 1) if $platinum > 0;
		$client->Message(15, "You receive $shards Chronal Shards"
			. ($platinum > 0 ? " and $platinum platinum" : "") . " from a Tier $tier Fracture you helped seal.");

		plugin::RiftRecordClear($client, $tier + 0, $max_tier + 0, $announce_every + 0, $deepest_bucket);
	}
}

# Same rule as rift_core.lua record_clear: one step past the deepest tier, deeper clears are banked in
# gr_banked_<char id> and pulled in once the deepest reaches the tier below them.
sub RiftRecordClear {
	my ($client, $tier, $max_tier, $announce_every, $deepest_bucket) = @_;
	my $char_id    = $client->CharacterID();
	my $banked_key = "gr_banked_$char_id";
	my $deepest    = (quest::get_data("gr_deepest_$char_id") || 0) + 0;
	my %banked     = map { $_ => 1 } grep { /^\d+$/ } split /,/, (quest::get_data($banked_key) || '');
	my $save = sub {
		my @list = sort { $a <=> $b } keys %banked;
		if (@list) { quest::set_data($banked_key, join(',', @list)); } else { quest::delete_data($banked_key); }
	};

	if ($tier > $deepest + 1) {
		if (!$banked{$tier}) { $banked{$tier} = 1; $save->(); }
		$client->Message(15, "The Tier $tier clear was beyond your own reach; your deepest remains Tier $deepest. "
			. "It is banked: it counts once your deepest reaches Tier " . ($tier - 1) . ".");
		return;
	}
	return if $tier != $deepest + 1;

	my $new = $tier;
	$new++ while $banked{$new + 1} && $new < $max_tier;
	delete $banked{$_} foreach grep { $_ <= $new } keys %banked;
	$save->();

	quest::set_data("gr_deepest_$char_id", "$new");
	$client->SetBucket($deepest_bucket, "$new") if $deepest_bucket;
	eval { $client->SyncRiftHeart(); };
	$client->Message(15, "Your banked clears carry you forward from Tier $tier to Tier $new.") if $new > $tier;
	my $next = $new + 1 > $max_tier ? $max_tier : $new + 1;
	$client->Message(15, "Your deepest Fracture is now Tier $new. Tier $next is open to you.");
	if ($announce_every > 0 && int($new / $announce_every) > int($deepest / $announce_every)) {
		quest::worldwidemessage(15, $client->GetCleanName() . " has completed Chronal Rift "
			. (int($new / $announce_every) * $announce_every));
	}
}

return 1;
