package Koha::Plugin::Pro::Koha::Import::SessionOrder;
use strict;
use warnings;

# Exact official table names, applied only to the already scoped destination.
# New borrower/branch/category keys must remain available for ordinary FK loads;
# only overwrites of their existing records are postponed.
my %UPDATE_LAST=map {$_=>1} qw(borrowers branches categories);
my %TABLE_LAST=map {$_=>1} qw(
    userflags permissions user_permissions identity_providers identity_provider_domains
    api_keys borrower_password_recovery systempreferences sessions
);
my %PRIORITY=(userflags=>10,permissions=>20,identity_providers=>30,
    identity_provider_domains=>40,user_permissions=>50,api_keys=>60,
    borrower_password_recovery=>70,systempreferences=>80,sessions=>100);

sub update_last { return $UPDATE_LAST{$_[1]} ? 1 : 0 }
sub priority { return $PRIORITY{$_[1]}//0 }
sub split {
    my ($class,$tables,$database)=@_;
    my %late=map {$_=>1} grep {$TABLE_LAST{$_}} keys %$tables;
    # A table needing a new key from a late table must accompany that table.
    # Keep the real FK graph authoritative rather than forcing a conflicting order.
    my $changed=1;
    while ($changed) {
        $changed=0;
        for my $table (sort keys %$tables) {
            next if $late{$table};
            if (grep {$late{$_->{parent}} && (!defined($_->{parent_schema}) || !defined($database) || $_->{parent_schema} eq $database)} @{$tables->{$table}{fk}}) {
                $late{$table}=1; $changed=1;
            }
        }
    }
    return ({map {$_=>$tables->{$_}} grep {!$late{$_}} keys %$tables},
            {map {$_=>$tables->{$_}} grep {$late{$_}} keys %$tables});
}
1;
