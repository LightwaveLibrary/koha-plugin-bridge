package Koha::Plugin::Pro::Koha::Import::ConfigCapsule;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use MIME::Base64 qw(encode_base64);
use Fcntl qw(:DEFAULT);
use POSIX qw(strftime);
use File::Find qw(find);
use File::Spec;
use Koha::Plugin::Pro::Koha::Import::Environment;
use Koha::Plugin::Pro::Koha::Import::Store;

my @FIELDS=qw(encryption_key api_secret_passphrase timezone useldapserver ldapserver
    usecas casServerUrl casLogout cas useshibboleth shibboleth enable_plugins
    pluginsdir upload_path tmp_path tls key cert ca memcached_servers memcached_namespace
    message_broker zebra_bib_index_mode zebra_auth_index_mode smtp_server smtp_user
    smtp_pass smtp_port smtp_ssl smtp_timeout smtp_debug);
# Items a person can leave out of an export, with their koha-conf.xml settings.
my @OPTIONAL=(
    {key=>'timezone',label=>'Time zone',fields=>[qw(timezone)]},
    {key=>'ldap',label=>'LDAP login',fields=>[qw(useldapserver ldapserver)]},
    {key=>'shibboleth',label=>'Shibboleth login',fields=>[qw(useshibboleth shibboleth)]},
    {key=>'cas',label=>'CAS login settings from koha-conf.xml',fields=>[qw(usecas casServerUrl casLogout cas)]},
    {key=>'smtp',label=>'Default mail server',
        fields=>[qw(smtp_server smtp_user smtp_pass smtp_port smtp_ssl smtp_timeout smtp_debug)]},
    {key=>'template_images',label=>'Template images',fields=>[]},
);
my $IMAGE=qr/\.(?:gif|png|jpe?g|jpe|jfif|svg|webp|ico|bmp|apng|avif|jxl|tiff?)\z/i;
sub fail {die "Koha import: $_[0]\n"}
sub bytes {
    my ($path,$limit)=@_;
    open my $fh,'<:raw',$path or fail('configuration_capture_failed');
    my $n=read($fh,my $raw,$limit+1);
    fail('configuration_capture_failed') unless defined($n) && $n<=$limit;
    return $raw;
}
sub plain {
    my ($value,$depth)=@_;$depth//=0;
    fail('unsupported_configuration_structure') if $depth>24;
    return $value unless ref($value);
    return {map {$_=>plain($value->{$_},$depth+1)} keys %$value} if ref($value) eq 'HASH';
    return [map {plain($_,$depth+1)} @$value] if ref($value) eq 'ARRAY';
    fail('unsupported_configuration_structure');
}
sub optional_labels {return {map {$_->{key}=>$_->{label}} @OPTIONAL}}
sub setting {
    my ($name,$part)=@_;
    my $value=eval {C4::Context->config($name)};
    $value=ref($value) eq 'HASH' ? $value->{$part} : undef if defined $part;
    # An empty XML element is read as an empty hash.
    return defined($value) && !ref($value) && $value =~ /\S/ ? $value : undef;
}
# Report whether each optional item is set on this server. The state is on, off
# (filled in but turned off), default or none. The detail never holds a secret.
sub optional_items {
    my ($class)=@_;
    require C4::Context;
    my %found;
    my $zone=setting('timezone');
    $found{timezone}=defined($zone) ? ['on',$zone] : ['none'];
    for my $login (['ldap','useldapserver','ldapserver','hostname'],['shibboleth','useshibboleth','shibboleth']) {
        my ($key,$switch,$block,$part)=@$login;
        my $details=eval {C4::Context->config($block)};
        $found{$key}=[setting($switch) ? 'on' : ref($details) eq 'HASH' && %$details ? 'off' : 'none',
            defined($part) ? setting($block,$part) : undef];
    }
    $found{cas}=[setting('usecas') ? 'on' : (grep {defined setting($_)} qw(casServerUrl casLogout)) ? 'off' : 'none',
        setting('casServerUrl')];
    my $host=setting('smtp_server','host');
    my $legacy=grep {defined setting($_)} qw(smtp_server smtp_user);
    my $own=$legacy || defined(setting('smtp_server','user_name'))
        || (defined($host) && $host !~ /\A(?:localhost|127\.0\.0\.1|::1)\z/i);
    $found{smtp}=[$own ? 'on' : defined($host) ? 'default' : 'none',$host//setting('smtp_server')];
    my $images=0;
    for my $root (image_roots()) {
        my ($prefix,$base,@parts)=@$root;
        next unless defined($base) && !ref($base) && File::Spec->file_name_is_absolute($base);
        my $dir=File::Spec->catdir($base,@parts);next unless -d $dir;
        eval {find({no_chdir=>1,wanted=>sub {++$images if /$IMAGE/ && !-l $_ && -f _}},$dir)};
    }
    $found{template_images}=$images ? ['on',"$images files"] : ['none'];
    return [map {{key=>$_->{key},label=>$_->{label},state=>$found{$_->{key}}[0],detail=>$found{$_->{key}}[1]}} @OPTIONAL];
}
# Remove unselected settings, so that their passwords never enter the ZIP.
sub without_fields {
    my ($xml,@fields)=@_;
    return $xml unless @fields;
    require XML::LibXML;
    my $names=join('|',@fields);
    my $selected=eval {
        my $document=XML::LibXML->new(no_network=>1,expand_entities=>0,load_ext_dtd=>0)->load_xml(string=>$xml);
        my ($config)=$document->findnodes('/yazgfs/config') or die;
        my @remove=((map {$config->findnodes('./'.$_)} @fields),
            grep {$_->data =~ /<\s*(?:$names)\b/} $document->findnodes('//comment()'));
        return $xml unless @remove;
        $_->unbindNode for @remove;
        $document->toString(0);
    };
    fail('configuration_selection_failed') unless defined $selected;
    return $selected;
}
sub image_roots {
    require C4::Context;
    return (
        ['intranet-tmpl/prog/img',C4::Context->config('intrahtdocs'),'prog','img'],
        ['opac-tmpl/bootstrap/images',C4::Context->config('opachtdocs'),'bootstrap','images'],
    );
}
sub template_images {
    my ($class)=@_;
    my @roots=image_roots();
    my (@assets,@skipped);my ($total,$bytes)=(0,0);
    # Keep the metadata capsule bounded in memory on older Koha hosts. A skipped
    # oversized asset is reported; it must never prevent the database export.
    my $max_image=5*1024*1024;my $max_total=24*1024*1024;my $max_files=5000;
    for my $root (@roots) {
        my ($prefix,$base,@parts)=@$root;
        unless (defined($base) && !ref($base) && File::Spec->file_name_is_absolute($base)) {
            push @skipped,{directory=>$prefix,reason=>'source_template_directory_unavailable'};next;
        }
        my $dir=File::Spec->catdir($base,@parts);
        my @rootstat=lstat($dir);
        unless (@rootstat && -d _ && !-l _) {
            push @skipped,{directory=>$prefix,reason=>'source_template_directory_unavailable'};next;
        }
        my $scanned=eval {find({no_chdir=>1,follow=>0,wanted=>sub {
            my $path=$File::Find::name;
            return if -d $path && !-l $path;
            return if -l $path || !-f $path;
            my $rel=File::Spec->abs2rel($path,$dir);$rel =~ s{\\}{/}g;
            return unless $rel =~ /\A[A-Za-z0-9_.-]+(?:\/[A-Za-z0-9_.-]+)*\z/
                && !grep {$_ eq '.' || $_ eq '..'} split m{/},$rel;
            return unless $rel =~ $IMAGE;
            my $name="$prefix/$rel";
            if (@assets >= $max_files) {push @skipped,{path=>$name,reason=>'source_image_count_limit'};return}
            my $size=-s $path;
            if (!defined($size) || $size>$max_image || $total+$size>$max_total) {
                push @skipped,{path=>$name,reason=>'source_image_size_limit'};return;
            }
            my $fh;
            unless (sysopen($fh,$path,O_RDONLY|O_NOFOLLOW)) {
                push @skipped,{path=>$name,reason=>'source_image_unreadable'};return;
            }
            binmode $fh;my $raw='';
            while (1) {my $n=read($fh,my $chunk,1024*1024);last unless defined($n) && $n; $raw.=$chunk;if(length($raw)>$max_image){last}}
            my $closed=close($fh);
            if (!$closed || length($raw)!=$size || length($raw)>$max_image || !-f $path || -l $path) {
                push @skipped,{path=>$name,reason=>'source_image_changed_or_unreadable'};return;
            }
            push @assets,{path=>$name,source_path=>$path,bytes=>length($raw),sha256=>sha256_hex($raw),data_base64=>encode_base64($raw,'')};
            $total+=length($raw);$bytes+=length($raw);
        }},$dir);1};
        unless ($scanned) {
            push @skipped,{directory=>$prefix,reason=>'source_template_scan_failed'};
        }
    }
    @assets=sort {$a->{path} cmp $b->{path}} @assets;
    return (\@assets,\@skipped,{captured=>scalar(@assets),skipped=>scalar(@skipped),bytes=>$bytes});
}
sub capture {
    my ($class,$db,$items)=@_;    # Without a list of item keys, capture them all.
    require C4::Context;
    my $path=Koha::Plugin::Pro::Koha::Import::Environment->configuration;
    my $original=bytes($path,4*1024*1024);
    my %chosen=map {$_=>1} $items ? @$items : map {$_->{key}} @OPTIONAL;
    my @omitted=map {@{$_->{fields}}} grep {!$chosen{$_->{key}}} @OPTIONAL;
    my $xml=without_fields($original,@omitted);
    my %effective=map {$_=>plain(C4::Context->config($_))} @FIELDS;
    delete @effective{@omitted};
    if ($chosen{timezone} && (!defined($effective{timezone}) || $effective{timezone} eq 'local')) {
        my $zone=eval {C4::Context->tz->name};$effective{timezone}=$zone if defined($zone) && $zone ne 'local';
    }
    my ($database)=$db->selectrow_array('SELECT DATABASE()');
    my ($version)=$db->selectrow_array(q{SELECT value FROM systempreferences WHERE variable='Version'});
    my ($template_images,$skipped_images,$image_summary);
    my $image_scan=!$chosen{template_images} || eval {($template_images,$skipped_images,$image_summary)=$class->template_images;1};
    unless ($image_scan) {
        $template_images=[];$skipped_images=[{reason=>'source_template_scan_failed'}];
        $image_summary={captured=>0,skipped=>1,bytes=>0};
    }
    unless ($chosen{template_images}) {
        $template_images=[];$skipped_images=[];$image_summary={captured=>0,skipped=>0,bytes=>0};
    }
    my (%paths,@assets);
    my $walk;
    $walk=sub {
        my ($value,$name)=@_;
        if (ref($value) eq 'HASH') {$walk->($value->{$_},$_) for keys %$value;return}
        if (ref($value) eq 'ARRAY') {$walk->($_,$name) for @$value;return}
        return unless defined($value) && !ref($value) && $name =~ /(?:file|path|key|cert|ca)\z/i
            && $value =~ m{\A/} && $value !~ /[\x00\r\n]/ && !$paths{$value}++ && !-d $value;
        my $raw=eval {bytes($value,1024*1024)};
        push @assets,defined($raw) ? {source_path=>$value,setting=>$name,sha256=>sha256_hex($raw),bytes=>length($raw),data_base64=>encode_base64($raw,'')}
            : {source_path=>$value,setting=>$name,status=>'unreadable'};
    };
    $walk->($effective{$_},$_) for qw(key cert ca ldapserver shibboleth cas);
    my $plugins=eval {$db->selectall_arrayref(q{SELECT plugin_class,plugin_key,plugin_value FROM plugin_data
        WHERE plugin_key IN ('__ENABLED__','__INSTALLED_VERSION__')},{Slice=>{}})} || [];
    my $runtime={format=>'koha-source-runtime-v2',database=>$database,koha_database_version=>$version,
        captured_at=>strftime('%Y-%m-%dT%H:%M:%SZ',gmtime),source_config_path=>$path,
        source_config_sha256=>sha256_hex($xml),effective_config=>\%effective,referenced_files=>\@assets,
        template_images=>$template_images,skipped_template_images=>$skipped_images,
        optional_items=>[map {{key=>$_->{key},included=>$chosen{$_->{key}} ? 1 : 0}} @OPTIONAL],
        template_image_summary=>$image_summary,plugin_inventory=>$plugins};
    my $encoded=Koha::Plugin::Pro::Koha::Import::Store::json($runtime);
    fail('configuration_capsule_too_large') if length($encoded)>192*1024*1024;
    return {config_xml=>$xml,runtime_json=>$encoded,
        source_path=>$path,source_sha256=>sha256_hex($original),template_images=>$template_images};
}
sub unchanged {
    my ($class,$capsule)=@_;
    return 1 unless $capsule->{source_path};
    return 0 unless sha256_hex(bytes($capsule->{source_path},4*1024*1024)) eq $capsule->{source_sha256};
    for my $asset (@{$capsule->{template_images}//[]}) {
        my $raw=eval {bytes($asset->{source_path},10*1024*1024)};
        return 0 unless defined($raw) && length($raw)==$asset->{bytes} && sha256_hex($raw) eq $asset->{sha256};
    }
    return 1;
}
1;
