# Companions: headless bot characters a GM calls to their side. The bot groups with its owner, assists,
# follows through zones and rifts; the owner makes all gear and AA choices on the bot's own login.
#
#   #companion                    list who may be called and who is out
#   #companion <Name>             call Name: the launcher on the box logs the bot in, it lands next to you
#   #companion leave <Name|all>   send one (or all of yours) home: the bot camps out
#
# State lives in global data buckets (the launcher on the box reads them):
#   companion_allowed        "Name1,Name2"  who may be called (set by hand, not in this file)
#   companion_want_<name>    "<owner>"      the bot should be online and with this owner
#   companion_loc_<owner>    "zone|instance|x|y|z|h"  where the owner last zoned in
#   companion_moved_<name>   "<loc>"        a move just sent there (short guard against loops)
#
# Moves are made by the companion's own zone (a repeating timer on the companion: every 10 s it checks
# where its owner last zoned in and goes there).  quest::crosszonemove*bycharid can't be used: the world
# handler drops every move whose client name is empty (Strings::IsNumber("") is true), so it never arrives.

my $COMPANION_MIN_STATUS = 80;

sub CompanionAllowed {
	my %ok;
	foreach my $n (split /\s*,\s*/, (quest::get_data("companion_allowed") || "")) {
		$ok{lc $n} = ucfirst(lc $n) if $n ne "";
	}
	return %ok;
}

sub CompanionOwnerLoc {
	my $client = shift;
	my $zsn = quest::GetZoneShortName($client->GetZoneID());
	return join("|", $zsn, $client->GetInstanceID(),
		int($client->GetX()), int($client->GetY()), int($client->GetZ()), int($client->GetHeading()));
}

# Move this companion (a client in the current zone) to $loc.
sub CompanionSend {
	my ($client, $loc) = @_;
	my ($zsn, $inst, $x, $y, $z, $h) = split /\|/, $loc;
	my $zid = quest::GetZoneID($zsn);
	return 0 unless $zid;
	quest::set_data("companion_moved_" . lc($client->GetCleanName()), $loc, "30");
	if ($inst) {
		$client->MovePCInstance($zid, $inst, $x, $y, $z, $h);
	} else {
		$client->MovePC($zid, $x, $y, $z, $h);
	}
	return 1;
}

# EVENT_SAY: returns 1 if the text was a #companion command.
sub CompanionCommand {
	my ($client, $text) = @_;
	return 0 unless $text =~ /^#companion\b\s*(.*)$/i;
	my $args = $1;
	if ($client->Admin() < $COMPANION_MIN_STATUS) {
		$client->Message(13, "You can't call companions.");
		return 1;
	}
	my $owner = $client->GetCleanName();
	my %ok = CompanionAllowed();

	if ($args =~ /^\s*(list)?\s*$/i) {
		if (!%ok) {
			$client->Message(15, "No companions are set up (bucket companion_allowed is empty).");
			return 1;
		}
		foreach my $lc (sort keys %ok) {
			my $with = quest::get_data("companion_want_$lc");
			$client->Message(15, "$ok{$lc}: " . ($with ? "out with $with" : "home"));
		}
		$client->Message(15, "#companion <Name> to call one, #companion leave <Name|all> to send them home.");
		return 1;
	}

	if ($args =~ /^\s*leave\s+(\S+)\s*$/i) {
		my $who = lc $1;
		my @sent;
		foreach my $lc (sort keys %ok) {
			next unless $who eq "all" || $who eq $lc;
			my $with = quest::get_data("companion_want_$lc");
			next unless $with && lc($with) eq lc($owner);
			quest::delete_data("companion_want_$lc");
			push @sent, $ok{$lc};
		}
		$client->Message(15, @sent ? join(", ", @sent) . " will camp out shortly." : "None of your companions match '$1'.");
		return 1;
	}

	if ($args =~ /^\s*(\S+)\s*$/) {
		my $lc = lc $1;
		if (!$ok{$lc}) {
			$client->Message(13, "'$1' is not a companion. #companion lists them.");
			return 1;
		}
		if ($lc eq lc($owner)) {
			$client->Message(13, "You can't call yourself.");
			return 1;
		}
		my $with = quest::get_data("companion_want_$lc");
		if ($with && lc($with) ne lc($owner)) {
			$client->Message(13, "$ok{$lc} is out with $with.");
			return 1;
		}
		my $loc = CompanionOwnerLoc($client);
		quest::set_data("companion_loc_" . lc($owner), $loc);
		quest::set_data("companion_want_$lc", $owner);
		# already online: its zone's timer moves it within 10 s; otherwise it moves on login
		$client->Message(15, "$ok{$lc} is coming (up to a minute if offline). /invite $ok{$lc} when they arrive.");
		return 1;
	}

	$client->Message(13, "Usage: #companion [list] | #companion <Name> | #companion leave <Name|all>");
	return 1;
}

# The owner's last zone-in spot if this companion is out and somewhere else, else "".
sub CompanionTarget {
	my $client = shift;
	my $lcme = lc $client->GetCleanName();
	my $owner = quest::get_data("companion_want_$lcme");
	return "" unless $owner;
	my $loc = quest::get_data("companion_loc_" . lc($owner));
	return "" unless $loc;
	my ($zsn, $inst) = split /\|/, $loc;
	my $here = quest::GetZoneShortName($client->GetZoneID());
	return "" if lc($zsn) eq lc($here) && $inst == $client->GetInstanceID();
	return $loc;
}

# EVENT_TIMER companion_return (repeats every 10 s while the companion is out): go to the owner's zone
# if we are somewhere else (at most 3 failed tries in 2 minutes, so a zone that keeps refusing us can't loop;
# reaching the owner clears the count, so dying over and over doesn't use it up).
sub CompanionReturn {
	my $client = shift;
	my $me = $client->GetCleanName();
	if (!quest::get_data("companion_want_" . lc($me))) {
		quest::stoptimer("companion_return");   # sent home
		return;
	}
	quest::settimer("companion_return", 10);
	my $key = "companion_tries_" . lc($me);
	my $loc = CompanionTarget($client);
	if (!$loc) {
		# with the owner: the last move worked, so it doesn't count against the try limit
		quest::delete_data($key) if quest::get_data($key);
		return;
	}
	my $tries = (quest::get_data($key) || 0) + 1;
	return if $tries > 4;
	quest::set_data($key, $tries, "120");
	if ($tries > 3) {
		$client->Message(13, "Companion: can't reach my owner's zone; trying again in 2 minutes.");
		return;
	}
	CompanionSend($client, $loc);
}

# EVENT_ENTERZONE (also runs on login): owners pull their companions along, companions go to their owner.
sub CompanionEnterZone {
	my $client = shift;
	my $me = $client->GetCleanName();
	my $lcme = lc $me;
	my %ok = CompanionAllowed();
	return unless %ok;

	# a companion: join the owner if we are somewhere else. A move sent while we are still zoning in
	# gets dropped, so wait a few seconds (EVENT_TIMER companion_return -> CompanionReturn).
	if ($ok{$lcme}) {
		quest::settimer("companion_return", 5) if quest::get_data("companion_want_$lcme");
		return;
	}

	# an owner: remember where we are; each companion's own timer brings it here
	my @mine = grep { lc(quest::get_data("companion_want_$_") || "") eq $lcme } keys %ok;
	return unless @mine;
	quest::set_data("companion_loc_$lcme", CompanionOwnerLoc($client));
}

return 1;
