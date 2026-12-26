package Koha::Plugin::Pro::Koha::Import::BackupCapture;
use strict;
use warnings;
use Digest::SHA;
use Fcntl qw(:DEFAULT);
use IO::Compress::Zip qw($ZipError);
use POSIX qw(strftime);
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::SchemaFamilies;

sub fail { Koha::Plugin::Pro::Koha::Import::Store::fail(@_) }
sub json { Koha::Plugin::Pro::Koha::Import::Store::json(@_) }
sub now { strftime('%Y-%m-%dT%H:%M:%SZ', gmtime) }
sub release_info {
    my ($class,$db)=@_;
    my ($version)=$db->selectrow_array(q{SELECT value FROM systempreferences WHERE variable = 'Version'});
    my $safe=defined($version) && $version =~ /\A[0-9.]{1,32}\z/ ? $version : 'unrecognized';
    return {koha_database_version=>$safe,
        supported_families=>[sort keys %{Koha::Plugin::Pro::Koha::Import::SchemaFamilies->definitions->{families}}]};
}
sub inventory {
    my ($class, $db) = @_;
    my ($version) = $db->selectrow_array(q{SELECT value FROM systempreferences WHERE variable = 'Version'});
    fail('unknown_koha_release') unless ($version//'') =~ /\A(\d+)\.(\d{2})(?:[.\d]|\z)/;
    my $family = "$1.$2";
    my $definition = Koha::Plugin::Pro::Koha::Import::SchemaFamilies->definitions->{families}{$family};
    fail('official_reference_unavailable') unless $definition;
    my %official = map { $_ => 1 } @{$definition->{tables}};
    my ($has_generation)=$db->selectrow_array(q{SELECT COUNT(*) FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA='information_schema' AND TABLE_NAME='COLUMNS' AND COLUMN_NAME='GENERATION_EXPRESSION'});
    my $generation=$has_generation ? 'GENERATION_EXPRESSION' : "''";
    my $all = $db->selectall_arrayref(q{SELECT TABLE_NAME AS name, ENGINE AS engine, TABLE_TYPE AS kind
        FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()}, {Slice=>{}});
    my @tables;
    for my $t (sort { $a->{name} cmp $b->{name} } @$all) {
        next unless $official{$t->{name}};
        fail('unsupported_table_type') unless ($t->{kind}//'') eq 'BASE TABLE' && length($t->{engine}//'');
        my $name = $t->{name};
        fail('invalid_official_table') unless $name =~ /\A[a-zA-Z0-9_]+\z/;
        my (undef, $ddl) = $db->selectrow_array("SHOW CREATE TABLE `$name`");
        # AUTO_INCREMENT counters change during normal writes, independently of schema.
        $ddl =~ s/\bAUTO_INCREMENT=\d+\s*//g;
        my $columns = $db->selectall_arrayref(qq{SELECT COLUMN_NAME AS name, COLUMN_TYPE AS type,
            IS_NULLABLE AS nullable, COLUMN_DEFAULT AS default_value, EXTRA AS extra,
            CHARACTER_SET_NAME AS character_set, COLLATION_NAME AS collation_name,
            $generation AS generation_expression
            FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?
            ORDER BY ORDINAL_POSITION}, {Slice=>{}}, $name);
        my $foreign_keys = $db->selectall_arrayref(q{SELECT CONSTRAINT_NAME AS constraint_name,
            COLUMN_NAME AS column_name, REFERENCED_TABLE_SCHEMA AS referenced_schema,
            REFERENCED_TABLE_NAME AS referenced_table, REFERENCED_COLUMN_NAME AS referenced_column,
            ORDINAL_POSITION AS ordinal_position FROM information_schema.KEY_COLUMN_USAGE
            WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND REFERENCED_TABLE_NAME IS NOT NULL
            ORDER BY CONSTRAINT_NAME, ORDINAL_POSITION}, {Slice=>{}}, $name);
        push @tables, {name=>$name, engine=>$t->{engine}, create_sql=>$ddl, columns=>$columns, foreign_keys=>$foreign_keys};
    }
    fail('no_official_tables') unless @tables;
    my ($database) = $db->selectrow_array('SELECT DATABASE()');
    my %present = map { $_->{name} => 1 } @tables;
    return {format=>'koha-export-schema-v1', database=>$database, koha_database_version=>$version,
        family=>$family, reference=>$definition->{reference}, tables=>\@tables,
        nontransactional_tables=>[map {$_->{name}} grep {uc($_->{engine}) ne 'INNODB'} @tables],
        missing_official_tables=>[grep { !$present{$_} } @{$definition->{tables}}]};
}
sub executable {
    # Fixed system locations: never execute something from a request or writable PATH.
    for my $path ('/usr/bin/mariadb-dump', '/usr/bin/mysqldump', '/usr/local/bin/mariadb-dump', '/usr/local/bin/mysqldump', '/usr/local/mysql/bin/mysqldump') { return $path if -x $path }
    fail('native_dump_client_unavailable');
}
sub quote_option {
    my ($value) = @_;
    fail('unsupported_connection_value') if !defined($value) || ref($value) || $value =~ /[\x00\r\n]/;
    $value =~ s/\\/\\\\/g;
    $value =~ s/"/\\"/g;
    return '"'.$value.'"';
}
sub dump_command {
    my ($class, $program, $file, $schema) = @_;
    return [$program, '--defaults-file='.$file, '--single-transaction', '--quick',
        '--skip-lock-tables', '--compact', '--no-create-info', '--skip-triggers',
        '--skip-routines', '--skip-events', '--skip-add-locks', '--skip-disable-keys',
        '--hex-blob', '--complete-insert', '--default-character-set=utf8mb4',
        '--net-buffer-length=1048576', '--max-allowed-packet=1073741824',
        '--', $schema->{database}, map { $_->{name} } @{$schema->{tables}}];
}
sub capture {
    my ($class, $store, $job, $db, $connection, %options) = @_;
    my ($pid, $pipe, $zip, $archive, $credentials);
    my $id = $job->{id};
    fail('invalid_job_identity') unless $id =~ /\A[0-9a-f]{32}\z/;
    my $partial = "$id.partial";
    my $config = "$id.cnf";
    local $SIG{TERM} = sub { fail('capture_interrupted') };
    local $SIG{INT} = $SIG{TERM};
    my $okay = eval {
        $job->{state} = 'running'; $job->{started_at} = now(); $job->{updated_at} = time;
        my $release=$class->release_info($db);
        @{$job}{keys %$release}=values %$release;
        $store->save($job);
        my $schema = $class->inventory($db);
        $job->{nontransactional_tables}=$schema->{nontransactional_tables};
        my $schema_raw = json($schema);
        $credentials = $store->open_private($config, O_WRONLY|O_CREAT|O_EXCL);
        print {$credentials} "[client]\n" or fail('connection_file_failed');
        for my $key (qw(user password host port socket)) {
            next unless defined($connection->{$key}) && length($connection->{$key});
            print {$credentials} "$key=", quote_option($connection->{$key}), "\n" or fail('connection_file_failed');
        }
        close($credentials) or fail('connection_file_failed'); undef $credentials;
        $archive = $store->open_private($partial, O_WRONLY|O_CREAT|O_EXCL);
        $zip = IO::Compress::Zip->new($archive, Name=>'data.sql', Zip64=>1, Level=>1)
            or fail('zip_creation_failed');
        my $command = $class->dump_command($options{program}//$class->executable, "$store->{root}/$config", $schema);
        # list-form exec, no shell; defaults file is private and never included in ZIP.
        $pid = open($pipe, '-|');
        fail('dump_launch_failed') unless defined $pid;
        if (!$pid) {
            open STDERR, '>', '/dev/null' or POSIX::_exit(1);
            exec {$command->[0]} @$command or POSIX::_exit(1);
        }
        binmode($pipe);
        my $sha = Digest::SHA->new(256);
        my ($bytes, $last) = (0, 0);
        while (1) {
            my $n = read($pipe, my $block, 1024*1024);
            fail('dump_read_failed') unless defined $n;
            last unless $n;
            $zip->print($block) or fail('zip_write_failed');
            $sha->add($block); $bytes += $n;
            if (time - $last >= 2) {
                $job->{sql_bytes} = $bytes; $job->{updated_at} = time;
                $store->save($job); $last = time;
            }
        }
        my $closed = close($pipe); undef $pipe; undef $pid;
        fail('native_dump_failed') unless $closed;
        unlink("$store->{root}/$config") or fail('connection_cleanup_failed');
        fail('source_schema_changed') unless json($class->inventory($db)) eq $schema_raw;
        $zip->newStream(Name=>'schema.json', Zip64=>1) or fail('zip_write_failed');
        $zip->print($schema_raw) or fail('zip_write_failed');
        my $manifest = {format=>$options{runtime}?'koha-export-v2':'koha-export-v1', export_id=>$id, created_at=>now(),
            started_at=>$job->{started_at}, koha_database_version=>$schema->{koha_database_version},
            database=>$schema->{database}, family=>$schema->{family}, reference=>$schema->{reference},
            tables=>[map { $_->{name} } @{$schema->{tables}}],
            consistency=>@{$schema->{nontransactional_tables}} ? 'single_transaction_with_nontransactional_tables' : 'single_transaction_innodb',
            nontransactional_tables=>$schema->{nontransactional_tables}, source_access=>'read_only',
            files=>{'data.sql'=>{bytes=>$bytes, sha256=>$sha->hexdigest},
                'schema.json'=>{bytes=>length($schema_raw), sha256=>Digest::SHA::sha256_hex($schema_raw)}}};
        if (my $capsule=$options{runtime}) {
            require Koha::Plugin::Pro::Koha::Import::ConfigCapsule;
            fail('source_configuration_changed') unless Koha::Plugin::Pro::Koha::Import::ConfigCapsule->unchanged($capsule);
            for my $entry (['source-koha-conf.xml','config_xml'],['source-runtime.json','runtime_json']) {
                my ($name,$key)=@$entry;my $raw=$capsule->{$key};
                fail('configuration_capture_failed') unless defined($raw) && length($raw);
                $zip->newStream(Name=>$name,Zip64=>1) or fail('zip_write_failed');
                $zip->print($raw) or fail('zip_write_failed');
                $manifest->{files}{$name}={bytes=>length($raw),sha256=>Digest::SHA::sha256_hex($raw)};
            }
            $job->{configuration_captured}=JSON::PP::true;
        }
        $zip->newStream(Name=>'manifest.json', Zip64=>1) or fail('zip_write_failed');
        $zip->print(json($manifest)) or fail('zip_write_failed');
        $zip->close or fail('zip_write_failed'); undef $zip;
        close($archive) or fail('zip_write_failed'); undef $archive;
        my $input = $store->open_private($partial, O_RDONLY);
        my $digest = Digest::SHA->new(256)->addfile($input)->hexdigest;
        my $size = -s $input; close $input;
        rename("$store->{root}/$partial", "$store->{root}/$id.zip") or fail('archive_publish_failed');
        @{$job}{qw(state finished_at updated_at archive_bytes archive_sha256 sql_bytes table_count)} =
            ('completed', now(), time, $size, $digest, $bytes, scalar @{$schema->{tables}});
        $store->save($job);
        1;
    };
    my $error = $@;
    unless ($okay) {
        if ($pid) { kill 'TERM', $pid; close($pipe) if $pipe }
        eval { $zip->close } if $zip;
        close($archive) if $archive;
        close($credentials) if $credentials;
        unlink("$store->{root}/$config");
        unlink("$store->{root}/$partial");
        # Never expose SQL, credentials, or native-client diagnostics.
        $job->{state} = 'failed'; $job->{updated_at} = time;
        $job->{error} = $error =~ /\AKoha import: ([a-z_]+)\n\z/ ? $1 : 'export_failed';
        $store->save($job);
    }
    return $job;
}
1;
