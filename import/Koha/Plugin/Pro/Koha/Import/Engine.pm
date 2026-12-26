package Koha::Plugin::Pro::Koha::Import::Engine;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use JSON::PP;
use POSIX ();
use Cwd qw(abs_path);
use Errno qw(EINTR);
use File::Basename qw(dirname);
use File::Spec;
use MIME::Base64 qw(encode_base64 decode_base64);
use Digest::SHA qw(sha256_hex);
use Koha::Plugin::Pro::Koha::Import::Archive;
use Koha::Plugin::Pro::Koha::Import::Transform;
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::SessionOrder;
use Koha::Plugin::Pro::Koha::Import::Replacement;
use Koha::Plugin::Pro::Koha::Import::ContentUpgrade;
use Koha::Plugin::Pro::Koha::Import::Runtime;
use Koha::Plugin::Pro::Koha::Import::PublicStatus;
sub fail { die "Koha import: $_[0]\n" }
sub qid { my ($s)=@_; fail('invalid_identifier') unless $s =~ /\A[a-zA-Z0-9_]+\z/; return "`$s`" }
sub json { Koha::Plugin::Pro::Koha::Import::Store::json(@_) }
sub log_line {
    my ($self, $message) = @_;
    $message =~ s/[\r\n\x00-\x08\x0b\x0c\x0e-\x1f]/ /g;
    print {$self->{log}} "$message\n" or fail('report_write_failed');
}
sub publish_public_status { eval {Koha::Plugin::Pro::Koha::Import::PublicStatus->publish($_[0]{job})} }
sub rebuild_catalog_index {
    my ($self)=@_;
    my $job=$self->{job};my $store=$self->{store};my $id=$self->{id};
    my $engine=eval {require C4::Context; C4::Context->preference('SearchEngine')}//'';
    unless ($engine eq 'Zebra') {
        $job->{catalog_index_state}='unsupported';$job->{catalog_index_updated_at}=time;
        $store->save($job);$self->publish_public_status;
        $self->log_line('CATALOG INDEX NOT REBUILT: destination search engine is not Zebra; import data remains committed and requires its Koha-specific full-index procedure.');
        return;
    }
    my $context=abs_path($INC{'C4/Context.pm'}//'');
    my $root=$context ? dirname(dirname(dirname($context))) : '';
    my $script=File::Spec->catfile($root,'bin','migration_tools','rebuild_zebra.pl');
    unless ($root && -f $script && -r $script) {
        $job->{catalog_index_state}='unavailable';$job->{catalog_index_updated_at}=time;
        $store->save($job);$self->publish_public_status;
        $self->log_line('CATALOG INDEX NOT REBUILT: Koha Zebra rebuild utility was not found; import data remains committed and needs an administrator index rebuild.');
        return;
    }
    my $log=eval {$store->open_private("$id.catalog-index.log",O_WRONLY|O_CREAT|O_EXCL)};
    unless ($log) {
        $job->{catalog_index_state}='failed';$job->{catalog_index_updated_at}=time;
        $store->save($job);$self->publish_public_status;
        $self->log_line('CATALOG INDEX FAILED: private index log could not be created; imported database rows remain committed.');
        return;
    }
    my $pid=fork();
    unless (defined $pid) {
        close $log;
        $job->{catalog_index_state}='failed';$job->{catalog_index_updated_at}=time;
        $store->save($job);$self->publish_public_status;
        $self->log_line('CATALOG INDEX FAILED: the Koha index worker could not be started; the imported database rows remain committed.');
        return;
    }
    if (!$pid) {
        open STDIN,'<','/dev/null' or POSIX::_exit(126);
        open STDOUT,'>&',$log or POSIX::_exit(126);
        open STDERR,'>&',\*STDOUT or POSIX::_exit(126);
        opendir my $fds,'/proc/self/fd' or POSIX::_exit(126);
        my @fds=grep { /\A\d+\z/ && $_>2 } readdir($fds);closedir $fds;
        POSIX::close($_) for @fds;
        exec {$^X} $^X,$script,'-b','-a','-v','-r';
        POSIX::_exit(127);
    }
    close $log;
    $job->{phase}='rebuilding_catalog_index';$job->{catalog_index_state}='running';
    $job->{catalog_index_updated_at}=time;$job->{updated_at}=time;
    $store->save($job);$self->publish_public_status;
    my $waited;
    while (1) {
        $waited=waitpid($pid,POSIX::WNOHANG());
        last if $waited==$pid;
        if ($waited<0) { next if $! == EINTR; $waited=-1;last }
        sleep 2;
        $job->{catalog_index_updated_at}=time;$job->{updated_at}=time;
        $store->save($job);$self->publish_public_status;
    }
    my $okay=$waited==$pid && $?==0;
    $job->{catalog_index_state}=$okay?'completed':'failed';
    $job->{catalog_index_updated_at}=time;$job->{updated_at}=time;
    $store->save($job);$self->publish_public_status;
    if ($okay) {
        $self->log_line('CATALOG INDEX REBUILT: full Zebra indexing completed for bibliographic and authority records.');
    } else {
        $self->log_line('CATALOG INDEX FAILED: full Zebra indexing did not complete successfully; imported database rows remain committed. See the private catalog-index log and Koha system logs.');
    }
    $job->{phase}='importing';$job->{updated_at}=time;
    $store->save($job);$self->publish_public_status;
}
sub destination {
    my ($self) = @_;
    my $db = $self->{db};
    my ($version) = $db->selectrow_array(q{SELECT value FROM systempreferences WHERE variable='Version'});
    fail('unknown_destination_release') unless ($version//'') =~ /\A(\d+)\.(\d{2})(?:[.\d]|\z)/;
    my $family = "$1.$2";
    my $definition = Koha::Plugin::Pro::Koha::Import::SchemaFamilies->definitions->{families}{$family};
    fail('destination_reference_unavailable') unless $definition;
    my %official = map { $_=>1 } @{$definition->{tables}};
    my $tables = $db->selectall_arrayref(q{SELECT TABLE_NAME AS name, ENGINE AS engine FROM information_schema.TABLES
        WHERE TABLE_SCHEMA=DATABASE() AND TABLE_TYPE='BASE TABLE'}, {Slice=>{}});
    my %result;
    my ($has_generation)=$db->selectrow_array(q{SELECT COUNT(*) FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA='information_schema' AND TABLE_NAME='COLUMNS' AND COLUMN_NAME='GENERATION_EXPRESSION'});
    my $generation=$has_generation ? 'GENERATION_EXPRESSION' : "''";
    my ($database) = $db->selectrow_array('SELECT DATABASE()');
    $self->{destination_database}=$database;
    for my $t (@$tables) {
        my $name = $t->{name}; next unless $official{$name} && ($self->{replacement_mode} || $self->{source}{$name});
        if (($t->{engine}//'') ne 'InnoDB') {
            fail('replacement_requires_transactional_destination') if $self->{replacement_mode};
            $self->log_line("TABLE $name SKIPPED: nontransactional destination engine"); next;
        }
        my $columns = $db->selectall_arrayref(qq{SELECT COLUMN_NAME AS name, COLUMN_TYPE AS type, DATA_TYPE AS data_type,
            IS_NULLABLE AS nullable, COLUMN_DEFAULT AS default_value, EXTRA AS extra,
            CHARACTER_MAXIMUM_LENGTH AS max_length, CHARACTER_SET_NAME AS character_set,
            NUMERIC_PRECISION AS numeric_precision, NUMERIC_SCALE AS numeric_scale,
            $generation AS generation_expression
            FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME=? ORDER BY ORDINAL_POSITION}, {Slice=>{}}, $name);
        my $primary = $db->selectcol_arrayref(q{SELECT COLUMN_NAME FROM information_schema.KEY_COLUMN_USAGE
            WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME=? AND CONSTRAINT_NAME='PRIMARY' ORDER BY ORDINAL_POSITION}, undef, $name);
        my $fk = $db->selectall_arrayref(q{SELECT CONSTRAINT_NAME AS constraint_name, COLUMN_NAME AS column_name, REFERENCED_TABLE_NAME AS parent,
            REFERENCED_TABLE_SCHEMA AS parent_schema FROM information_schema.KEY_COLUMN_USAGE
            WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME=? AND REFERENCED_TABLE_NAME IS NOT NULL}, {Slice=>{}}, $name);
        $result{$name} = {columns=>$columns, primary=>$primary, fk=>$fk};
        for my $f (@$fk) {
            if ($f->{parent_schema} ne $database || !$self->{source}{$f->{parent}}) {
                $self->log_line("DEPENDENCY $name.$f->{column_name}: external or outside export; existing destination parent required");
            }
        }
    }
    $self->{destination_version}=$version;
    $self->log_line("Destination Koha $version; official reference $definition->{reference}{url} SHA-256 $definition->{reference}{sha256}");
    return \%result;
}
sub order {
    my ($self,$tables) = @_;
    $tables ||= $self->{destination};
    my %pending = map { $_=>1 } keys %$tables;
    my @order;
    while (%pending) {
        my @ready = sort {
            Koha::Plugin::Pro::Koha::Import::SessionOrder->priority($a) <=> Koha::Plugin::Pro::Koha::Import::SessionOrder->priority($b)
                || $a cmp $b
        } grep {
            my $name=$_;
            !grep { $_->{parent} ne $name && $pending{$_->{parent}}
                && (!defined($_->{parent_schema}) || !defined($self->{destination_database}) || $_->{parent_schema} eq $self->{destination_database}) } @{$tables->{$name}{fk}}
        } keys %pending;
        unless (@ready) {
            @ready=sort keys %pending;
            $self->log_line('DEPENDENCY CYCLE: '.join(', ',@ready).'; nullable links inserted temporarily empty, then restored; other unresolved rows retried after parents');
        }
        # Recompute readiness after each parent, keeping sessions last whenever
        # constraints permit, even when they were ready alongside an earlier parent.
        my $next=$ready[0];
        push @order,$next; delete $pending{$next};
    }
    return \@order;
}
sub partition {
    my ($self) = @_;
    my ($store,$id) = @{$self}{qw(store id)};
    my $fh = $store->open_private("$id.data.sql", O_RDONLY);
    my ($current, $out);
    my %created;
    Koha::Plugin::Pro::Koha::Import::SQL->rows($fh, $self->{source}, sub {
        my ($table,$columns,$row,$line,$sequence) = @_;
        if (!defined($current) || $current ne $table) {
            close($out) or fail('partition_write_failed') if $out;
            $out = $store->open_private("$id.$table.rows", O_WRONLY|O_CREAT|($created{$table}++ ? O_APPEND : O_EXCL));
            $current=$table;
        }
        my $record={table=>$table, columns=>$columns, values=>[map { !defined($_) ? undef : ref($_) ? $_ : encode_base64($_,'') } @$row],
            line=>$line, row=>$sequence};
        print {$out} json($record)."\n" or fail('partition_write_failed');
        $self->{counts}{$table}{received}++;
    });
    close($out) or fail('partition_write_failed') if $out;
}
sub mapping {
    my ($self,$table) = @_;
    return $self->{maps}{$table} if $self->{maps}{$table};
    my %source=map { $_->{name}=>1 } @{$self->{source}{$table}{columns}};
    my (%mapping,%used);
    for my $c (@{$self->{destination}{$table}{columns}}) {
        next if ($c->{generation_expression}//'') ne '' || ($c->{extra}//'') =~ /(?:VIRTUAL|STORED) GENERATED/i;
        my $name=$c->{name};
        if ($source{$name}) { $mapping{$name}=$name; $used{$name}=1; next }
        (my $normalized=lc($name)) =~ s/_//g;
        my @candidates=grep { my $s=lc($_); $s =~ s/_//g; $s eq $normalized && !$used{$_} } keys %source;
        if (@candidates==1) {
            $mapping{$name}=$candidates[0]; $used{$candidates[0]}=1;
            $self->log_line("COLUMN $table.$name: inferred rename from $candidates[0]");
        } else {
            $self->log_line("COLUMN $table.$name: absent at source; destination default or inferred value used");
        }
    }
    for my $name (sort keys %source) {
        $self->log_line("COLUMN $table.$name: no writable destination column; source value omitted") unless $used{$name};
    }
    return $self->{maps}{$table}=\%mapping;
}
sub prepare_row {
    my ($self,$record) = @_;
    my $table=$record->{table};
    my $spec=$self->{destination}{$table};
    my $mapping=$self->mapping($table);
    my %source;
    @source{@{$record->{columns}}} = map { !defined($_) ? undef : ref($_) ? $_ : decode_base64($_) } @{$record->{values}};
    my (%values,%types);
    my %foreign=map { $_->{column_name}=>1 } @{$spec->{fk}};
    for my $c (@{$spec->{columns}}) {
        my $name=$c->{name};
        next if ($c->{generation_expression}//'') ne '' || ($c->{extra}//'') =~ /(?:VIRTUAL|STORED) GENERATED/i;
        my $src=$mapping->{$name};
        my $present=defined($src) && exists($source{$src}) && !ref($source{$src});
        my $raw=$present ? $source{$src} : undef;
        $raw=$self->{runtime}->field($table,$name,$raw,$record,$c) if $self->{runtime};
        if (!defined($raw) && $c->{nullable} ne 'YES') {
            next if defined($c->{default_value}) || ($c->{extra}//'') =~ /auto_increment/i;
            if ($foreign{$name}) { return (undef,"required foreign key $name missing") }
        }
        my $note=sub { $self->log_line("ADAPTED $table line $record->{line} row $record->{row} column $name: $_[0]") };
        $values{$name}=Koha::Plugin::Pro::Koha::Import::Transform->value($raw,$c,$note);
        $types{$name}=Koha::Plugin::Pro::Koha::Import::Transform::binary($c) ? -3 : undef;
    }
    if ($self->{runtime}) {my $reason=$self->{runtime}->row($table,\%values,$record);return (undef,$reason) if $reason}
    # Database revision and active plugin installation state belong to destination.
    if ($table eq 'systempreferences' && lc($values{variable}//'') =~ /\A(?:version|searchengine)\z/) {
        return (undef,'destination Koha Version or SearchEngine preserved');
    }
    return ({values=>\%values,types=>\%types},undef);
}
sub execute_bound {
    my ($self,$sql,$names,$values,$types) = @_;
    my $sth=$self->{db}->prepare($sql);
    for my $i (0..$#$names) {
        my $name=$names->[$i];
        if (defined $types->{$name}) { $sth->bind_param($i+1,$values->{$name},$types->{$name}) }
        else { $sth->bind_param($i+1,$values->{$name}) }
    }
    $sth->execute;
    return $sth;
}
sub apply {
    my ($self,$record,$mode) = @_;
    my $table=$record->{table};
    my ($row,$skip)=$self->prepare_row($record);
    return ('skipped',$skip) unless $row;
    my ($values,$types)=@{$row}{qw(values types)};
    my @names=sort keys %$values;
    my @primary=@{$self->{destination}{$table}{primary}};
    my $has_pk=@primary && !grep { !defined($values->{$_}) } @primary;
    my $where=join(' AND ',map { qid($_).' <=> ?' } @primary);
    my $exists=0;
    if ($has_pk) {
        my $sth=$self->execute_bound('SELECT 1 FROM '.qid($table).' WHERE '.$where.' LIMIT 1',\@primary,$values,$types);
        $exists=$sth->fetchrow_array ? 1 : 0; $sth->finish;
    }
    return ('session_deferred',undef) if $exists && !$self->{applying_session_data}
        && Koha::Plugin::Pro::Koha::Import::SessionOrder->update_last($table);
    my $db=$self->{db};
    $db->do('SAVEPOINT bridge_import_row');
    $self->{row_savepoint}=1;
    my $action=$exists ? 'updated' : 'inserted';
    my $okay=eval {
        if ($exists) {
            my %primary=map { $_=>1 } @primary;
            my @update=grep { !$primary{$_} } @names;
            if (@update) {
                my @bind=(@update,@primary);
                $self->execute_bound('UPDATE '.qid($table).' SET '.join(',',map { qid($_).'=?' } @update).' WHERE '.$where,\@bind,$values,$types);
            }
        } else {
            $self->execute_bound('INSERT INTO '.qid($table).' ('.join(',',map {qid($_)} @names).') VALUES ('.join(',',map {'?'} @names).')',\@names,$values,$types);
        }
        1;
    };
    my ($errno,$state)=($db->err//0,$db->state//'');
    unless ($okay) {
        # A deadlock can roll back the whole transaction: never continue afterward.
        fail('destination_transaction_lost') if $errno==1213 || $errno==2006 || $errno==2013 || $state =~ /^08/;
        $db->do('ROLLBACK TO SAVEPOINT bridge_import_row');
        $db->do('RELEASE SAVEPOINT bridge_import_row');
        $self->{row_savepoint}=0;
        if ($errno==1452 && $has_pk && !$mode) {
            my %nullable=map { $_->{name}=>($_->{nullable} eq 'YES') } @{$self->{destination}{$table}{columns}};
            my %pk=map {$_=>1} @primary;
            my @links=grep { $nullable{$_} && !$pk{$_} && defined($values->{$_}) } map { $_->{column_name} } @{$self->{destination}{$table}{fk}};
            if (@links) {
                $values->{$_}=undef for @links;
                $db->do('SAVEPOINT bridge_import_row');
                my $inserted=eval {
                    if ($exists) {
                        my @update=grep {!$pk{$_}} @names;
                        my @bind=(@update,@primary);
                        $self->execute_bound('UPDATE '.qid($table).' SET '.join(',',map {qid($_).'=?'} @update).' WHERE '.$where,\@bind,$values,$types) if @update;
                    } else {
                        $self->execute_bound('INSERT INTO '.qid($table).' ('.join(',',map {qid($_)} @names).') VALUES ('.join(',',map {'?'} @names).')',\@names,$values,$types);
                    }
                    1;
                };
                my $fallback_errno=$db->err//0;
                fail('destination_transaction_lost') if $fallback_errno==1213 || $fallback_errno==2006 || $fallback_errno==2013;
                if ($inserted) {
                    $db->do('RELEASE SAVEPOINT bridge_import_row');
                    $self->{row_savepoint}=0;
                    print {$self->{backfills}} json($record)."\n" or fail('report_write_failed');
                    $self->log_line("DEFERRED LINKS $table line $record->{line} row $record->{row}: ".join(',',@links));
                    return ($action,undef);
                }
                $db->do('ROLLBACK TO SAVEPOINT bridge_import_row');
                $db->do('RELEASE SAVEPOINT bridge_import_row');
                $self->{row_savepoint}=0;
            }
        }
        # Keep trying until the last dependency pass. At that point, an absent
        # parent or conflicting unique value is a row-level exception to log
        # and skip, never a reason to abort unrelated imported rows.
        if ($self->{final_dependency_pass} && ($errno==1452 || $errno==1062)) {
            return ('skipped',$errno==1452
                ? 'required foreign-key parent is missing after dependency retries (error 1452)'
                : 'unique-key conflict remains after dependency retries (error 1062)');
        }
        # A postponed account/category/branch overwrite may release a unique
        # value needed by another incoming record. Retry those collisions too.
        return ($errno==1452 || $errno==1062 ? 'deferred' : 'skipped',"destination rejected row (error $errno, SQLSTATE $state)");
    }
    $db->do('RELEASE SAVEPOINT bridge_import_row');
    $self->{row_savepoint}=0;
    return ($action,undef);
}
sub restore_links {
    my ($self,$record)=@_;
    my $table=$record->{table};
    my $spec=$self->{destination}{$table};
    my ($row)=$self->prepare_row($record);
    fail('backfill_record_changed') unless $row;
    my ($values,$types)=@{$row}{qw(values types)};
    my @primary=@{$spec->{primary}};
    my %primary=map {$_=>1} @primary;
    my %nullable=map {$_->{name}=>($_->{nullable} eq 'YES')} @{$spec->{columns}};
    my %groups;
    for my $fk (@{$spec->{fk}}) {
        my $name=$fk->{column_name};
        push @{$groups{$fk->{constraint_name}}},$name if $nullable{$name} && !$primary{$name};
    }
    my $unresolved=0;
    for my $constraint (sort keys %groups) {
        my @names=@{$groups{$constraint}};
        my @bind=(@names,@primary);
        my $where=join(' AND ',map {qid($_).' <=> ?'} @primary);
        my $db=$self->{db};
        $db->do('SAVEPOINT bridge_import_link');
        my $okay=eval {$self->execute_bound('UPDATE '.qid($table).' SET '.join(',',map {qid($_).'=?'} @names).' WHERE '.$where,\@bind,$values,$types);1};
        my $errno=$db->err//0;
        fail('destination_transaction_lost') if $errno==1213 || $errno==2006 || $errno==2013 || ($db->state//'') =~ /^08/;
        unless ($okay) {
            $db->do('ROLLBACK TO SAVEPOINT bridge_import_link');
            $unresolved=1;
            $self->log_line("REVIEW $table line $record->{line} row $record->{row}: relationship $constraint left empty (destination error $errno)");
        } else {
            $self->log_line("RESTORED LINKS $table line $record->{line} row $record->{row}: $constraint");
        }
        $db->do('RELEASE SAVEPOINT bridge_import_link');
    }
    $self->{counts}{$table}{unresolved_links}++ if $unresolved;
}
sub process {
    my ($self,$record,$retry) = @_;
    my $table=$record->{table};
    my ($result,$reason);
    my $okay=eval { ($result,$reason)=$self->apply($record,$retry); 1 };
    unless ($okay) {
        my ($errno,$state)=($self->{db}->err//0,$self->{db}->state//'');
        fail('destination_transaction_lost') if $errno==1213 || $errno==2006 || $errno==2013 || $state =~ /^08/;
        my $error=$@;
        fail('report_write_failed') if $error =~ /Koha import: (?:report_write_failed|deferred_write_failed|session_queue_write_failed)/;
        if ($self->{row_savepoint}) {
            $self->{db}->do('ROLLBACK TO SAVEPOINT bridge_import_row');
            $self->{db}->do('RELEASE SAVEPOINT bridge_import_row');
            $self->{row_savepoint}=0;
        }
        $result='skipped';
        $reason=$errno ? "row error recorded (database error $errno, SQLSTATE $state)" : 'row could not be transformed or loaded; error recorded';
    }
    if ($result eq 'session_deferred') {
        print {$self->{session_updates}} json($record)."\n" or fail('session_queue_write_failed');
        $self->{session_update_count}++;
    } elsif ($result eq 'deferred') {
        print {$self->{deferred_out}} json({%$record,deferred_reason=>$reason})."\n" or fail('deferred_write_failed');
        $self->{deferred_count}++;
    } else {
        $self->{counts}{$table}{$result}++;
        $self->{progress}++;
        $self->log_line("SKIPPED $table line $record->{line} row $record->{row}: $reason") if $reason;
    }
    if (time-($self->{last_status}//0)>=2) {
        $self->{job}{processed_rows}=$self->{progress}; $self->{job}{current_table}=$table; $self->{job}{updated_at}=time;
        $self->{store}->save($self->{job}); $self->publish_public_status; $self->{last_status}=time;
    }
}
sub table_transaction {
    my ($self,$table,$callback)=@_;
    my $db=$self->{db};my $store=$self->{store};my $id=$self->{id};
    my $received=$self->{counts}{$table}{received}//0;
    my $before_progress=$self->{progress};
    my %before=%{$self->{counts}{$table}//{}};
    my %offsets;
    for my $key (qw(deferred_out session_updates backfills)) {
        my $fh=$self->{$key};$offsets{$key}=tell($fh) if $fh;
    }
    $db->begin_work;$self->{transaction_active}=1;
    my $okay=eval {$callback->();1};
    my $failure=$@;
    if ($okay) {
        $self->{job}{phase}='committing';$self->{job}{updated_at}=time;$store->save($self->{job});
        my $committed=eval {$db->commit;1};
        unless ($committed) {
            $self->{transaction_active}=0;
            fail('commit_outcome_unknown');
        }
        $self->{transaction_active}=0;
        $self->{job}{phase}=$self->{applying_session_data} ? 'applying_session_data' : 'importing';
        $self->{job}{updated_at}=time;$store->save($self->{job});
        $self->{any_committed}=1;
        $self->log_line("TABLE COMMITTED $table: rows=".($self->{counts}{$table}{inserted}//0));
        return 1;
    }
    my ($errno,$state)=($db->err//0,$db->state//'');
    fail('destination_transaction_lost') if $errno==1213 || $errno==2006 || $errno==2013 || $state =~ /^08/;
    eval {$db->rollback};$self->{transaction_active}=0;
    for my $key (keys %offsets) {
        my $fh=$self->{$key};next unless $fh;
        truncate($fh,$offsets{$key});seek($fh,$offsets{$key},0);
    }
    $self->{counts}{$table}={%before,received=>$received,inserted=>0,updated=>0,skipped=>$received,unresolved_links=>0};
    $self->{progress}=$before_progress+$received;
    my $detail=$errno ? "database_error=$errno SQLSTATE=$state" : 'unexpected row stream or table error';
    $self->log_line("TABLE ROLLED BACK $table: $detail; rows=$received skipped; subsequent tables will continue");
    return 0;
}
sub retry_dependencies {
    my ($self,$final)=@_;
    my ($store,$id)=@{$self}{qw(store id)};
    my $pass=0;
    while ($self->{deferred_count}) {
        my $before=$self->{deferred_count}; $self->{deferred_count}=0;
        my $input=$store->open_private("$id.deferred",O_RDONLY);
        $self->{deferred_out}=$store->open_private("$id.deferred.next",O_WRONLY|O_CREAT|O_TRUNC);
        $self->{final_dependency_pass}=$final ? 1 : 0;
        records($input,sub { $self->process($_[0],1) });
        delete $self->{final_dependency_pass};
        close($self->{deferred_out}) or fail('deferred_write_failed');
        rename("$store->{root}/$id.deferred.next","$store->{root}/$id.deferred") or fail('deferred_write_failed');
        $self->log_line('Dependency retry '.++$pass.': unresolved rows '.$self->{deferred_count});
        last if $self->{deferred_count}==$before;
    }
    if ($final && $self->{deferred_count}) {
        my $input=$store->open_private("$id.deferred",O_RDONLY);
        records($input,sub {
            my ($r)=@_; $self->{counts}{$r->{table}}{skipped}++;
            $self->{progress}++;
            $self->log_line("SKIPPED $r->{table} line $r->{line} row $r->{row}: unresolved foreign key or unique-key dependency; ".($r->{deferred_reason}//'required cycle or missing parent'));
        });
    }
}
sub records {
    my ($fh,$callback)=@_;
    while (defined(my $line=<$fh>)) {
        my $record=JSON::PP->new->utf8->decode($line);
        $callback->($record);
    }
    close $fh;
}
sub refresh_preference_cache {
    my ($self)=@_;my $count=0;
    my $okay=eval {
        require Koha::Caches;
        my $cache=Koha::Caches->get_instance('syspref');
        my $path="$self->{id}.systempreferences.rows";
        if (-e "$self->{store}{root}/$path") {
            my $fh=$self->{store}->open_private($path,O_RDONLY);
            records($fh,sub {
                my ($record)=@_;my %row;@row{@{$record->{columns}}}=@{$record->{values}};
                return unless defined($row{variable}) && !ref($row{variable});
                my $name=decode_base64($row{variable});
                $cache->clear_from_cache('syspref_'.lc($name));++$count;
            });
        }
        1;
    };
    $self->log_line($okay ? "CACHE: invalidated $count imported preference keys in this instance's preference cache"
        : 'REVIEW: automatic preference-cache invalidation was unavailable; restart destination Plack if settings remain stale.');
}
sub run {
    my ($class,$store,$job,$db,%options) = @_;
    my $id=$job->{id};
    my $self=bless {store=>$store,id=>$id,job=>$job,db=>$db,counts=>{},progress=>0,options=>\%options,
        replacement_mode=>($job->{mode}//'merge') eq 'replace'},$class;
    local $SIG{TERM}=sub { fail('import_interrupted') };
    local $SIG{INT}=$SIG{TERM};
    my $log=$store->open_private("$id.report.txt", O_WRONLY|O_CREAT|O_EXCL);
    $log->autoflush(1); $self->{log}=$log;
    my ($transaction,$committing,$committed);
    my $okay=eval {
        $job->{state}='running'; $job->{phase}='validating'; $job->{updated_at}=time; $store->save($job);
        $self->publish_public_status;
        $self->log_line('Koha Bridge import report');
        $self->log_line('Each destination table commits independently after its rows are processed. A later failure does not undo earlier committed tables. Record values and credentials are omitted.');
        my ($manifest,$schema,$source)=Koha::Plugin::Pro::Koha::Import::Archive->unpack($store,$id);
        # Identify the export independently of ZIP compression or filename.
        my $seal="export-$manifest->{export_id}.receipt";
        my $retry=0;
        if (-e "$store->{root}/$seal" || -l "$store->{root}/$seal") {
            my $fh=$store->open_private($seal,O_RDONLY);
            read($fh,my $previous_id,33); close $fh;
            fail('invalid_import_receipt') unless $previous_id =~ /\A[0-9a-f]{32}\z/;
            my $previous=$store->read_status("$previous_id.status.json");
            $retry=($previous && $previous->{state} eq 'failed' && ($previous->{error}//'') ne 'commit_outcome_unknown'
                && ($previous->{phase}//'') ne 'committing') || Koha::Plugin::Pro::Koha::Import::Replacement->upgrading_merge($previous,$job);
            fail('export_already_submitted') unless $retry;
        }
        my $seal_fh=$store->open_private($seal,O_WRONLY|O_CREAT|($retry ? O_TRUNC : O_EXCL));
        print {$seal_fh} $id or fail('receipt_write_failed'); close($seal_fh) or fail('receipt_write_failed');
        $self->{source}=$source;
        $self->{runtime}=Koha::Plugin::Pro::Koha::Import::Runtime->new($self) if $self->{replacement_mode};
        $self->log_line("Source Koha $manifest->{koha_database_version}; export $manifest->{export_id}");
        $self->log_line("Source official reference $schema->{reference}{url} SHA-256 $schema->{reference}{sha256}");
        $self->log_line('REVIEW: source nontransactional tables were captured as live reads without additional table locks; concurrent changes may not share one snapshot: '.join(', ',@{$manifest->{nontransactional_tables}}))
            if $manifest->{consistency} eq 'single_transaction_with_nontransactional_tables';
        $self->log_line($self->{replacement_mode}
            ? 'Policy: replace the existing official library dataset transactionally; preserve destination definitions, application bootstrap state and new-version preferences. A verified recovery backup is required before deletion.'
            : 'Legacy merge policy: source wins exact primary-key matches; unrelated destination records are retained; other unique collisions are skipped.');
        $self->{destination}=$self->destination;
        $self->partition;
        Koha::Plugin::Pro::Koha::Import::ContentUpgrade->run($self) if $self->{replacement_mode};
        for my $table (sort keys %$source) {
            if ($table eq 'plugin_data' || $table eq 'plugin_methods' || !$self->{destination}{$table}) {
                $self->log_line("TABLE $table SKIPPED: ".($table =~ /^plugin_/ ? 'destination plugin registration is preserved' : 'no supported official destination table'));
                $self->{counts}{$table}{skipped}=$self->{counts}{$table}{received}//0;
                delete $self->{destination}{$table};
            }
        }
        my $replacement_plan;
        if ($self->{replacement_mode}) {
            $replacement_plan=Koha::Plugin::Pro::Koha::Import::Replacement->plan($self);
            Koha::Plugin::Pro::Koha::Import::Replacement->backup($self);
            $self->log_line('PRESERVED APPLICATION TABLES: '.join(', ',@{$replacement_plan->{preserved}}));
        }
        # Strict destination validation, normal FK checks and UTC timestamps.
        $db->do(q{SET SESSION sql_mode='STRICT_ALL_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,NO_AUTO_VALUE_ON_ZERO,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION'});
        $db->do(q{SET SESSION time_zone='+00:00'});
        $db->do(q{SET SESSION foreign_key_checks=1});
        $db->do(q{SET SESSION unique_checks=1});
        $db->begin_work; $transaction=1;
        Koha::Plugin::Pro::Koha::Import::Replacement->clear($self,$replacement_plan,0) if $self->{replacement_mode};
        $committing=1;$job->{phase}='committing';$store->save($job);
        my $clear_commit=eval {$db->commit;1};
        fail('commit_outcome_unknown') unless $clear_commit;
        $transaction=0;$committing=0;
        $self->{any_committed}=1;
        $self->log_line('REPLACEMENT CLEAR COMMITTED: verified recovery backup is available; loading and committing destination tables independently.');
        $job->{phase}='importing'; $job->{updated_at}=time; $store->save($job);
        $self->{backfills}=$store->open_private("$id.backfills", O_WRONLY|O_CREAT|O_EXCL);
        $self->{session_updates}=$store->open_private("$id.session-updates",O_WRONLY|O_CREAT|O_EXCL);
        $self->{deferred_out}=$store->open_private("$id.deferred", O_WRONLY|O_CREAT|O_EXCL);
        $self->{deferred_count}=0;
        my ($library,$session)=Koha::Plugin::Pro::Koha::Import::SessionOrder->split($self->{destination},$self->{destination_database});
        $self->log_line('LOAD ORDER: library records first; existing borrower, branch and category overwrites and authentication, permission, preference and session tables are postponed to the final phase. New keys load earlier where needed for foreign keys. Changes remain uncommitted until the end.');
        $self->log_line('FINAL-PHASE TABLES (including required FK dependents): '.join(', ',@{$self->order($session)}));
        for my $table (@{$self->order($library)}) {
            next unless $self->{counts}{$table}{received};
            $self->table_transaction($table,sub {
                my $fh=$store->open_private("$id.$table.rows",O_RDONLY);
                records($fh,sub { $self->process($_[0],0) });
            });
        }
        close($self->{deferred_out}) or fail('deferred_write_failed');
        $db->begin_work;$transaction=1;
        $self->retry_dependencies(0);
        $db->commit;$transaction=0;
        close($self->{session_updates}) or fail('session_queue_write_failed');
        $self->{session_updates}=undef;
        $job->{phase}='applying_session_data'; $job->{updated_at}=time; $store->save($job);
        $self->log_line('FINAL SESSION PHASE: applying postponed account/configuration overwrites, then authentication and session tables; foreign-key retries and link restoration may follow before commit.');
        $self->{applying_session_data}=1;
        Koha::Plugin::Pro::Koha::Import::Replacement->clear($self,$replacement_plan,1) if $self->{replacement_mode};
        $self->{deferred_out}=$store->open_private("$id.deferred",O_WRONLY|O_APPEND);
        my $updates=$store->open_private("$id.session-updates",O_RDONLY);
        my %update_files;
        while (defined(my $line=<$updates>)) {
            my $record=eval {JSON::PP->new->utf8->decode($line)};
            unless (ref($record) eq 'HASH' && ($record->{table}//'') =~ /\A[a-zA-Z0-9_]+\z/) {
                $self->log_line('SKIPPED malformed postponed account row: row data unavailable');next;
            }
            my $table=$record->{table};
            my $fh=$update_files{$table};
            unless ($fh) {$fh=$update_files{$table}=$store->open_private("$id.updates.$table",O_WRONLY|O_CREAT|O_TRUNC)}
            print {$fh} $line or fail('session_queue_write_failed');
        }
        close($updates);
        close($_) or fail('session_queue_write_failed') for values %update_files;
        my %queued_tables=map {$_=>$self->{destination}{$_}} grep {$self->{destination}{$_}} keys %update_files;
        for my $table (@{$self->order(\%queued_tables)}) {
            $self->table_transaction($table,sub {
                my $fh=$store->open_private("$id.updates.$table",O_RDONLY);
                records($fh,sub {$self->process($_[0],0)});
            });
        }
        for my $table (sort grep {!$self->{destination}{$_}} keys %update_files) {
            $self->log_line("SKIPPED postponed table $table: destination table is unavailable");
        }
        for my $table (@{$self->order($session)}) {
            next unless $self->{counts}{$table}{received};
            $self->table_transaction($table,sub {
                my $fh=$store->open_private("$id.$table.rows",O_RDONLY);
                records($fh,sub {$self->process($_[0],0)});
            });
        }
        close($self->{deferred_out}) or fail('deferred_write_failed');
        $db->begin_work;$transaction=1;
        $self->retry_dependencies(1);
        $db->commit;$transaction=0;
        close($self->{backfills}) or fail('backfill_write_failed');
        my $backfills=$store->open_private("$id.backfills",O_RDONLY);
        $db->begin_work;$transaction=1;
        records($backfills,sub { $self->restore_links($_[0]) });
        $db->commit;$transaction=0;
        $job->{phase}='applying_template_images';$job->{updated_at}=time;$store->save($job);$self->publish_public_status;
        $self->{runtime}->import_template_images if $self->{runtime};
        $self->refresh_preference_cache;
        Koha::Plugin::Pro::Koha::Import::Replacement->verify($self,$replacement_plan) if $self->{replacement_mode};
        $self->{runtime}->verify_configuration if $self->{runtime};
        $self->rebuild_catalog_index;
        my ($revision)=$db->selectrow_array(q{SELECT value FROM systempreferences WHERE variable='Version'});
        fail('destination_version_changed') unless $revision eq $self->{destination_version};
        $self->log_line('SUMMARY');
        for my $table (sort keys %{$self->{counts}}) {
            my $c=$self->{counts}{$table};
            $self->log_line("$table: ".join(', ',map { $_.'='.($c->{$_}//0) } qw(received inserted updated skipped unresolved_links)));
        }
        $self->log_line('REVIEW: imported database rows do not include general uploaded filesystem files; source ZIP data remains available for omitted fields and rows.');
        $job->{phase}='committing'; $job->{updated_at}=time; $store->save($job);
        $committed=1;
        $self->{runtime}->configuration_proposal if $self->{runtime};
        $self->log_line('COMMITTED: all successful rows are now imported. Skips and adaptations above need review. Destination schema and Koha Version were preserved.');
        $self->log_line('NEXT STEP: save this report, sign out of destination Koha, close all browser windows, reopen Koha, and log in again so your session uses the imported data and permissions. If settings or pages still appear stale after logging back in, ask your server administrator to check whether the destination Plack or Apache service needs restarting.');
        $job->{state}='completed'; $job->{phase}='finished'; $job->{counts}=$self->{counts};
        $job->{processed_rows}=$self->{progress}; $job->{updated_at}=time; $store->save($job);
        $self->publish_public_status;
        $self->{runtime}->publish_configuration if $self->{runtime};
        1;
    };
    my $error=$@;
    unless ($okay) {
        eval { $db->rollback } if $transaction && !$committing;
        eval { $db->rollback } if $self->{transaction_active};
        my $reason=$error =~ /\AKoha import: ([a-z_]+)\n\z/ ? $1 : 'import_failed';
        my ($errno,$state)=($db->err//0,$db->state//'');
        my $phase=$job->{phase}//'unknown';
        eval {
            if ($errno) { $self->log_line("FAILURE DETAIL: phase=$phase database_error=$errno SQLSTATE=$state; record values and SQL text omitted") }
            else {
                my $location=$error =~ / at ([^\n]+ line \d+\.?)/ ? $1 : 'location unavailable';
                $location =~ s{.*/}{module/};
                $self->log_line("FAILURE DETAIL: phase=$phase error_class=unexpected_worker_exception location=$location; exception text omitted")
            }
        };
        my $partial=$self->{any_committed} && !$committed;
        eval { $self->log_line($committed ? 'COMMITTED: all table transactions and final verification completed.' : $partial ? 'PARTIAL: failure occurred after one or more table commits. Previously committed tables remain. Download the recovery backup, then run the import again. It starts from scratch, so you only need to restore the backup if you want the old data back or cannot log in. If the ZIP is refused, make a new export.' : $committing ? 'REVIEW: commit acknowledgement was lost. Do not repeat this archive until its destination outcome has been checked.' : "FAILED: $reason. The active transaction was rolled back.") };
        $job->{state}=$committed ? 'completed' : 'failed'; $job->{error}=$committed ? 'report_finalization_failed' : $committing ? 'commit_outcome_unknown' : $reason;
        $job->{updated_at}=time; $store->save($job);
        $self->publish_public_status;
    }
    close $log;
    return $job;
}
1;
