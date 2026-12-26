use strict;
use warnings;
use utf8;
use lib 'export';
use Test::More;
use CGI;
use File::Temp qw(tempdir);
use JSON::PP;
use C4::Context;
use Koha::Plugin::Pro::Koha::Export;
use Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
use Koha::Plugin::Pro::Koha::Import;
use Koha::Plugin::Pro::Koha::Import::PublicStatus;
use Koha::Plugin::Pro::Koha::Import::Store;

binmode Test::More->builder->$_, ':encoding(UTF-8)' for qw(output failure_output);
$ENV{TMPDIR}    = tempdir( CLEANUP => 1 );
$ENV{KOHA_CONF} = "$ENV{TMPDIR}/koha-conf.xml";
open my $conf, '>', $ENV{KOHA_CONF} or die;
close $conf;
@ENV{qw(REQUEST_METHOD HTTP_COOKIE QUERY_STRING)} = ( 'GET', 'CGISESSID=test', '' );

our $LANGUAGE = 'en';
$INC{'C4/Languages.pm'} = __FILE__;
{ no warnings 'once'; *C4::Languages::getlanguage = sub { $LANGUAGE // die 'no language' } }
{ package Koha::Plugin::Pro::Koha::Export; sub retrieve_data { return } }

sub source {
    open my $fh, '<:encoding(UTF-8)', $_[0] or die "$_[0]: $!";
    local $/;
    return <$fh>;
}
sub placeholders { return join ',', sort $_[0] =~ /\{(\w+)\}/g }

for my $part (qw(Export Import)) {
    my $class  = "Koha::Plugin::Pro::Koha::${part}::Translation";
    my $folder = lc($part) . "/Koha/Plugin/Pro/Koha/$part";
    my $en     = $class->can('read_pack')->('default');
    is_deeply [ $class->can('languages')->() ], [qw(cy es fr ga gd)], "$part has every language";
    for my $name ( 'default', $class->can('languages')->() ) {
        my $text = $class->can('read_pack')->($name);
        my $file = source("$folder/i18n/$name.inc");
        is_deeply [ sort keys %$text ], [ sort keys %$en ], "$part $name: same strings as English";
        is scalar( () = $file =~ /^\s+\w+\s*=/mg ), scalar( keys %$text ), "$part $name: every line can be read";
        is_deeply [ grep { placeholders( $text->{$_} ) ne placeholders( $en->{$_} ) } sort keys %$en ], [],
            "$part $name: same placeholders as English";
        is_deeply [ grep { /[<>]/ } values %$text ], [], "$part $name: no HTML";
      SKIP: {
            skip 'Template Toolkit is not installed', 1 unless eval { require Template; 1 };
            my $template = Template->new( { ABSOLUTE => 1, ENCODING => 'UTF-8' } );
            my ( %parsed, $out );
            my $block = $file . '[% FOREACH pair IN T.pairs; keep(pair.key, pair.value); END %]';
            $template->process( \$block, { T => {}, keep => sub { $parsed{ $_[0] } = $_[1]; '' } }, \$out )
                or die $template->error;
            is_deeply \%parsed, $text, "$part $name: Koha's own template reader agrees";
        }
    }
    my $code = join '', map { source($_) } "$folder.pm", glob("$folder/*.pm");
    my %used = map { $_ => 1 } $code =~ /->(?:html|plain)\('(\w+)'/g, $code =~ /\$error\s*(?:\|\|)?=\s*'(\w+)'/g,
        $code =~ /data-text="(\w+)"/g, $code =~ /\btext\.(\w+)/g;
    delete $used{en};
    is_deeply [ grep { !exists $en->{$_} } sort keys %used ], [], "$part: every string the page uses exists";
}
my $items = Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_labels;
my $export = Koha::Plugin::Pro::Koha::Export::Translation->new('en');
is $export->plain("item_$_"), $items->{$_}, "the $_ item has a label" for sort keys %$items;

my $class = 'Koha::Plugin::Pro::Koha::Import::Translation';
is $class->new('fr-CA')->language, 'fr', 'a regional variant uses its base language';
is $class->new($_)->language, 'en', 'English is used for ' . ( $_ // 'no language' ) for 'en', 'de-DE', '../fr', '', undef;
is $class->new('en')->html( 'progress', phase => '<b>' ) =~ /&lt;b&gt;/, 1, 'values are escaped';

sub page {
    my ( $plugin, $query ) = @_;
    my $page = '';
    open my $out, '>', \$page or die;
    my $previous = select $out;
    $plugin->new( { cgi => CGI->new( $query // '' ) } )->configure;
    select $previous;
    return $page;
}
my %heading = (
    en => [ 'Export Koha', 'Import Koha' ], 'es-ES' => [ 'Exportar Koha', 'Importar Koha' ],
    'fr-FR' => [ 'Exporter Koha', 'Importer dans Koha' ], 'cy-GB' => [ 'Allforio Koha', 'Mewnforio i Koha' ],
    gd => [ '&#192;s-phortaich Koha', 'Ion-phortaich gu Koha' ], ga => [ 'Easp&#243;rt&#225;il Koha', 'Iomp&#243;rt&#225;il go Koha' ],
);
for my $language ( sort keys %heading ) {
    local $LANGUAGE = $language;
    my ($short) = split /-/, $language;
    my $n = 0;
    for my $plugin (qw(Koha::Plugin::Pro::Koha::Export Koha::Plugin::Pro::Koha::Import)) {
        my $page = page($plugin);
        like $page, qr{<html lang="$short">.*<h1>\Q$heading{$language}[$n++]\E</h1>}s, "$plugin follows $language";
        unlike $page, qr/[^\x00-\x7f]/, 'and is safe in any output encoding';
    }
}
{
    local $LANGUAGE = undef;
    like page('Koha::Plugin::Pro::Koha::Import'), qr/<html lang="en">/, 'the page works if Koha cannot name a language';
}

# The import clears Koha's settings, so its page must remember the language.
{
    local $LANGUAGE = 'fr-FR';
    my $store = Koha::Plugin::Pro::Koha::Import::Store->new( Koha::Plugin::Pro::Koha::Import::root() );
    $store->save( { id => 'a' x 32, state => 'running', phase => 'importing', updated_at => time } );
    my $page = page('Koha::Plugin::Pro::Koha::Import');
    like $page, qr/importation des donn&#233;es/, 'the import phase is translated';
    my ($query) = $page =~ /content="5;url=[^"?]*\?([^"]+)"/;
    $query =~ s/&amp;/&/g;
    $LANGUAGE = 'en';
    like page( 'Koha::Plugin::Pro::Koha::Import', $query ), qr/<html lang="fr">/, 'the refreshed page keeps its language';
}

my $status = Koha::Plugin::Pro::Koha::Import::PublicStatus::page();
my ($json) = $status =~ /const languages=(.*);\n/;
my $strings = decode_json($json);
is_deeply [ sort keys %$strings ], [qw(cy en es fr ga gd)], 'the public page has every language';
is $strings->{ga}{status_running}, 'Iompórtáil ar siúl', 'with its accents';
done_testing;
