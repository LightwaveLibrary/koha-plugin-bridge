use strict;
use warnings;
use lib 'export';
use Test::More;
use CGI;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON::PP;
use C4::Context;
use Koha::Plugin::Pro::Koha::Export;
use Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
use Koha::Plugin::Pro::Koha::Export::Worker;

{ package Database; sub selectrow_array { return 'koha' } sub selectall_arrayref { return [] } }

my $capsules = 'Koha::Plugin::Pro::Koha::Export::ConfigCapsule';
my $dir      = tempdir( CLEANUP => 1 );
$ENV{TMPDIR}    = $dir;
$ENV{KOHA_CONF} = "$dir/koha-conf.xml";
make_path("$dir/intranet/prog/img");
open my $image, '>', "$dir/intranet/prog/img/logo.png" or die;
print {$image} 'image';
close $image;
open my $conf, '>', $ENV{KOHA_CONF} or die;
print {$conf} q{<yazgfs><config><pass>database-secret</pass><timezone>America/Chicago</timezone>
<useldapserver>1</useldapserver><ldapserver><hostname>ldap.test</hostname><pass>ldap-secret</pass></ldapserver>
<!-- old: <ldapserver><pass>commented-secret</pass></ldapserver> -->
<smtp_server><host>mail.test</host><password>smtp-secret</password></smtp_server></config></yazgfs>};
close $conf;

sub states {
    %C4::Context::CONFIG = ( intrahtdocs => "$dir/intranet", @_ );
    return { map { $_->{key} => $_->{state} } @{ $capsules->optional_items } };
}
is_deeply states( timezone => {}, useldapserver => 0, useshibboleth => 0, smtp_server => { host => 'localhost' } ),
    { timezone => 'none', ldap => 'none', shibboleth => 'none', cas => 'none', smtp => 'default', template_images => 'on' },
    'an untouched Koha has nothing set except its images';
is states( useldapserver => 0, ldapserver => { hostname => 'x' } )->{ldap}, 'off', 'LDAP can be filled in but off';
is states( smtp_server => { host => 'localhost', user_name => 'x' } )->{smtp}, 'on', 'a local mail server with a login is set';
my %source = ( timezone => 'America/Chicago', useldapserver => 1, ldapserver => { hostname => 'ldap.test', pass => 'ldap-secret' },
    smtp_server => { host => 'mail.test', password => 'smtp-secret' } );
is_deeply states(%source),
    { timezone => 'on', ldap => 'on', shibboleth => 'none', cas => 'none', smtp => 'on', template_images => 'on' },
    'settings in use are found';
unlike encode_json( $capsules->optional_items ), qr/secret/, 'the page is never given a password';

my $db   = bless {}, 'Database';
my $all  = $capsules->capture($db);
my $some = $capsules->capture( $db, ['timezone'] );
is $all->{config_xml}, do { open my $fh, '<', $ENV{KOHA_CONF} or die; local $/; <$fh> }, 'everything is captured unchanged by default';
is scalar @{ decode_json( $all->{runtime_json} )->{template_images} }, 1, 'and so are the images';
for my $part (qw(config_xml runtime_json)) {
    like $some->{$part}, qr{America/?.?Chicago}, "$part keeps a ticked item";
    unlike $some->{$part}, qr/ldap-secret|commented-secret|smtp-secret/, "$part has no password of an unticked item";
}
is scalar @{ $some->{template_images} }, 0, 'unticked images are left out';
ok $capsules->unchanged($some), 'the later check for changes still passes';
is_deeply [ map { $_->{key} } grep { $_->{included} } @{ decode_json( $some->{runtime_json} )->{optional_items} } ],
    ['timezone'], 'the ZIP records what was ticked';

# The page itself
{ package Koha::Plugin::Pro::Koha::Export; sub retrieve_data { return } }
{ no warnings 'redefine'; *Koha::Plugin::Pro::Koha::Export::Worker::launch = sub { 1 };
  require Koha::Plugin::Pro::Koha::Export::Capture;
  no warnings 'once';
  *Koha::Plugin::Pro::Koha::Export::Capture::executable = sub { 1 }; }
$ENV{HTTP_COOKIE} = 'CGISESSID=test';
sub page {
    my ( $method, $query ) = @_;
    local $ENV{REQUEST_METHOD} = $method;
    my $page = '';
    open my $out, '>', \$page or die;
    my $previous = select $out;
    Koha::Plugin::Pro::Koha::Export->new( { cgi => CGI->new($query) } )->configure;
    select $previous;
    return $page;
}
my $form = page( 'GET', '' );
like $form, qr/value="ldap" checked>.*?Set on this server: ldap\.test/, 'an item in use is ticked and described';
like $form, qr/value="shibboleth" disabled>.*?Not set on this server/, 'an unused item cannot be ticked';
unlike $form, qr/value="cas"/, 'old CAS settings are listed only where they exist';
my ($token) = $form =~ /name="csrf_token" value="([^"]+)"/;
like page( 'POST', "op=cud-create&csrf_token=$token&choose_items=1&item=ldap&item=unknown" ), qr/Creating your export/, 'the export starts';
is_deeply( Koha::Plugin::Pro::Koha::Export::Store->new( Koha::Plugin::Pro::Koha::Export::root() )->read->{items},
    ['ldap'], 'only known items are accepted' );
done_testing;
