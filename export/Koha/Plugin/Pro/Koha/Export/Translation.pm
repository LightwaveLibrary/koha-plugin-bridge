package Koha::Plugin::Pro::Koha::Export::Translation;
# Page text in the staff member's Koha language. Each language is one file in
# i18n/, in the format of Koha's own "translate a plugin" method. The files are
# read here without Template Toolkit, so a broken line only falls back to English.
use strict;
use warnings;

(my $FOLDER=__FILE__) =~ s{Translation\.pm\z}{i18n};

sub read_pack {
    my ($name)=@_;
    my %text;
    open my $fh,'<:encoding(UTF-8)',"$FOLDER/$name.inc" or return {};
    while (my $line=<$fh>) {
        next unless $line =~ /\A\s*(\w+)\s*=\s*'((?:[^'\\]|\\.)*)',?\s*\z/;
        my ($key,$value)=($1,$2);
        $value =~ s/\\(.)/$1/g;
        $text{$key}=$value;
    }
    close $fh;
    return \%text;
}
# The languages other than English that have a file.
sub languages {
    opendir my $dir,$FOLDER or return;
    return sort map {/\A([a-z]{2,3}(?:-[A-Za-z0-9]+)*)\.inc\z/ ? $1 : ()} readdir($dir);
}
# Use the language Koha shows this person, or the one that was asked for.
sub koha_language {
    my ($cgi)=@_;
    my $language=eval {
        require C4::Languages;
        my $find=C4::Languages->can('getlanguage');
        unless ($find) {require C4::Templates;$find=C4::Templates->can('getlanguage')}
        $find->($cgi,'intranet');
    };
    return $language || eval {scalar $cgi->cookie('KohaOpacLanguage')} || 'en';
}
sub new {
    my ($class,$language)=@_;
    my %available=map {$_=>1} languages();
    my $self=bless {language=>'en',text=>read_pack('default')},$class;
    my ($base)=($language//'') =~ /\A([a-z]{2,3})(?:-|\z)/ or return $self;
    # The base language first (fr), then the exact one on top (fr-CA).
    for my $name ($base,$base eq $language ? () : $language) {
        next unless $available{$name};
        my $pack=read_pack($name);
        @{$self->{text}}{keys %$pack}=values %$pack;
        $self->{language}=$name;
    }
    return $self;
}
sub language {return $_[0]{language}}
sub has {return defined $_[0]{text}{$_[1]}}
sub plain {return $_[0]{text}{$_[1]}//$_[1]}
# Escape text for HTML. Accented letters become character references, so the page
# reads correctly however Koha encodes its output.
sub escape {
    my ($text)=@_;$text//='';
    $text =~ s/&/&amp;/g;$text =~ s/</&lt;/g;$text =~ s/>/&gt;/g;$text =~ s/"/&quot;/g;
    $text =~ s/([^\x00-\x7e])/'&#'.ord($1).';'/ge;
    return $text;
}
# Return a string as HTML. Values are escaped, unless given as a reference to HTML.
sub html {
    my ($self,$key,%values)=@_;
    my $text=escape($self->plain($key));
    $text =~ s/\{(\w+)\}/!exists($values{$1}) ? "{$1}" : ref($values{$1}) ? ${$values{$1}} : escape($values{$1})/ge;
    return $text;
}
1;
