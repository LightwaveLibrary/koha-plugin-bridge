package Koha::Plugin::Pro::Koha::Import::Transform;
use strict;
use warnings;
use Encode qw(decode encode FB_CROAK FB_DEFAULT);
use Math::BigInt;
use Math::BigFloat;
use JSON::PP;
sub binary { ($_[0]{data_type}//'') =~ /\A(?:binary|varbinary|tinyblob|blob|mediumblob|longblob|bit|geometry|point|linestring|polygon|multipoint|multilinestring|multipolygon|geometrycollection)\z/ }
sub choices {
    my ($type) = @_;
    my @values = $type =~ /'((?:[^'\\]|\\.|'')*)'/g;
    for (@values) { s/''/'/g; s/\\(.)/$1/g }
    return \@values;
}
sub fallback {
    my ($c, $note) = @_;
    return undef if $c->{nullable} eq 'YES';
    my $type = $c->{data_type};
    $note->('required_value_inferred');
    return '0' if $type =~ /int|decimal|numeric|float|double|real|bit/;
    return '1970-01-02' if $type eq 'date';
    return '1970-01-02 00:00:00' if $type =~ /timestamp|datetime/;
    return '00:00:00' if $type eq 'time';
    return '1970' if $type eq 'year';
    return choices($c->{type})->[0] if $type eq 'enum';
    return '';
}
sub value {
    my ($class, $raw, $c, $note) = @_;
    return fallback($c, $note) unless defined $raw;
    return $raw if binary($c);
    my $copy = $raw;
    my $value = eval { decode('UTF-8', $copy, FB_CROAK) };
    if ($@) { $value = decode('UTF-8', $raw, FB_DEFAULT); $note->('invalid_utf8_replaced') }
    my $type = $c->{data_type};
    if ($type =~ /\A(?:tinyint|smallint|mediumint|int|integer|bigint)\z/) {
        unless ($value =~ /\A[-+]?\d+\z/) {
            if ($value =~ /\A[-+]?(?:\d+(?:\.\d*)?|\.\d+)\z/) {
                $value = Math::BigFloat->new($value)->bint->bstr; $note->('integer_fraction_removed');
            } else { $note->('invalid_integer_replaced'); return fallback($c, $note) }
        }
        my %bits = (tinyint=>8, smallint=>16, mediumint=>24, int=>32, integer=>32, bigint=>64);
        my $unsigned = $c->{type} =~ /\bunsigned\b/;
        my $bound = Math::BigInt->new(2)->bpow($bits{$type}-($unsigned?0:1));
        my $min = $unsigned ? Math::BigInt->new(0) : $bound->copy->bneg;
        my $max = $bound->copy->bdec;
        my $number = Math::BigInt->new($value);
        if ($number < $min) { $number = $min; $note->('integer_clamped') }
        if ($number > $max) { $number = $max; $note->('integer_clamped') }
        return $number->bstr;
    }
    if ($type =~ /\A(?:decimal|numeric|float|double|real)\z/) {
        unless ($value =~ /\A[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?\z/) {
            $note->('invalid_number_replaced'); return fallback($c, $note);
        }
        my $number = Math::BigFloat->new($value);
        if ($type =~ /decimal|numeric/ && defined $c->{numeric_precision}) {
            my $scale = $c->{numeric_scale}//0;
            my $rounded = $number->copy->bfround(-$scale, 'common');
            $note->('decimal_rounded') unless $rounded == $number;
            $number = $rounded;
            my $max = Math::BigFloat->new(10)->bpow($c->{numeric_precision}-$scale)->bsub(Math::BigFloat->new(10)->bpow(-$scale));
            if ($number > $max) { $number=$max; $note->('number_clamped') }
            if ($number < -$max) { $number=$max->copy->bneg; $note->('number_clamped') }
        }
        if ($c->{type} =~ /\bunsigned\b/ && $number < 0) { $number=Math::BigFloat->new(0); $note->('number_clamped') }
        return $number->bstr;
    }
    if ($type eq 'enum') {
        my $allowed = choices($c->{type});
        return $value if grep { $_ eq $value } @$allowed;
        my @match = grep { lc($_) eq lc($value) } @$allowed;
        if (@match==1) { $note->('enum_case_mapped'); return $match[0] }
        $note->('enum_replaced');
        return $c->{default_value} if defined($c->{default_value}) && grep { $_ eq $c->{default_value} } @$allowed;
        return undef if $c->{nullable} eq 'YES';
        return $allowed->[0];
    }
    if ($type eq 'set') {
        my %allowed = map { $_=>1 } @{choices($c->{type})};
        my @values = split /,/, $value;
        $note->('set_members_removed') if grep { !$allowed{$_} } @values;
        return join(',', grep { $allowed{$_} } @values);
    }
    if ($type =~ /\A(?:date|datetime|timestamp)\z/) {
        my $valid = $value =~ /\A(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?)?\z/;
        if ($valid) {
            my ($year,$month,$day,$hour,$minute,$second) = ($1,$2,$3,$4//0,$5//0,$6//0);
            my @days=(0,31,28+($year%4==0 && ($year%100!=0 || $year%400==0)),31,30,31,30,31,31,30,31,30,31);
            $valid = $year>=1000 && $month>=1 && $month<=12 && $day>=1 && $day<=($days[$month]//0) && $hour<24 && $minute<60 && $second<60;
        }
        unless ($valid) { $note->('invalid_date_replaced'); return fallback($c, $note) }
        if ($type eq 'date' && length($value)>10) { $value=substr($value,0,10); $note->('date_time_removed') }
        return $value;
    }
    if ($type eq 'json') {
        eval { JSON::PP->new->allow_nonref->decode($value) };
        if ($@) { $value=JSON::PP->new->allow_nonref->encode($value); $note->('text_wrapped_as_json') }
    }
    my $charset = $c->{character_set}//'';
    if ($charset =~ /\Autf8(?:mb3)?\z/ && $value =~ /[^\x{0}-\x{ffff}]/) {
        $value =~ s/[^\x{0}-\x{ffff}]/\x{fffd}/g; $note->('character_replaced');
    } elsif ($charset eq 'ascii' || $charset eq 'latin1') {
        my $encoding = $charset eq 'latin1' ? 'cp1252' : 'ascii';
        my $copy = $value;
        my $encoded = encode($encoding, $copy, FB_DEFAULT);
        my $roundtrip = decode($encoding, $encoded);
        if ($value ne $roundtrip) { $value=$roundtrip; $note->('character_replaced') }
    }
    if (defined($c->{max_length}) && length($value)>$c->{max_length}) {
        $value=substr($value,0,$c->{max_length}); $note->('text_truncated');
    }
    return $value;
}
1;
