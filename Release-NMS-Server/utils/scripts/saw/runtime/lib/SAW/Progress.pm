package SAW::Progress;
use strict;
use warnings;
use JSON::PP ();

sub new {
    my ($class, $campaign) = @_;
    return bless { campaign => $campaign,
        quests => { map { $_->{id} => $_ } @{$campaign->{quests}} } }, $class;
}
sub empty { return { schema => 1, done => {}, steps => {}, puzzle => 0 }; }
sub decode {
    my ($self, $raw) = @_;
    return empty() if !defined($raw) || $raw eq '';
    my $s = eval { JSON::PP::decode_json($raw) };
    die "Invalid saved quest progress; contact a GM.\n"
        if !$s || ref($s) ne 'HASH' || ($s->{schema} || 0) != 1
        || ref($s->{done}) ne 'HASH' || ref($s->{steps}) ne 'HASH';
    return $s;
}
sub encode { return JSON::PP::encode_json($_[1]); }
sub available {
    my ($self, $s, $id) = @_;
    my $q = $self->{quests}{$id} or return 0;
    return 0 if $s->{done}{$id};
    for (@{$q->{requires}}) { return 0 unless $s->{done}{$_}; }
    return 1;
}
sub pending {
    my ($self, $s, $id) = @_;
    return () unless $self->available($s, $id);
    my @left = grep { !$s->{steps}{$_->{id}} } @{$self->{quests}{$id}{steps}};
    return () unless @left;
    my $phase = $left[0]{phase};
    return grep { $_->{phase} == $phase } @left;
}
sub objectives {
    my ($self, $s, $node) = @_;
    my @out;
    for my $q (@{$self->{campaign}{quests}}) {
        push @out, map { +{ %$_, quest_id => $q->{id} } }
            grep { !defined($node) || $_->{node} eq $node } $self->pending($s, $q->{id});
    }
    return @out;
}
sub apply {
    my ($self, $s, $id, $kind) = @_;
    my ($step) = grep { $_->{id} eq $id && $_->{kind} eq $kind } $self->objectives($s);
    return undef unless $step;
    $s->{steps}{$id} = 1;
    my $q = $self->{quests}{$step->{quest_id}};
    my @left = grep { !$s->{steps}{$_->{id}} } @{$q->{steps}};
    $s->{done}{$q->{id}} = 1 unless @left;
    return { step => $step, completed => !@left ? $q : undef };
}
sub puzzle {
    my ($self, $s, $stone) = @_;
    my ($step) = grep { $_->{kind} eq 'puzzle' } $self->objectives($s);
    return undef unless $step;
    my $i = $s->{puzzle} || 0;
    if ($stone ne $step->{sequence}[$i]) { $s->{puzzle} = 0; return { reset => 1 }; }
    $s->{puzzle} = $i + 1;
    return { advanced => $i + 1 } if $i + 1 < @{$step->{sequence}};
    $s->{puzzle} = 0;
    return $self->apply($s, $step->{id}, 'puzzle');
}
sub access { return $_[1]{done}{'A5.6'} ? 1 : 0; }
sub earned_acts {
    my ($self, $s) = @_;
    return grep { $s->{done}{"A$_.6"} } 1..5;
}
1;
