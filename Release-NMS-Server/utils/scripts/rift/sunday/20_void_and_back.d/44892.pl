# Void Portal (AA "Void and Back", 17830): a copy of Bazaar and Back (spells/5824.pl) for The Void.
# Outside The Void: saves where you are and takes you to the rift return spot. Inside The Void: takes you back to
# the saved spot (or your bind point if none). Own buckets, so it never mixes with Bazaar and Back's Return-* spot.
# Needs The Void unlocked (account bucket pop.flags.maelin = 1, same check as global_player.pl); GMs always pass.
# xereau/TaurusEQ "Void and Back AA", user go 2026-12-17.
my $VOID_ID = 459;
my @HUB     = (25.33, 78.03, 1.21, 241.75);   # rift_config.lua hub (map waypoint)

sub EVENT_SPELL_EFFECT_CLIENT {
    my $client = plugin::val('$client');
    return unless $client;

    # Blocked inside Hold the Line (Anguish instance version 60, laststand_config.lua), user 2026-12-17.
    if ($zoneid == 317 && $instanceversion == 60) {
        $client->Message(13, "The Void cannot reach you while you Hold the Line.");
        return;
    }

    if ($zoneid != $VOID_ID) {
        if (!$client->GetGM() && (($client->GetAccountBucket('pop.flags.maelin') || 0) != 1)) {
            $client->Message(13, "The Void does not answer you yet. Earn access to the Plane of Time first.");
            return;
        }
        $client->SetBucket("VoidBack-X", $client->GetX());
        $client->SetBucket("VoidBack-Y", $client->GetY());
        $client->SetBucket("VoidBack-Z", $client->GetZ());
        $client->SetBucket("VoidBack-H", $client->GetHeading());
        $client->SetBucket("VoidBack-Zone", $zoneid);
        $client->SetBucket("VoidBack-Instance", $instanceid);
        $client->MovePC($VOID_ID, $HUB[0] + int(rand(11)) - 5, $HUB[1] + int(rand(11)) - 5, $HUB[2], $HUB[3]);
        return;
    }

    my ($x, $y, $z, $h, $zone, $inst) = map { $client->GetBucket("VoidBack-$_") } qw(X Y Z H Zone Instance);
    if (defined($zone) && $zone ne '' && defined($x) && $x ne '' && defined($y) && $y ne '' && defined($z) && $z ne '') {
        $client->DeleteBucket("VoidBack-$_") for qw(X Y Z H Zone Instance);
        $client->MovePCInstance($zone, ($inst || 0), $x, $y, $z, ($h || 0));
    } else {
        $client->MovePCInstance($client->GetBindZoneID(), 0, $client->GetBindX(), $client->GetBindY(),
            $client->GetBindZ(), $client->GetBindHeading());
    }
}
