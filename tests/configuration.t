use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::Runtime;

{ package Engine; sub log_line { push @{ $_[0]{lines} }, $_[1] } }

# Like a packaged koha-conf.xml: an include outside <config>, and a comment
# that mentions an entity. Neither may stop the settings from being prepared.
sub conf {
    my ( $timezone, $prolog ) = @_;
    return ( $prolog // '' ) . qq{<yazgfs><server><xi:include href="/x"
        xmlns:xi="http://www.w3.org/2001/XInclude"/></server>
        <config><!-- like <!ENTITY secret SYSTEM "/x"> --><database>kept</database>
        <timezone>$timezone</timezone></config></yazgfs>};
}

sub prepare {
    my ($source) = @_;
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{KOHA_CONF} = "$dir/koha-conf.xml";
    open my $live, '>', $ENV{KOHA_CONF} or die;
    print {$live} conf('Europe/Paris');
    close $live;
    my $store = Koha::Plugin::Pro::Koha::Import::Store->new("$dir/store");
    my $id    = 'a' x 32;
    my $file  = $store->open_private( "$id.source-koha-conf.xml", Fcntl::O_WRONLY() | Fcntl::O_CREAT() );
    print {$file} $source;
    close $file;
    my $engine = bless { store => $store, id => $id, job => { id => $id, state => 'running' } }, 'Engine';
    bless( { engine => $engine, profile => { referenced_files => [] } },
        'Koha::Plugin::Pro::Koha::Import::Runtime' )->configuration_proposal;
    return $engine->{job}{configuration};
}

is_deeply prepare( conf('America/Chicago') )->{fields}, ['timezone'],
    'settings are prepared from a packaged configuration';
is prepare( conf( 'America/Chicago', '<!DOCTYPE yazgfs [<!ENTITY a "b">]>' ) ), undef,
    'a real document type is refused';
is prepare( conf('<xi:include xmlns:xi="http://www.w3.org/2001/XInclude" href="/x"/>') ), undef,
    'an include inside a copied setting is refused';
done_testing;
