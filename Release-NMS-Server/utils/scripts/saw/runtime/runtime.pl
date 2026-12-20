package SAW::Runtime;
use strict;
use warnings;
use File::Basename qw(dirname);
use JSON::PP ();
use lib dirname(__FILE__) . '/lib';
use SAW::Progress;

my ($DATA, $CFG, $PROGRESS);
my (%EVENTS, %COOLDOWN);
my $SERIAL = 0;
my $BUCKET = 'saw:progress:v1';
my $ACCESS = 'saw:wymsidale:access:v1';

sub init {
    return if $DATA;
    open my $fh, '<:raw', dirname(__FILE__) . '/data.json' or die "SAW data.json: $!";
    local $/;
    $DATA = JSON::PP::decode_json(<$fh>);
    close $fh;
    $CFG = $DATA->{config};
    $PROGRESS = SAW::Progress->new($DATA->{campaign});
}
sub message { $_[0]->Message(15, '[Stay a While] ' . $_[1]) if $_[0]; }
sub info { init(); return $CFG->{catalog}{'' . $_[0]->GetNPCTypeID()}; }
sub near {
    my ($a, $b, $radius) = @_;
    return 0 unless $a && $b;
    return (($a->GetX()-$b->GetX())**2 + ($a->GetY()-$b->GetY())**2
        + ($a->GetZ()-$b->GetZ())**2) <= $radius**2;
}
sub state { return $PROGRESS->decode($_[0]->GetBucket($BUCKET)); }
sub save {
    my ($client, $s) = @_;
    $client->SetBucket($BUCKET, $PROGRESS->encode($s));
    $client->SetBucket($ACCESS, '1') if $PROGRESS->access($s);
}
sub rewards {
    # Only called from EVENT_SAY, with quest:: initiator equal to this client.
    my ($client, $s) = @_;
    my $new = 0;
    for my $act ($PROGRESS->earned_acts($s)) {
        my $set = $CFG->{ids}{title_base} + $act;
        if (!quest::checktitle($set)) { quest::enabletitle($set); $new = 1; }
    }
    $client->NotifyNewTitlesAvailable() if $new;
    $client->SetBucket($ACCESS, '1') if $PROGRESS->access($s);
}
sub announce_result {
    my ($client, $result) = @_;
    return unless $result;
    message($client, $result->{step}{response}) if $result->{step}{response};
    if (my $q = $result->{completed}) {
        message($client, "$q->{id} complete: $q->{title}");
        message($client, $q->{dialogue}) if $q->{dialogue};
        message($client, 'Suffix earned: ' . $DATA->{campaign}{titles}[$q->{reward_act}-1])
            if $q->{reward_act};
    }
}
sub journal {
    my ($client, $s) = @_;
    my @steps = $PROGRESS->objectives($s);
    for my $step (@steps) {
        my $n = $DATA->{campaign}{nodes}{$step->{node}};
        my $site = $CFG->{sites}{$n->{site}};
        message($client, "$step->{quest_id}: $step->{label} -- $n->{name} in $site->{zone}.");
    }
    message($client, 'The chain is complete. Your Wymsidale eligibility is permanent.') if !@steps;
}
sub host_event { return $EVENTS{$_[0]->GetID()}; }
sub event_for_enemy {
    my ($npc) = @_;
    my $owner = $npc->GetEntityVariable('saw_owner');
    my $e = $EVENTS{$owner || 0} or return;
    return unless $npc->GetEntityVariable('saw_token') eq $e->{token};
    return unless $e->{mobs}{$npc->GetID()};
    return $e;
}
sub participants {
    my ($e, $el, $living) = @_;
    my $host = $el->GetNPCByID($e->{host}) or return ();
    my @out;
    for my $id (keys %{$e->{roster}}) {
        my $c = $el->GetClientByCharID($id) or next;
        next if $living && $c->GetHP() <= 0;
        my $local = near($c, $host, $CFG->{event_radius});
        if (!$local && !$living && $c->GetHP() <= 0) {
            my $corpse = $el->GetCorpseByOwner($c);
            $local = near($corpse, $host, $CFG->{event_radius});
        }
        push @out, $c if $local;
    }
    return @out;
}
sub broadcast {
    my ($e, $el, $message) = @_;
    message($_, $message) for participants($e, $el, 0);
}
sub finish {
    my ($e, $el, $success, $reason) = @_;
    return if $e->{finishing};
    $e->{finishing} = 1;
    if ($success) {
        for my $c (participants($e, $el, 0)) {
            eval {
                my $s = state($c);
                my $r = $PROGRESS->apply($s, $e->{step}, 'encounter');
                if ($r) { save($c, $s); announce_result($c, $r); message($c, 'Encounter complete. Hail the quest contact to continue.'); }
            };
            message($c, 'Progress could not be saved. Contact a GM; previous progress is intact.') if $@;
        }
    } else { broadcast($e, $el, $reason || 'Encounter reset. Your earlier progress is safe.'); }
    # Depop by instance entity ID plus ownership token, never by broad NPC type.
    for my $id (keys %{$e->{mobs}}) {
        my $m = $el->GetNPCByID($id) or next;
        $m->Depop() if $m->GetEntityVariable('saw_token') eq $e->{token};
    }
    $COOLDOWN{$e->{site}} = time() + $CFG->{retry_seconds};
    delete $EVENTS{$e->{host}};
}
sub eligible {
    my ($c, $step) = @_;
    my $s = eval { state($c) };
    return 0 unless $s;
    return scalar grep { $_->{id} eq $step && $_->{kind} eq 'encounter' } $PROGRESS->objectives($s);
}
sub join_event {
    my ($e, $c, $el) = @_;
    my $host = $el->GetNPCByID($e->{host});
    if ($e->{status} ne 'roster') { message($c, 'The encounter has begun. Join the next attempt.'); return; }
    if (!near($c, $host, $CFG->{event_radius}) || $c->GetHP() <= 0 || !eligible($c,$e->{step})) {
        message($c, 'You must be alive, nearby, and on the same encounter objective.'); return;
    }
    # A character cannot be committed to two encounters simultaneously.
    for my $other (values %EVENTS) {
        if ($other != $e && $other->{roster}{$c->CharacterID()}) {
            message($c, 'Finish or leave your other encounter first.'); return;
        }
    }
    $e->{roster}{$c->CharacterID()} = 1;
    message($c, 'Joined. Say saw_begin when everyone is ready; saw_leave removes you before combat.');
}
sub prepare {
    my ($host, $c, $step, $el) = @_;
    my $site = info($host)->{site};
    if (($COOLDOWN{$site} || 0) > time()) { message($c, 'The site is resetting. Try again shortly.'); return; }
    for my $other (values %EVENTS) {
        if ($other->{site} eq $site) { message($c, 'This site already has an event. Join at its starting NPC before it begins.'); return; }
    }
    my $e = { host=>$host->GetID(), site=>$site, step=>$step->{id}, event=>$step->{event},
        token=>time().'-'.(++$SERIAL).'-'.int(rand(1000000)), status=>'roster', roster=>{},
        created=>time(), wave=>0, mobs=>{}, mechanics=>{}, controls=>{} };
    $EVENTS{$e->{host}} = $e;
    join_event($e, $c, $el);
    if (!keys %{$e->{roster}}) { delete $EVENTS{$e->{host}}; return; }
    my $group = $c->GetGroup();
    if ($group) {
        # Iterate actual clients, avoiding GetMember casts on bot slots.
        for my $other ($el->GetClientList()) {
            my $g = $other->GetGroup();
            next unless $g && $g->GetID() == $group->GetID() && $other->CharacterID() != $c->CharacterID();
            join_event($e, $other, $el) if near($other,$host,$CFG->{event_radius}) && eligible($other,$e->{step});
        }
    }
    quest::settimer('saw_tick', 1);
    message($c, 'Roster open. Other eligible players may hail this NPC and say saw_join.');
}
sub spawn_mob {
    my ($e, $el, $spec, $role) = @_;
    my $host = $el->GetNPCByID($e->{host}) or return;
    my $index = ++$e->{spawn_index};
    my $angle = ($index % 8) * 0.7853981634;
    my $id = quest::spawn2($spec->{npc_id}, 0, 0,
        $host->GetX()+20*cos($angle), $host->GetY()+20*sin($angle), $host->GetZ(), 0);
    my $mob = $el->GetNPCByID($id || 0);
    if (!$mob) { finish($e,$el,0,'A required enemy failed to spawn; please report this encounter.'); return; }
    $mob->SetEntityVariable('saw_owner', '' . $e->{host});
    $mob->SetEntityVariable('saw_token', $e->{token});
    $e->{mobs}{$id} = { %$spec, role=>$role||'wave' };
    $mob->SetSpecialAbility(39,1) if ($spec->{profile} || '') eq 'totem';
    my @players = participants($e,$el,1);
    $mob->AddToHateList($players[0],1) if @players && ($spec->{profile} || '') ne 'totem';
    $e->{mechanics}{$id} = { next=>time()+$CFG->{mechanic_interval}, phase=>0 }
        if $spec->{mechanic};
    return $mob;
}
sub next_wave {
    my ($e, $el) = @_;
    my $waves = $DATA->{encounters}{$e->{event}}{waves};
    if ($e->{wave} >= @$waves) { finish($e,$el,1); return; }
    $e->{status} = 'combat';
    my $wave = $waves->[$e->{wave}++];
    for my $spec (@{$wave->{mobs}}) {
        spawn_mob($e,$el,$spec);
        return unless $EVENTS{$e->{host}};
    }
    broadcast($e,$el,'Wave '.$e->{wave}.' begins.');
}
sub advance {
    my ($e, $el) = @_;
    return if keys %{$e->{mobs}} || $e->{status} ne 'combat';
    my $wave = $DATA->{encounters}{$e->{event}}{waves}[$e->{wave}-1];
    if ($wave->{pause}) {
        $e->{status} = 'stabilize';
        broadcast($e,$el,'Wave clear. Hail the Ward Stabilizer and say saw_stabilize.');
    } else { next_wave($e,$el); }
}
sub unlock_king {
    my ($e,$el,$id) = @_;
    my $boss = $el->GetNPCByID($id) or return;
    $boss->SetInvul(0);
    $boss->SetSpecialAbility(39,0);
    my @players = participants($e,$el,1);
    $boss->AddToHateList($players[0],1) if @players;
    delete $e->{mechanics}{$id}{shield};
}
sub controls {
    my ($npc,$c,$key,$el) = @_;
    for my $e (values %EVENTS) {
        next unless $e->{roster}{$c->CharacterID()} && $e->{status} eq 'combat';
        next unless near($c,$el->GetNPCByID($e->{host}),$CFG->{event_radius});
        for my $id (keys %{$e->{mechanics}}) {
            my $m = $e->{mechanics}{$id};
            if ($key eq 'brazier' && ($m->{warning}||'') eq 'repossession') {
                delete $m->{warning}; delete $m->{resolve};
                $m->{next}=time()+$CFG->{mechanic_interval};
                broadcast($e,$el,'The contract burns. Repossession interrupted.'); return 1;
            }
            if ($key =~ /^ward[123]$/ && ($m->{shield}||'') eq 'stones') {
                $e->{controls}{$key}=1;
                message($c,'Ward stone activated.');
                if (keys(%{$e->{controls}}) == 3) {
                    $m->{phase}=3;
                    unlock_king($e,$el,$id);
                    broadcast($e,$el,'All three wards are restored. Finish the claimant!');
                }
                return 1;
            }
        }
    }
    message($c,'There is no active mechanic here requiring your intervention.');
    return 0;
}
sub travel {
    my ($c,$s) = @_;
    if (!$PROGRESS->access($s)) { message($c,'Complete the final audience before entering Wymsidale.'); return; }
    my $w=$CFG->{wymsidale};
    if (!$w->{enabled}) { message($c,'Your passage is secured. Wymsidale is not open yet.'); return; }
    $c->MovePC($w->{zone_id},$w->{x},$w->{y},$w->{z},$w->{heading});
}
sub say {
    my ($npc,$client,$text,$el,$zone,$instance) = @_;
    init();
    my $i=info($npc) or return;
    return if $i->{kind} ne 'node' || !near($client,$npc,$CFG->{interaction_radius});
    if (!$CFG->{enabled}) { message($client,'This quest package is awaiting placement and balance approval.'); return; }
    # Voidforged 2026-12-17: GM-only until go-live (config min_status; 0 = everyone).
    if (($CFG->{min_status} // 0) > 0 && $client->Admin() < $CFG->{min_status}) { message($client,'This tale is not ready to be told yet.'); return; }
    if ($client->GetLevel() < $CFG->{min_level}) { message($client,'You are not yet ready for this investigation.'); return; }
    my $site=$CFG->{sites}{$i->{site}};
    if ($zone ne $site->{zone} || $instance) { message($client,'This quest contact is not in its configured open-world location.'); return; }
    my $s=eval { state($client) };
    if (!$s) { message($client,'Saved progress needs GM attention; it has not been reset.'); return; }
    rewards($client,$s);
    $text =~ s/^\s+|\s+$//g;
    my $key=$i->{key};
    if ($text eq 'saw_journal') { journal($client,$s); return; }
    if ($text eq 'saw_enter' && ($key eq 'cain' || $key eq 'ritual')) { travel($client,$s); return; }
    if (my $e=host_event($npc)) {
        if ($text eq 'saw_join') { join_event($e,$client,$el); return; }
        if ($text eq 'saw_leave' && $e->{status} eq 'roster') {
            delete $e->{roster}{$client->CharacterID()};
            message($client,'You left the event roster.');
            finish($e,$el,0,'Empty roster closed.') unless keys %{$e->{roster}};
            return;
        }
        if ($text eq 'saw_begin' && $e->{status} eq 'roster' && $e->{roster}{$client->CharacterID()}) {
            for my $id (keys %{$e->{roster}}) {
                my $c=$el->GetClientByCharID($id);
                if (!$c || $c->GetHP()<=0 || !near($c,$npc,$CFG->{event_radius}) || !eligible($c,$e->{step})) {
                    message($client,'A registered player is absent or no longer eligible. They must return or leave the roster.'); return;
                }
            }
            $e->{started}=time();
            next_wave($e,$el); return;
        }
        if ($text eq 'saw_stabilize' && $e->{status} eq 'stabilize' && $e->{roster}{$client->CharacterID()}) {
            next_wave($e,$el); return;
        }
    }
    if ($text eq 'saw_use' && grep { $_ eq $key } @{$DATA->{campaign}{control_nodes}}) {
        controls($npc,$client,$key,$el); return;
    }
    if ($text eq 'saw_use' && grep { $_ eq $key } @{$DATA->{campaign}{puzzle_nodes}}) {
        my $r=$PROGRESS->puzzle($s,$key);
        if ($r) {
            save($client,$s);
            message($client,$r->{reset} ? 'Incorrect order. Start again: Calf, Pasture, Milk, Pail, Crown.'
                : $r->{advanced} ? 'The stone hums. Continue the sequence.' : 'The five stones align.');
            announce_result($client,$r) if $r->{step};
        } else { message($client,'The stones are quiet. Check your journal.'); }
        return;
    }
    my @steps=$PROGRESS->objectives($s,$key);
    if ($text =~ /^saw_do (A[1-5]\.[1-6]\.\d+\.\d+)$/) {
        my $id=$1;
        my ($step)=grep { $_->{id} eq $id } @steps;
        if (!$step) { message($client,'That objective is not available here. Hail again for current choices.'); return; }
        if ($step->{kind} eq 'encounter') { prepare($npc,$client,$step,$el); return; }
        if ($step->{kind} eq 'puzzle') { message($client,'Use each labeled stone: Calf, Pasture, Milk, Pail, Crown.'); return; }
        my $r=$PROGRESS->apply($s,$id,'talk');
        if ($r) { save($client,$s); announce_result($client,$r); rewards($client,$s); }
        return;
    }
    message($client,'Say '.quest::saylink('saw_journal',1,'journal').' to review your next objectives.');
    for my $step (@steps) { message($client,quest::saylink('saw_do '.$step->{id},1,$step->{label})); }
    if (grep { $_ eq $key } (@{$DATA->{campaign}{puzzle_nodes}},@{$DATA->{campaign}{control_nodes}})) {
        message($client,quest::saylink('saw_use',1,'Use this marker'));
    }
    if (host_event($npc)) {
        message($client,'Event controls: '.join(' / ',map { quest::saylink('saw_'.$_,1,$_) } qw(join leave begin stabilize)));
    }
    if (($key eq 'cain' || $key eq 'ritual') && $PROGRESS->access($s)) {
        message($client,quest::saylink('saw_enter',1,'Enter Wymsidale'));
    }
}
sub spawn {
    my ($npc) = @_;
    my $i=info($npc) or return;
    if ($i->{kind} eq 'enemy') {
        # Unowned spawns, quest reload or orphaned events are cleaned on the next tick.
        quest::settimer('saw_orphan',5);
        quest::setnexthpevent(70) if ($i->{mechanic}||'') eq 'king';
        quest::setnexthpevent($i->{yield_at}) if $i->{yield_at};
    }
}
sub hp {
    my ($npc,$percent,$el) = @_;
    my $e=event_for_enemy($npc) or return;
    my $spec=$e->{mobs}{$npc->GetID()};
    if ($spec->{yield_at} && $percent == $spec->{yield_at}) {
        broadcast($e,$el,'Bovinius yields. You have passed the trial.');
        death($npc,$el); $npc->Depop(); return;
    }
    return unless ($spec->{mechanic}||'') eq 'king';
    my $m=$e->{mechanics}{$npc->GetID()};
    if ($percent == 70 && !$m->{phase}) {
        $m->{phase}=1; $m->{shield}='adds';
        $npc->SetHP(int($npc->GetMaxHP()*0.70));
        $npc->SetInvul(1); $npc->SetSpecialAbility(39,1); $npc->WipeHateList();
        quest::setnexthpevent(40);
        broadcast($e,$el,'The claimant is shielded. Defeat both Royal Standard Bearers.');
        spawn_mob($e,$el,{npc_id=>$CFG->{king_add},profile=>'minor'},'king_add') for 1..2;
    } elsif ($percent == 40 && $m->{phase} == 1 && !$m->{shield}) {
        $m->{phase}=2; $m->{shield}='stones';
        $npc->SetHP(int($npc->GetMaxHP()*0.40));
        $npc->SetInvul(1); $npc->SetSpecialAbility(39,1); $npc->WipeHateList();
        broadcast($e,$el,'The claimant is shielded. Use all three Ritual ward markers.');
    }
}
sub death {
    my ($npc,$el) = @_;
    my $e=event_for_enemy($npc) or return;
    my $id=$npc->GetID();
    if (($e->{mobs}{$id}{mechanic}||'') eq 'king' && ($e->{mechanics}{$id}{phase}||0) != 3) {
        finish($e,$el,0,'The claimant died before the ward ritual completed. Encounter reset; report excessive damage or phase issues.'); return;
    }
    delete $e->{mobs}{$id}; delete $e->{mechanics}{$id};
    for my $bossid (keys %{$e->{mechanics}}) {
        my $m=$e->{mechanics}{$bossid};
        if (($m->{shield}||'') eq 'adds' && !grep { $_->{role} eq 'king_add' } values %{$e->{mobs}}) {
            unlock_king($e,$el,$bossid);
            broadcast($e,$el,'The standard bearers fall. The claimant is vulnerable.');
        }
    }
    advance($e,$el);
}
sub resolve_mechanic {
    my ($e,$el,$id,$m,$mob) = @_;
    my $type=delete $m->{warning};
    delete $m->{resolve};
    if ($type eq 'repossession') {
        spawn_mob($e,$el,{npc_id=>$CFG->{collector_add},profile=>'minor'},'extra');
    } else {
        for my $c (participants($e,$el,1)) {
            my $dx=$c->GetX()-$m->{x}; my $dy=$c->GetY()-$m->{y};
            my $dz=abs($c->GetZ()-$m->{z});
            my $hit=0;
            if ($type eq 'howl') { $hit=($dx*$dx+$dy*$dy <= 45*45 && $dz<20); }
            else {
                my $along=$dx*$m->{ux}+$dy*$m->{uy};
                my $across=abs($dx*$m->{uy}-$dy*$m->{ux});
                $hit=($along>=0 && $along<=65 && $across<=10 && $dz<20);
            }
            $c->Damage($mob,$CFG->{mechanic_damage},0xFFFF,1,0) if $hit;
        }
    }
    $m->{next}=time()+$CFG->{mechanic_interval};
}
sub tick_mechanics {
    my ($e,$el) = @_;
    for my $id (keys %{$e->{mechanics}}) {
        my $mob=$el->GetNPCByID($id) or next;
        my $m=$e->{mechanics}{$id};
        next if $m->{shield};
        my $type=$e->{mobs}{$id}{mechanic};
        if ($type eq 'grudge') {
            my $totems=grep { ($_->{profile}||'') eq 'totem' } values %{$e->{mobs}};
            my $profile=$CFG->{profiles}{boss};
            $mob->ModifyNPCStat('min_hit',int($profile->{mindmg}*(1+0.5*$totems)));
            $mob->ModifyNPCStat('max_hit',int($profile->{maxdmg}*(1+0.5*$totems)));
            next;
        }
        if ($m->{warning}) {
            resolve_mechanic($e,$el,$id,$m,$mob) if time()>=$m->{resolve};
            next;
        }
        next if time()<$m->{next};
        my @players=participants($e,$el,1);
        next unless @players;
        $type='cleave' if $type eq 'king';
        my $target=$mob->GetTarget() || $players[0];
        my $dx=$target->GetX()-$mob->GetX(); my $dy=$target->GetY()-$mob->GetY();
        my $length=sqrt($dx*$dx+$dy*$dy)||1;
        @$m{qw(warning resolve x y z ux uy)}=($type,time()+$CFG->{warning_seconds},
            $mob->GetX(),$mob->GetY(),$mob->GetZ(),$dx/$length,$dy/$length);
        my $message=$type eq 'repossession' ? 'Repossession! Use the Ritual brazier to burn the contract.'
            : $type eq 'howl' ? 'Dreadablo inhales! Move more than 45 units away from him.'
            : 'A charge/cleave is aimed toward '.$target->GetCleanName().'! Step sideways out of that line.';
        broadcast($e,$el,$message.' Resolves in '.$CFG->{warning_seconds}.' seconds.');
    }
}
sub timer {
    my ($npc,$name,$el) = @_;
    init();
    if ($name eq 'saw_orphan') {
        my $e=event_for_enemy($npc);
        if (!$e) { $npc->Depop(); }
        elsif (!$el->GetNPCByID($e->{host})) {
            finish($e,$el,0,'The event controller disappeared. Retry after the site resets.');
        }
        return;
    }
    return unless $name eq 'saw_tick';
    my $e=host_event($npc);
    if (!$e) { quest::stoptimer('saw_tick'); return; }
    if ($e->{status} eq 'roster') {
        finish($e,$el,0,'The unused event roster expired.') if time()-$e->{created}>$CFG->{roster_seconds};
        return;
    }
    if (time()-$e->{started}>$CFG->{event_timeout}) { finish($e,$el,0,'Encounter time limit reached; earlier quest progress is safe.'); return; }
    my @living=participants($e,$el,1);
    if (!@living) {
        $e->{empty_since} ||= time();
        finish($e,$el,0,'No living participants remain. You can retry shortly.')
            if time()-$e->{empty_since}>=$CFG->{reset_grace};
        return;
    }
    delete $e->{empty_since};
    for my $id (keys %{$e->{mobs}}) {
        my $mob=$el->GetNPCByID($id);
        if (!$mob) { finish($e,$el,0,'An encounter enemy disappeared without a defeat event. Please retry.'); return; }
        if (!near($mob,$npc,$CFG->{event_radius})) { finish($e,$el,0,'An enemy left the encounter area. Please retry at the site.'); return; }
        # Prevent an event from continuing to chase an unregistered passerby.
        # Helpers must join the roster before combat to become intentional targets.
        for my $c ($mob->GetHateListClients()) {
            $mob->RemoveFromHateList($c) unless $e->{roster}{$c->CharacterID()};
        }
    }
    tick_mechanics($e,$el) if $e->{status} eq 'combat';
}

# Integration hook: call from the destination's player EVENT_ENTERZONE.
# It does not merge or replace an existing player script.
sub guard_entry {
    my ($client,$zoneid) = @_;
    init();
    my $w=$CFG->{wymsidale};
    return 1 unless $w->{zone_id} && $zoneid == $w->{zone_id};
    my $s=eval { state($client) };
    return 1 if $w->{enabled} && $s && $PROGRESS->access($s);
    $client->MovePC($w->{return_zone_id},$w->{return_x},$w->{return_y},$w->{return_z},$w->{return_heading});
    message($client,'The Wymsidale gate does not recognize an active entry permission.');
    return 0;
}
1;
