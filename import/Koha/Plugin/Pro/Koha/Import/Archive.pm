package Koha::Plugin::Pro::Koha::Import::Archive;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use IO::Uncompress::Unzip qw($UnzipError);
use JSON::PP;
use Digest::SHA;
use MIME::Base64 qw(decode_base64 encode_base64);
use Koha::Plugin::Pro::Koha::Import::SQL;
use Koha::Plugin::Pro::Koha::Import::SchemaFamilies;
sub fail { die "Koha import: $_[0]\n" }
sub read_json {
    my ($store, $name, $limit) = @_;
    my $fh = $store->open_private($name, O_RDONLY);
    my $size = read($fh, my $raw, $limit+1);
    fail('metadata_too_large') unless defined($size) && $size <= $limit;
    my $v = eval { JSON::PP->new->utf8->decode($raw) };
    fail('invalid_metadata') unless ref($v) eq 'HASH';
    return $v;
}
sub validate_template_images {
    my ($runtime)=@_;
    return 1 if ($runtime->{format}//'') eq 'koha-source-runtime-v1';
    fail('invalid_runtime_capsule') unless ref($runtime->{template_images}) eq 'ARRAY'
        && @{$runtime->{template_images}}<=5000
        && ref($runtime->{skipped_template_images}) eq 'ARRAY'
        && @{$runtime->{skipped_template_images}}<=5000;
    my ($total,%seen)=(0);
    for my $asset (@{$runtime->{template_images}}) {
        fail('invalid_template_image') unless ref($asset) eq 'HASH'
            && ($asset->{path}//'') =~ m{\A(?:intranet-tmpl/prog/img|opac-tmpl/bootstrap/images)/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*\z}
            && !grep {$_ eq '.' || $_ eq '..'} split m{/},$asset->{path}
            && $asset->{path} =~ /\.(?:gif|png|jpe?g|jpe|jfif|svg|webp|ico|bmp|apng|avif|jxl|tiff?)\z/i
            && !$seen{$asset->{path}}++
            && ($asset->{sha256}//'') =~ /\A[0-9a-f]{64}\z/
            && defined($asset->{bytes}) && $asset->{bytes}=~/\A\d+\z/ && $asset->{bytes}<=10*1024*1024
            && ($asset->{data_base64}//'') =~ /\A(?:[A-Za-z0-9+\/]{4})*(?:[A-Za-z0-9+\/]{2}==|[A-Za-z0-9+\/]{3}=)?\z/;
        my $raw=decode_base64($asset->{data_base64});
        fail('invalid_template_image') unless length($raw)==$asset->{bytes}
            && encode_base64($raw,'') eq $asset->{data_base64}
            && Digest::SHA::sha256_hex($raw) eq $asset->{sha256};
        $total+=length($raw);fail('template_image_archive_limit') if $total>96*1024*1024;
    }
    for my $item (@{$runtime->{skipped_template_images}}) {
        fail('invalid_template_image') unless ref($item) eq 'HASH'
            && ($item->{reason}//'') =~ /\A[a-z_]+\z/
            && (!defined($item->{path}) || $item->{path}=~m{\A[A-Za-z0-9_./-]{1,240}\z})
            && (!defined($item->{directory}) || $item->{directory}=~m{\A[A-Za-z0-9_./-]{1,120}\z});
    }
    return 1;
}
sub unpack {
    my ($class, $store, $id) = @_;
    fail('invalid_job_identity') unless $id =~ /\A[0-9a-f]{32}\z/;
    my $fh = $store->open_private("$id.zip", O_RDONLY);
    my $zip = IO::Uncompress::Unzip->new($fh, Strict=>1) or fail('invalid_zip');
    my (%seen, %digests);
    while (1) {
        my $name = $zip->getHeaderInfo->{Name};
        fail('unexpected_zip_entry') unless defined($name) && $name =~ /\A(?:data\.sql|schema\.json|manifest\.json|source-koha-conf\.xml|source-runtime\.json)\z/ && !$seen{$name}++;
        my $out = $store->open_private("$id.$name", O_WRONLY|O_CREAT|O_EXCL);
        my $sha = Digest::SHA->new(256);
        my $bytes = 0;
        my $limit = $name eq 'data.sql' ? 1024**4 : $name eq 'source-runtime.json' ? 192*1024**2 : $name eq 'schema.json' ? 32*1024**2 : $name eq 'source-koha-conf.xml' ? 4*1024**2 : 1024**2;
        while (1) {
            my $n = $zip->read(my $buffer, 1024*1024);
            fail('damaged_zip_entry') unless defined($n) && $n >= 0;
            last unless $n;
            $bytes += $n; fail('archive_size_limit') if $bytes > $limit;
            print {$out} $buffer or fail('private_storage_full');
            $sha->add($buffer);
        }
        close($out) or fail('private_storage_full');
        $digests{$name} = {bytes=>$bytes, sha256=>$sha->hexdigest};
        my $next = $zip->nextStream;
        fail('damaged_zip') unless defined($next) && $next >= 0;
        last unless $next;
    }
    my $manifest = read_json($store, "$id.manifest.json", 1024**2);
    my $schema = read_json($store, "$id.schema.json", 32*1024**2);
    my $with_config=($manifest->{format}//'') eq 'koha-export-v2';
    fail('missing_archive_entries') unless keys(%seen)==($with_config?5:3)
        && (!$with_config || ($seen{'source-koha-conf.xml'} && $seen{'source-runtime.json'}));
    fail('unsupported_archive_format') unless ($manifest->{format}//'') =~ /\Akoha-export-v[12]\z/
        && ($schema->{format}//'') eq 'koha-export-schema-v1'
        && ($manifest->{export_id}//'') =~ /\A[0-9a-f]{32}\z/
        && ($manifest->{consistency}//'') =~ /\A(?:single_transaction_innodb|single_transaction_with_nontransactional_tables)\z/;
    for my $name ('data.sql', 'schema.json', $with_config?('source-koha-conf.xml','source-runtime.json'):()) {
        my $entry = $manifest->{files}{$name};
        fail('checksum_mismatch') unless ref($entry) eq 'HASH' && ($entry->{sha256}//'') eq $digests{$name}{sha256}
            && ($entry->{bytes}//-1) == $digests{$name}{bytes};
    }
    if ($with_config) {
        my $runtime=read_json($store,"$id.source-runtime.json",192*1024**2);
        fail('invalid_runtime_capsule') unless ($runtime->{format}//'') =~ /\Akoha-source-runtime-v[12]\z/
            && ref($runtime->{effective_config}) eq 'HASH' && ref($runtime->{referenced_files}) eq 'ARRAY'
            && ($runtime->{source_config_sha256}//'') eq $digests{'source-koha-conf.xml'}{sha256}
            && ($runtime->{database}//'') eq ($schema->{database}//'')
            && ($runtime->{koha_database_version}//'') eq ($schema->{koha_database_version}//'');
        validate_template_images($runtime);
    }
    fail('invalid_source_schema') unless ref($schema->{tables}) eq 'ARRAY' && @{$schema->{tables}} && ref($manifest->{tables}) eq 'ARRAY';
    my $family = $schema->{family}//'';
    my $definition = Koha::Plugin::Pro::Koha::Import::SchemaFamilies->definitions->{families}{$family};
    fail('official_reference_unavailable') unless $definition;
    fail('source_reference_mismatch') unless ($schema->{reference}{sha256}//'') eq $definition->{reference}{sha256}
        && ($manifest->{reference}{sha256}//'') eq $definition->{reference}{sha256}
        && ($manifest->{family}//'') eq $family && ($manifest->{database}//'') eq ($schema->{database}//'')
        && ($manifest->{koha_database_version}//'') eq ($schema->{koha_database_version}//'')
        && ($schema->{koha_database_version}//'') =~ /\A\Q$family\E/;
    my %official = map { $_=>1 } @{$definition->{tables}};
    my %tables;
    for my $t (@{$schema->{tables}}) {
        my $name = $t->{name}//'';
        fail('unrecognized_source_table') unless $name =~ /\A[a-zA-Z0-9_]+\z/ && $official{$name} && !$tables{$name};
        fail('invalid_source_columns') unless ref($t->{columns}) eq 'ARRAY' && @{$t->{columns}};
        my %columns;
        for my $c (@{$t->{columns}}) { fail('invalid_source_column') unless ($c->{name}//'') =~ /\A[a-zA-Z0-9_]+\z/ && !$columns{$c->{name}}++ }
        $tables{$name} = $t;
    }
    if ($manifest->{consistency} eq 'single_transaction_with_nontransactional_tables') {
        my @nontransactional=sort map {$_->{name}} grep {uc($_->{engine}//'') ne 'INNODB'} @{$schema->{tables}};
        fail('invalid_consistency_metadata') unless @nontransactional && ref($manifest->{nontransactional_tables}) eq 'ARRAY'
            && ref($schema->{nontransactional_tables}) eq 'ARRAY'
            && join(',',@nontransactional) eq join(',',sort @{$manifest->{nontransactional_tables}})
            && join(',',@nontransactional) eq join(',',sort @{$schema->{nontransactional_tables}});
    }
    fail('source_table_manifest_mismatch') unless join(',', sort keys %tables) eq join(',', sort @{$manifest->{tables}});
    # Validate every literal before opening a destination write transaction.
    my $sql = $store->open_private("$id.data.sql", O_RDONLY);
    Koha::Plugin::Pro::Koha::Import::SQL->rows($sql, \%tables, sub {});
    return ($manifest, $schema, \%tables);
}
1;
