use strict;
use warnings;
use Test::More;
use JSON::PP;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use FindBin;
use lib "$FindBin::Bin/../runtime/lib";
use SAW::Progress;
our ($NOW,$EL,$CLIENT,$NPC,$CONFIG,$NEXT);
BEGIN { *CORE::GLOBAL::time = sub { return $main::NOW || 1000 }; }
$NOW=1000; $NEXT=10000;

{
 package FakeMob;
 sub new { my ($class,%args)=@_; bless {hp=>1000,maxhp=>1000,admin=>100,x=>0,y=>0,z=>0,vars=>{},messages=>[],buckets=>{},titles=>{},%args},$class; }
 sub GetID {$_[0]{id}}
 sub GetNPCTypeID {$_[0]{type}}
 sub GetX {$_[0]{x}} sub GetY {$_[0]{y}} sub GetZ {$_[0]{z}}
 sub GetHP {$_[0]{hp}} sub GetMaxHP {$_[0]{maxhp}}
 sub GetLevel {60}
 sub Admin {$_[0]{admin}}
 sub GetCleanName {$_[0]{name}||'Tester'}
 sub SetHP {$_[0]{hp}=$_[1]}
 sub CharacterID {$_[0]{char}}
 sub Message {push @{$_[0]{messages}},$_[2]}
 sub GetBucket {$_[0]{buckets}{$_[1]}||''}
 sub SetBucket {$_[0]{buckets}{$_[1]}=$_[2]}
 sub NotifyNewTitlesAvailable {$_[0]{notifications}++}
sub GetGroup {undef}
 sub SetEntityVariable {$_[0]{vars}{$_[1]}=$_[2]}
 sub GetEntityVariable {$_[0]{vars}{$_[1]}||''}
 sub SetSpecialAbility {$_[0]{special}{$_[1]}=$_[2]}
 sub SetInvul {$_[0]{invul}=$_[1]}
 sub AddToHateList {$_[0]{target}=$_[1]}
 sub WipeHateList {delete $_[0]{target}}
 sub GetTarget {$_[0]{target}}
 sub GetHateListClients {$_[0]{target} ? ($_[0]{target}) : ()}
 sub RemoveFromHateList {delete $_[0]{target}}
 sub ModifyNPCStat {$_[0]{stats}{$_[1]}=$_[2]}
 sub Damage {$_[0]{hp}-=$_[2]; $_[0]{damage_taken}+=$_[2]}
 sub Depop {delete $main::EL->{mobs}{$_[0]{id}}}
 sub MovePC {$_[0]{travel}=[@_[1..$#_]]}
}
{
 package FakeEntities;
 sub GetNPCByID {$_[0]{mobs}{$_[1]}}
 sub GetClientByCharID {$_[0]{clients}{$_[1]}}
 sub GetClientList {values %{$_[0]{clients}}}
 sub GetCorpseByOwner {undef}
}
{
 package quest;
 sub saylink {$_[0]}
 sub checktitle {$main::CLIENT->{titles}{$_[0]}||0}
 sub enabletitle {$main::CLIENT->{titles}{$_[0]}=1}
 sub settimer {} sub stoptimer {} sub setnexthpevent {}
 sub spawn2 {
     my ($type,undef,undef,$x,$y,$z)=@_;
     my $id=++$main::NEXT;
     my $n=FakeMob->new(id=>$id,type=>$type,x=>$x,y=>$y,z=>$z);
     $main::EL->{mobs}{$id}=$n;
     SAW::Runtime::spawn($n);
     return $id;
 }
}

my $fixture=$ARGV[0] || "$FindBin::Bin/../build/runtime-test/quests/saw/data.json";
open my $fh,'<',$fixture or die "Build runtime-test first: $!";
my $data=decode_json(do{local $/;<$fh>});
$data->{config}{enabled}=JSON::PP::true;
$data->{config}{min_status}=100; # Voidforged GM-only gate
my $tmp=tempdir(CLEANUP=>1);
make_path("$tmp/lib/SAW");
copy("$FindBin::Bin/../runtime/runtime.pl","$tmp/runtime.pl") or die $!;
copy("$FindBin::Bin/../runtime/lib/SAW/Progress.pm","$tmp/lib/SAW/Progress.pm") or die $!;
open my $out,'>',"$tmp/data.json" or die $!;
print $out encode_json($data); close $out;
require "$tmp/runtime.pl";
$CONFIG=$data->{config};
$EL=bless {mobs=>{},clients=>{}},'FakeEntities';
$CLIENT=FakeMob->new(char=>1,id=>1);
$EL->{clients}{1}=$CLIENT;
my %nodes;
for my $key (keys %{$data->{campaign}{nodes}}) {
    my $n=FakeMob->new(type=>$data->{campaign}{nodes}{$key}{npc_id},id=>++$NEXT);
    $EL->{mobs}{$n->GetID()}=$n; $nodes{$key}=$n;
}
my $p=SAW::Progress->new($data->{campaign});
sub say {
    my ($key,$text,$c)=@_;
    $CLIENT=$c if $c;
    $NPC=$nodes{$key};
    my $site=$data->{campaign}{nodes}{$key}{site};
    SAW::Runtime::say($NPC,$CLIENT,$text,$EL,$CONFIG->{sites}{$site}{zone},0);
}
sub current { $p->decode($CLIENT->GetBucket('saw:progress:v1')); }
sub enemies {
    return grep { $CONFIG->{catalog}{$_->GetNPCTypeID()}{kind} eq 'enemy' } values %{$EL->{mobs}};
}
sub defeat {
    my ($m)=@_;
    SAW::Runtime::death($m,$EL);
    $m->Depop();
}

{ my $player=FakeMob->new(char=>9,id=>9,admin=>0);
  $EL->{clients}{9}=$player; my $keep=$CLIENT;
  say('cain','saw_journal',$player);
  ok(!$player->GetBucket('saw:progress:v1') && grep(/not ready to be told/, @{$player->{messages}}),'non-GM is refused while min_status is set');
  delete $EL->{clients}{9}; $CLIENT=$keep; }
say('mara','saw_do A1.1.1.1');
ok(!current()->{steps}{'A1.1.1.1'},'wrong NPC cannot grant an objective');
say('cain','saw_do A5.6.3.1');
ok(!$CLIENT->GetBucket('saw:wymsidale:access:v1'),'forged finale grants no access');
my $unqualified=FakeMob->new(char=>2,id=>2);
$EL->{clients}{2}=$unqualified;
my $main=$CLIENT;
my $encounters=0;
for my $q (@{$data->{campaign}{quests}}) {
    for my $step (@{$q->{steps}}) {
        $NOW+=61;
        $CLIENT=$main;
        if ($step->{kind} eq 'puzzle') {
            say($_,'saw_use') for @{$step->{sequence}};
        } else {
            say($step->{node},'saw_do '.$step->{id});
            if ($step->{kind} eq 'encounter') {
                $encounters++;
                if ($encounters==1) {
                    say($step->{node},'saw_join',$unqualified);
                    say($step->{node},'saw_begin',$unqualified);
                    is(scalar(enemies()),0,'ineligible player cannot begin the event');
                    $CLIENT=$main;
                    my $peer=FakeMob->new(char=>3,id=>3);
                    $peer->{buckets}={%{$main->{buckets}}};
                    $EL->{clients}{3}=$peer;
                    say($step->{node},'saw_join',$peer);
                    $CLIENT=$main;
                }
                say($step->{node},'saw_begin');
                ok(scalar(enemies())>0,"$step->{event} starts actual combat");
                if ($step->{event} eq 'collector') {
                    $NOW+=16; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    say('brazier','saw_use');
                    $NOW+=4; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    is(scalar(enemies()),1,'brazier interrupts repossession');
                    $NOW+=16; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    $NOW+=4; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    is(scalar(enemies()),2,'missed repossession summons an imp');
                }
                if ($step->{event} eq 'dreadablo') {
                    $NOW+=16; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    $NOW+=4; SAW::Runtime::timer($nodes{$step->{node}},'saw_tick',$EL);
                    ok($main->{damage_taken},'announced howl resolves damage');
                    $main->{hp}=1000;
                }
                my $guard=0;
                while (!current()->{steps}{$step->{id}} && ++$guard<20) {
                    my @mobs=enemies();
                    if (!@mobs) { say($step->{node},'saw_stabilize'); next; }
                    for my $m (@mobs) {
                        next unless $EL->GetNPCByID($m->GetID());
                        my $i=$CONFIG->{catalog}{$m->GetNPCTypeID()};
                        if (($i->{mechanic}||'') eq 'king') {
                            SAW::Runtime::hp($m,70,$EL);
                            ok($m->{invul},'king shields at 70 percent');
                            my @adds=grep { $_->GetID()!=$m->GetID() } enemies();
                            is(scalar @adds,2,'king summons two standard bearers');
                            defeat($_) for @adds;
                            ok(!$m->{invul},'both bearers removed before king unlocks');
                            SAW::Runtime::hp($m,40,$EL);
                            ok($m->{invul},'king shields at 40 percent');
                            say('ward1','saw_use'); say('ward2','saw_use');
                            ok($m->{invul},'two stones insufficient');
                            say('ward3','saw_use');
                            ok(!$m->{invul},'third stone removes final shield');
                            defeat($m);
                        } elsif ($i->{yield_at}) {
                            SAW::Runtime::hp($m,$i->{yield_at},$EL);
                        } else { defeat($m); }
                    }
                }
                ok($guard<20,"$step->{event} can finish");
                if ($encounters==1) {
                    my $peer=$EL->{clients}{3};
                    ok($p->decode($peer->GetBucket('saw:progress:v1'))->{steps}{$step->{id}},
                        'eligible second player receives shared event credit');
                    ok(!$p->decode($unqualified->GetBucket('saw:progress:v1'))->{steps}{$step->{id}},
                        'unqualified helper receives no combat credit');
                }
            }
        }
        ok(current()->{steps}{$step->{id}},"runtime persisted $step->{id}");
    }
}
is($encounters,14,'all fourteen required encounters exercised');
is(scalar keys %{current()->{done}},30,'runtime completes all thirty quests');
is(scalar keys %{$main->{titles}},5,'exactly five suffix sets granted');
is($main->GetBucket('saw:wymsidale:access:v1'),'1','permanent eligibility saved');
say('cain','saw_do A5.6.3.1');
is(scalar keys %{$main->{titles}},5,'duplicate finale does not duplicate awards');
say('ritual','saw_enter');
ok(!$main->{travel},'closed Wymsidale does not teleport');
like($main->{messages}[-1],qr/not open yet/,'closed gate explains future access');
ok(!$unqualified->GetBucket('saw:wymsidale:access:v1'),'helper never receives unearned access');
is(scalar(enemies()),0,'no encounter mobs remain after completion');

# Exercise cleanup and retries with a new character at the first combat gate.
my $retry=FakeMob->new(char=>4,id=>4);
my $rs=$p->decode('');
OUTER: for my $q (@{$data->{campaign}{quests}}) {
    for my $step (@{$q->{steps}}) {
        last OUTER if $step->{kind} eq 'encounter';
        $p->apply($rs,$step->{id},$step->{kind});
    }
}
$retry->SetBucket('saw:progress:v1',$p->encode($rs));
$EL->{clients}{4}=$retry;
$CLIENT=$retry;
$NOW+=61;
say('bandits','saw_do A1.3.2.1');
say('bandits','saw_begin');
is(scalar(enemies()),4,'retry fixture spawns four enemies');
$retry->{x}=1000;
SAW::Runtime::timer($nodes{bandits},'saw_tick',$EL);
$NOW+=31;
SAW::Runtime::timer($nodes{bandits},'saw_tick',$EL);
is(scalar(enemies()),0,'abandoned encounter cleans its enemies');
ok(!current()->{steps}{'A1.3.2.1'},'abandonment does not grant victory');
ok(current()->{done}{'A1.2'},'abandonment preserves earlier quests');
$retry->{x}=0;
say('bandits','saw_do A1.3.2.1');
say('bandits','saw_begin');
is(scalar(enemies()),0,'retry cooldown prevents immediate restart');
$NOW+=61;
say('bandits','saw_do A1.3.2.1');
say('bandits','saw_begin');
is(scalar(enemies()),4,'event can restart after cooldown');
my ($lost)=enemies();
$lost->Depop();
SAW::Runtime::timer($nodes{bandits},'saw_tick',$EL);
is(scalar(enemies()),0,'missing enemy resets instead of granting victory');
ok(!current()->{steps}{'A1.3.2.1'},'despawn cannot spoof combat credit');
$NOW+=61;
say('bandits','saw_do A1.3.2.1');
say('bandits','saw_begin');
my $host=$nodes{bandits};
delete $EL->{mobs}{$host->GetID()};
my ($orphan)=enemies();
SAW::Runtime::timer($orphan,'saw_orphan',$EL);
is(scalar(enemies()),0,'host disappearance cleans orphaned enemies');
$EL->{mobs}{$host->GetID()}=$host;
done_testing;
