package Koha::Plugin::Pro::Koha::Import::Runtime;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use Digest::SHA qw(sha256_hex);
use MIME::Base64 qw(decode_base64);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use POSIX ();
use JSON::PP;
use Koha::Plugin::Pro::Koha::Import::Archive;

# This extends the earlier operational/settings projections: preserve hosting
# identity, carry library policy, and do not replay historic jobs or notices.
my %ENVIRONMENT=map {lc($_)=>1} qw(Version SearchEngine OPACBaseURL staffClientBaseURL
    SessionRestrictionByIP StaffLoginLibraryBasedOnIP UsageStatsID UsageStatsLastUpdateTime
    UsageStatsLibraryUrl UsageStatsPublicID);
my %ENCRYPTED=(borrowers=>{secret=>1},aqbookseller_interfaces=>{password=>1},
    file_transports=>{password=>1,key_file=>1});
my @XML_LIBRARY=qw(timezone useldapserver ldapserver usecas casServerUrl casLogout cas
    useshibboleth shibboleth smtp_server smtp_user smtp_pass smtp_port smtp_ssl smtp_timeout);
sub fail {die "Koha import: $_[0]\n"}
sub read_bytes {
    my ($store,$name,$limit)=@_;my $fh=$store->open_private($name,O_RDONLY);
    my $n=read($fh,my $raw,$limit+1);fail('runtime_file_unavailable') unless defined($n) && $n<=$limit;
    return $raw;
}
sub new {
    my ($class,$engine)=@_;my $self=bless {engine=>$engine},$class;
    my ($store,$id)=@{$engine}{qw(store id)};
    if (-e "$store->{root}/$id.source-runtime.json") {
        $self->{profile}=Koha::Plugin::Pro::Koha::Import::Archive::read_json($store,"$id.source-runtime.json",192*1024**2);
        $self->{source_key}=$self->{profile}{effective_config}{encryption_key};
        $engine->log_line('SOURCE CONFIGURATION: koha-conf.xml, effective settings and referenced key/certificate material retained privately; database credentials and hosting paths are not copied over the destination.');
        my $items=$self->{profile}{optional_items};
        if (ref($items) eq 'ARRAY') {
            require Koha::Plugin::Pro::Koha::Import::ConfigCapsule;
            my $labels=Koha::Plugin::Pro::Koha::Import::ConfigCapsule->optional_labels;
            for my $item (grep {ref($_) eq 'HASH' && $labels->{$_->{key}//''}} @$items) {
                $engine->log_line("OPTIONAL ITEM $labels->{$item->{key}}: ".($item->{included}
                    ? 'selected for the export' : 'not selected for the export; this server keeps its own'));
            }
        }
    } else {
        $engine->log_line('REVIEW: this older ZIP has no source configuration capsule. Library data can be replaced; source-key-dependent credentials may require a fresh export.');
    }
    $self->{destination_key}=$engine->{options}{destination_encryption_key};
    unless (defined $self->{destination_key}) {
        $self->{destination_key}=eval {require C4::Context;C4::Context->config('encryption_key')};
    }
    eval {
        require Koha::Plugin::Pro::Koha::Import::Environment;
        my $path=Koha::Plugin::Pro::Koha::Import::Environment->configuration;
        open my $fh,'<:raw',$path or die;local $/;my $raw=<$fh>;
        $self->{destination_config_path}=$path;$self->{destination_config_sha256}=sha256_hex($raw);
    };
    return $self;
}
sub import_template_images {
    my ($self)=@_;
    my $runtime=$self->{profile}//{};my $images=$runtime->{template_images};
    my $engine=$self->{engine};
    if (ref($runtime->{skipped_template_images}) eq 'ARRAY') {
        my %reasons;
        ++$reasons{$_->{reason}//'unknown'} for @{$runtime->{skipped_template_images}};
        $engine->log_line('TEMPLATE IMAGES SOURCE: captured '.(ref($images) eq 'ARRAY'?scalar(@$images):0)
            .', skipped '.scalar(@{$runtime->{skipped_template_images}})
            .(keys(%reasons)?'; skip reasons: '.join(', ',map {$_.'='.$reasons{$_}} sort keys %reasons):''));
        for my $item (@{$runtime->{skipped_template_images}}) {
            $engine->log_line('TEMPLATE IMAGE NOT CAPTURED: '.($item->{path}//$item->{directory}//'source image').'; '.($item->{reason}//'review'));
        }
    }
    return unless ref($images) eq 'ARRAY' && @$images;
    my ($instance,$root);
    eval {
        require Koha::Plugin::Pro::Koha::Import::Environment;
        my $conf=Koha::Plugin::Pro::Koha::Import::Environment->configuration;
        ($instance)=$conf =~ m{\A/etc/koha/sites/([A-Za-z0-9_-]+)/koha-conf\.xml\z};
        fail('template_asset_destination_unavailable') unless $instance;
        my $asset_parent="/var/lib/koha/$instance/bridge-status-public/assets";
        my @marker=lstat("/var/lib/koha/$instance/bridge-status-public/.bridge-assets-enabled");
        fail('template_asset_route_unavailable') unless @marker && -f _ && !-l _ && $marker[4]==0 && !($marker[2]&0022);
        my @st=lstat("/var/lib/koha/$instance/bridge-status-public");
        fail('template_asset_destination_unavailable') unless @st && -d _ && !-l _ && $st[4]==$> && !($st[2]&0022);
        unless (-e $asset_parent) { mkdir($asset_parent,0755) or fail('template_asset_destination_unavailable');chmod(0755,$asset_parent) or fail('template_asset_destination_unavailable') }
        my @parent_stat=lstat($asset_parent);fail('template_asset_destination_unavailable') unless @parent_stat && -d _ && !-l _ && $parent_stat[4]==$> && !($parent_stat[2]&0022);
        $root=File::Spec->catdir($asset_parent,$engine->{id});
        unless (-e $root) { mkdir($root,0755) or fail('template_asset_destination_unavailable');chmod(0755,$root) or fail('template_asset_destination_unavailable') }
        my @asset_root=lstat($root);fail('template_asset_destination_unavailable') unless @asset_root && -d _ && !-l _ && $asset_root[4]==$> && !($asset_root[2]&0022);
        chmod(0755,$root) or fail('template_asset_destination_unavailable');
        my %captured=map {$_->{path}=>1} @$images;
        my $written=0;
        for my $asset (@$images) {
            my $path=$asset->{path};
            fail('invalid_template_image') unless defined($path)
                && $path =~ m{\A(?:intranet-tmpl/prog/img|opac-tmpl/bootstrap/images)/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*\z}
                && !grep {$_ eq '.' || $_ eq '..'} split m{/},$path;
            my $raw=decode_base64($asset->{data_base64}//'');
            fail('invalid_template_image') unless length($raw)==$asset->{bytes}
                && length($raw)<=10*1024*1024 && sha256_hex($raw) eq $asset->{sha256};
            my @parts=split m{/},$path;my $file=pop @parts;my $dir=$root;
            for my $part (@parts) {
                $dir=File::Spec->catdir($dir,$part);
                unless (-e $dir) {mkdir($dir,0755) or fail('template_asset_write_failed');chmod(0755,$dir) or fail('template_asset_write_failed')}
                my @st=lstat($dir);fail('template_asset_write_failed') unless @st && -d _ && !-l _ && $st[4]==$> && !($st[2]&0022);
                chmod(0755,$dir) or fail('template_asset_write_failed');
            }
            my $target=File::Spec->catfile($dir,$file);
            sysopen(my $fh,$target,O_WRONLY|O_CREAT|O_EXCL,0644) or fail('template_asset_write_failed');
            binmode $fh;print {$fh} $raw or fail('template_asset_write_failed');close($fh) or fail('template_asset_write_failed');
            chmod(0644,$target) or fail('template_asset_write_failed');++$written;
        }
        my $select=$engine->{db}->prepare(q{SELECT variable,value FROM systempreferences WHERE variable IN ('IntranetUserCSS','OPACUserCSS')});
        $select->execute;my $update=$engine->{db}->prepare(q{UPDATE systempreferences SET value=? WHERE variable=?});
        my $rewritten=0;
        my $legacy_family=$runtime->{koha_database_version}//'';
        my $target_family=$engine->{destination_version}//'';
        my ($source_major,$source_minor)=$legacy_family =~ /\A(\d+)\.(\d{2})/;
        my ($target_major,$target_minor)=$target_family =~ /\A(\d+)\.(\d{2})/;
        my $legacy_style_upgrade=defined($source_major) && defined($target_major)
            && ($target_major*100+$target_minor)>($source_major*100+$source_minor);
        while (my $row=$select->fetchrow_arrayref) {
            my ($variable,$css)=@$row;next unless defined($css) && length($css);
            my $before=$css;
            $css =~ s{(?:(?:https?:)?//[^/\s"')]+)?/((?:intranet-tmpl/prog/img|opac-tmpl/bootstrap/images)/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*)}{
                my $path=$1;
                $captured{$path} ? "/bridge-assets/$engine->{id}/$path" : $&
            }gex;
            if ($legacy_style_upgrade && lc($variable) eq 'intranetusercss') {
                my $prefix="/bridge-assets/$engine->{id}/intranet-tmpl/prog/img/";
                if (my ($legacy_rule)=$css =~ /(\.navbar-header\s*\{[^}]*\Q$prefix\E[^}]*\})/s) {
                    unless ($css =~ /#logo\.navbar-brand\s*\{[^}]*\Q$prefix\E/s) {
                        (my $modern_rule=$legacy_rule) =~ s/\.navbar-header/#logo.navbar-brand/;
                        $css .= "\n/* Koha Bridge: adapt the older staff logo selector to this Koha header. */\n"
                            .$modern_rule."\n#logo.navbar-brand { padding: 0; }\n#logo.navbar-brand img { display: none; }\n";
                        $engine->log_line('STYLE COMPATIBILITY: copied the source .navbar-header logo rule to the destination #logo.navbar-brand selector and hid the default Koha icon.');
                    }
                }
            }
            if ($css ne $before) {$update->execute($css,$variable);++$rewritten}
        }
        $engine->log_line("TEMPLATE IMAGES: staged $written source image files and rewrote image URLs in $rewritten Koha style preferences.");
        1;
    } or do {
        my $reason=$@||'template_asset_import_failed';$reason =~ s/\s+\z//;
        $engine->log_line("REVIEW: source template images were not applied ($reason); database import continues and original CSS references remain where unchanged.");
    };
}
sub verify_configuration {
    my ($self)=@_;return unless $self->{destination_config_path};
    open my $fh,'<:raw',$self->{destination_config_path} or fail('destination_configuration_changed');
    local $/;my $raw=<$fh>;
    fail('destination_configuration_changed') unless sha256_hex($raw) eq $self->{destination_config_sha256};
}
sub field {
    my ($self,$table,$column,$raw,$record,$definition)=@_;
    return $raw unless $ENCRYPTED{$table} && $ENCRYPTED{$table}{$column} && defined($raw) && length($raw);
    my $engine=$self->{engine};my $note=sub {$engine->log_line("CREDENTIAL $table line $record->{line} row $record->{row} column $column: $_[0]")};
    my ($source,$target)=@{$self}{qw(source_key destination_key)};
    if (defined($definition->{max_length}) && length($raw)>$definition->{max_length}) {
        $note->('REVIEW: original encrypted field exceeds destination capacity; left empty instead of truncating ciphertext, original retained in ZIP');return undef;
    }
    if (!defined($source) || ref($source) || !length($source) || $source eq '__ENCRYPTION_KEY__'
        || !defined($target) || ref($target) || !length($target) || $target eq '__ENCRYPTION_KEY__') {
        $note->('REVIEW: encryption context unavailable; original value preserved, usability not verified');return $raw;
    }
    return $raw if $source eq $target;
    my $converted=eval {
        require Crypt::CBC;
        my $from=Crypt::CBC->new(-key=>$source,-cipher=>'Cipher::AES',-nodeprecate=>1);
        my $to=Crypt::CBC->new(-key=>$target,-cipher=>'Cipher::AES',-nodeprecate=>1);
        my $plain;
        if ($raw =~ /\A[0-9a-fA-F]+\z/ && length($raw)>=64 && length($raw)%32==0) {$plain=$from->decrypt_hex($raw)}
        else {$plain=$raw;$note->('legacy plaintext credential will be encrypted for the destination')}
        my $value=$to->encrypt_hex($plain);
        fail('credential_roundtrip_failed') unless $to->decrypt_hex($value) eq $plain;
        $value;
    };
    unless (defined($converted) && !$@) {$note->('REVIEW: credential conversion failed; original retained in ZIP and opaque value preserved');return $raw}
    if (defined($definition->{max_length}) && length($converted)>$definition->{max_length}) {
        $note->('REVIEW: destination encrypted field is too short; value left empty and original retained in ZIP');return undef;
    }
    $note->('re-encrypted and roundtrip-verified under the destination key');
    return $converted;
}
sub row {
    my ($self,$table,$values,$record)=@_;my $engine=$self->{engine};
    return 'source browser sessions are not reusable on this destination; log in again' if $table eq 'sessions';
    return 'source access tokens are not reused on the destination' if $table eq 'oauth_access_tokens';
    return 'destination hosting preference preserved' if $table eq 'systempreferences' && $ENVIRONMENT{lc($values->{variable}//'')};
    if ($table eq 'background_jobs' && ($values->{status}//'') =~ /\A(?:new|queued|enqueued|started)\z/) {
        $values->{status}='cancelled';
        $engine->log_line("RUNTIME $table line $record->{line} row $record->{row}: historical runnable job cancelled; data retained");
    }
    if ($table eq 'message_queue' && ($values->{status}//'') eq 'pending') {
        $values->{status}='failed';
        $engine->log_line("RUNTIME $table line $record->{line} row $record->{row}: pending historical notice held as failed; no automatic resend");
    }
    return undef;
}
sub configuration_proposal {
    my ($self)=@_;return unless $self->{profile};
    my $engine=$self->{engine};my ($store,$id)=@{$engine}{qw(store id)};
    my $okay=eval {
        require XML::LibXML;
        require Koha::Plugin::Pro::Koha::Import::Environment;
        my $target=Koha::Plugin::Pro::Koha::Import::Environment->configuration;
        open my $fh,'<:raw',$target or fail('destination_configuration_unavailable');
        my $n=read($fh,my $current,4*1024**2+1);fail('destination_configuration_unavailable') unless defined($n) && $n<=4*1024**2;
        my $source=read_bytes($store,"$id.source-koha-conf.xml",4*1024**2);
        my $parser=XML::LibXML->new(no_network=>1,expand_entities=>0,load_ext_dtd=>0);
        my $src=$parser->load_xml(string=>$source);my $dst=$parser->load_xml(string=>$current);
        # Ask the parser, because Koha's own template mentions <!ENTITY in a comment.
        fail('external_configuration_include_requires_review') if grep {$_->internalSubset || $_->externalSubset} $src,$dst;
        my ($sc)=$src->findnodes('/yazgfs/config');my ($dc)=$dst->findnodes('/yazgfs/config');
        fail('configuration_layout_requires_review') unless $sc && $dc;
        my @changed;
        my %assets=map {($_->{source_path}//'')=>$_} @{$self->{profile}{referenced_files}};
        my $rewrite=sub {
            my ($node)=@_;
            for my $leaf ($node,$node->findnodes('.//*[not(*)]')) {
                next if $leaf->findnodes('./*');
                my $asset=$assets{$leaf->textContent} or next;
                unless (defined($asset->{data_base64})) {$engine->log_line('REVIEW: a referenced source authentication certificate/key file was unreadable');next}
                fail('invalid_configuration_asset') unless $asset->{data_base64} =~ /\A[A-Za-z0-9+\/]*={0,2}\z/
                    && ($asset->{sha256}//'') =~ /\A[0-9a-f]{64}\z/;
                my $raw=decode_base64($asset->{data_base64});
                fail('invalid_configuration_asset') unless length($raw)<=1024**2 && length($raw)==$asset->{bytes} && sha256_hex($raw) eq $asset->{sha256};
                my $folder=Koha::Plugin::Pro::Koha::Import::Store->new("$store->{root}/runtime-assets");
                my $name='cfg-'.$asset->{sha256}.'.bin';
                if (-e "$folder->{root}/$name") {fail('configuration_asset_changed') unless sha256_hex(read_bytes($folder,$name,1024**2)) eq $asset->{sha256}}
                else {my $file=$folder->open_private($name,O_WRONLY|O_CREAT|O_EXCL);print {$file} $raw or fail('configuration_asset_write_failed');close $file}
                $leaf->removeChildNodes;$leaf->appendText("$folder->{root}/$name");
            }
        };
        for my $name (@XML_LIBRARY) {
            my @source_nodes=$sc->findnodes('./'.$name);next unless @source_nodes;
            # Every packaged koha-conf.xml has includes in its Zebra sections, which
            # are never copied. Only an include inside a copied setting matters.
            fail('external_configuration_include_requires_review')
                if grep {$_->findnodes('descendant-or-self::*[namespace-uri()="http://www.w3.org/2001/XInclude"]')} @source_nodes;
            my @target_nodes=$dc->findnodes('./'.$name);
            my $before=join('',map {$_->toString(0)} @target_nodes);
            my @copies=map {$dst->importNode($_,1)} @source_nodes;
            $rewrite->($_) for @copies;
            my $after=join('',map {$_->toString(0)} @copies);
            next if $before eq $after;
            $_->unbindNode for @target_nodes;
            $dc->appendChild($_) for @copies;
            push @changed,$name;
        }
        unless (@changed) {$engine->log_line('CONFIGURATION: source library/authentication XML settings already match or were not exported; destination hosting identity retained');return 1}
        my $prepared=$dst->toString(0);
        my $output=$store->open_private("$id.destination-config.proposed.xml",O_WRONLY|O_CREAT|O_EXCL);
        print {$output} $prepared or fail('configuration_proposal_write_failed');close($output) or fail('configuration_proposal_write_failed');
        my $plan={format=>'koha-runtime-config-plan-v1',job_id=>$id,target=>$target,
            original_sha256=>sha256_hex($current),proposed_sha256=>sha256_hex($prepared),fields=>\@changed,
            source_config_sha256=>$self->{profile}{source_config_sha256}};
        my $planfile=$store->open_private("$id.configuration-plan.json",O_WRONLY|O_CREAT|O_EXCL);
        print {$planfile} Koha::Plugin::Pro::Koha::Import::Store::json($plan);close($planfile);
        $engine->{job}{configuration}={state=>'prepared',fields=>\@changed,plan=>"$id.configuration-plan.json"};
        $store->save($engine->{job});
        $engine->log_line('CONFIGURATION PREPARED: '.join(', ',@changed).'; destination database connection, encryption/signing keys, paths, search, cache and service bindings retained.');
        1;
    };
    $engine->log_line('REVIEW: library/authentication XML transposition needs administrator publication; original configuration capsule remains private.') unless $okay;
}
sub publish_configuration {
    my ($self)=@_;my $engine=$self->{engine};
    return unless ($engine->{job}{configuration}{state}//'') eq 'prepared';
    my $conf=$self->{destination_config_path}//'';
    if ($conf =~ m{\A/etc/koha/sites/([A-Za-z0-9_-]+)/koha-conf\.xml\z}) {
        my $helper='/usr/local/libexec/koha-bridge-apply-runtime-'.$1;
        my @st=lstat($helper);
        if (@st && -f _ && !-l _ && $st[4]==0 && !($st[2]&0022)) {
            my $pid=open(my $response,'-|');
            if (defined($pid) && !$pid) {
                open STDERR,'>','/dev/null';
                exec {'sudo'} 'sudo','-n','--',$helper or POSIX::_exit(1);
            }
            if ($pid) {
                my $n=read($response,my $raw,65537);my $closed=close($response);
                my $result=eval {JSON::PP->new->decode($raw)};
                if ($closed && defined($n) && $n<=65536 && ref($result) eq 'HASH' && $result->{applied}) {
                    $engine->{job}{configuration}{state}='applied_restart_required';
                    $engine->log_line('CONFIGURATION APPLIED: source library/authentication settings transposed; restart destination Plack to load XML changes.');
                    $engine->{store}->save($engine->{job});return;
                }
            }
        }
    }
    $engine->log_line('REVIEW: configuration proposal is ready but needs administrator publication. Use the supplied apply_koha_bridge_configuration.py helper, then restart destination Plack. No database credentials or hosting identity were changed.');
}
1;
