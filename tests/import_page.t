use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

$ENV{TMPDIR} = tempdir( CLEANUP => 1 );
$ENV{KOHA_CONF} = "$ENV{TMPDIR}/koha-conf.xml";
open my $conf, '>', $ENV{KOHA_CONF} or die;
close $conf;
@ENV{qw(REQUEST_METHOD HTTP_COOKIE QUERY_STRING)} = ( 'GET', 'CGISESSID=test', '' );

require Koha::Plugin::Pro::Koha::Import;
my $page = '';
{
    open my $out, '>', \$page or die;
    my $previous = select $out;
    Koha::Plugin::Pro::Koha::Import->new( {} )->configure;
    select $previous;
}
my ($tip) = $page =~ m{(<aside class="tip">.*?</aside>)}s;
ok $tip, 'the page shows the Cloudflare tip';
like $tip, qr/WAF and rate limiting/, 'it covers firewall rules';
like $tip, qr/DNS only/, 'it covers the upload limit';
ok index( $page, $tip ) < index( $page, 'name="archive"' ), 'it comes before the upload form';
done_testing;
