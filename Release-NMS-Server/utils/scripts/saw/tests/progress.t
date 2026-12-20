use strict;
use warnings;
use Test::More;
use JSON::PP;
use FindBin;
use lib "$FindBin::Bin/../runtime/lib";
use SAW::Progress;

open my $fh,'<',"$FindBin::Bin/../content/campaign.json" or die $!;
my $campaign=decode_json(do { local $/; <$fh> });
my $p=SAW::Progress->new($campaign);
my $s=$p->decode('');
ok(!$p->access($s),'new character has no access');
ok(!$p->available($s,'A5.6'),'cannot skip to finale');
ok(!$p->apply($s,'A5.6.3.1','talk'),'forged final turn-in is rejected');
my $first=$campaign->{quests}[0]{steps}[0];
ok(!$p->apply($s,$first->{id},'encounter'),'objective kind cannot be forged');
ok($p->apply($s,$first->{id},'talk'),'first conversation advances');
ok(!$p->apply($s,$first->{id},'talk'),'duplicate action is harmless');
my @topics=$p->pending($s,'A1.1');
is(scalar @topics,3,'three topics available in any order');
for my $topic (reverse @topics) { ok($p->apply($s,$topic->{id},'talk'),'topic recorded'); }
is(scalar($p->pending($s,'A1.1')),1,'visit Mara after all three topics');
my $bad=eval {$p->decode('{broken');1};
ok(!$bad,'corrupt state fails closed');
ok(!$p->access($s),'partial progress gives no access');
my %by_id=map { $_->{id}=>$_ } @{$campaign->{quests}};
my $done_steps=0;
for my $q (@{$campaign->{quests}}) {
    if ($q->{id} eq 'A2.3') {
        ok($p->available($s,'A2.4'),'second ingredient branch opens concurrently');
    }
    if ($q->{id} eq 'A2.4') {
        ok(!$p->available($s,'A2.5'),'both ingredients required to merge');
    }
    if ($q->{id} eq 'A4.1') {
        ok($p->available($s,'A4.2') && $p->available($s,'A4.3'),'all three ward branches open');
    }
    if ($q->{id} eq 'A4.3') { ok(!$p->available($s,'A4.4'),'third ward required'); }
    for my $step (@{$q->{steps}}) {
        next if $s->{steps}{$step->{id}};
        if ($step->{kind} eq 'puzzle') {
            $p->puzzle($s,'calf');
            my $wrong=$p->puzzle($s,'crown');
            ok($wrong->{reset},'incorrect stone resets only puzzle');
            ok(!$s->{steps}{$step->{id}},'wrong sequence does not finish puzzle');
            $p->puzzle($s,$_) for @{$step->{sequence}};
            ok($s->{steps}{$step->{id}},'correct sequence completes puzzle');
        } else {
            ok($p->apply($s,$step->{id},$step->{kind}),"advance $step->{id}");
        }
        $done_steps++;
        $s=$p->decode($p->encode($s)); # simulate a reload between every action
    }
    ok($s->{done}{$q->{id}},"$q->{id} saved complete");
}
is(scalar keys %{$s->{done}},30,'all 30 quests complete');
is(scalar keys %{$s->{steps}},128,'all 128 objectives accounted for');
is_deeply([$p->earned_acts($s)],[1,2,3,4,5],'five milestone suffixes earned');
ok($p->access($s),'access only after final audience');
is(scalar($p->objectives($s)),0,'no repeat rewards or objectives');
ok(!$p->access($p->decode('')),'another character does not inherit access');
done_testing;
