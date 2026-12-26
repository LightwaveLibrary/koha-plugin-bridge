package Koha::Plugin::Pro::Koha::Import::Replacement;
use strict;
use warnings;
use JSON::PP;
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::Archive;

# Preserve destination application bootstrap state, not old library records.
my %KEEP=map {$_=>1} qw(plugin_data plugin_methods systempreferences userflags permissions);
sub fail {die "Koha import: $_[0]\n"}
sub qid {Koha::Plugin::Pro::Koha::Import::Engine::qid($_[0])}
sub upgrading_merge {
    my ($class,$previous,$job)=@_;
    return $previous && ($previous->{state}//'') eq 'completed'
        && ($previous->{mode}//'merge') ne 'replace' && ($job->{mode}//'merge') eq 'replace';
}
sub plan {
    my ($class,$engine)=@_;
    my $db=$engine->{db};my $tables=$engine->{destination};
    my %clear=map {$_=>1} grep {!$KEEP{$_}} keys %$tables;
    my ($triggers)=$db->selectrow_array(q{SELECT COUNT(*) FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=DATABASE()});
    fail('replacement_trigger_strategy_required') if $triggers;
    my %counts;
    for my $table (sort keys %clear) {
        ($counts{$table})=$db->selectrow_array('SELECT COUNT(*) FROM '.qid($table));
    }
    # An outside FK, including CASCADE, must never erase unrelated/custom data.
    my $incoming=$db->selectall_arrayref(q{SELECT TABLE_SCHEMA AS child_schema,TABLE_NAME AS child_table,
        REFERENCED_TABLE_NAME AS parent FROM information_schema.KEY_COLUMN_USAGE
        WHERE REFERENCED_TABLE_SCHEMA=DATABASE() AND REFERENCED_TABLE_NAME IS NOT NULL},{Slice=>{}});
    for my $fk (@$incoming) {
        next unless $clear{$fk->{parent}};
        fail('replacement_external_dependency') unless $fk->{child_schema} eq $engine->{destination_database} && $clear{$fk->{child_table}};
    }
    my @edges;
    for my $table (sort keys %clear) {
        next unless $counts{$table};
        my %constraints;
        for my $fk (@{$tables->{$table}{fk}}) {
            next unless ($fk->{parent_schema}//$engine->{destination_database}) eq $engine->{destination_database}
                && $clear{$fk->{parent}} && $counts{$fk->{parent}};
            push @{$constraints{$fk->{constraint_name}}},$fk;
        }
        my %nullable=map {$_->{name}=>($_->{nullable} eq 'YES')} @{$tables->{$table}{columns}};
        for my $name (sort keys %constraints) {
            my $fields=$constraints{$name};
            my ($column)=map {$_->{column_name}} grep {$nullable{$_->{column_name}}} @$fields;
            push @edges,{child=>$table,parent=>$fields->[0]{parent},constraint=>$name,nullable_column=>$column};
        }
    }
    my (%pending,@order,@nullify);
    %pending=%clear;
    while (%pending) {
        my @ready=sort grep {my $name=$_;!grep {$pending{$_->{child}} && $_->{parent} eq $name} @edges} keys %pending;
        if (@ready) {push @order,@ready;delete @pending{@ready};next}
        # Find an actual cycle, then break one nullable FK in that cycle.
        my (%visiting,%done,@stack,@cycle);
        my $visit;
        $visit=sub {
            my ($node)=@_;return 0 if $done{$node};
            $visiting{$node}=scalar(@stack)+1;push @stack,$node;
            for my $edge (grep {$_->{child} eq $node && $pending{$_->{parent}}} @edges) {
                my $parent=$edge->{parent};
                if ($visiting{$parent}) {@cycle=@stack[$visiting{$parent}-1..$#stack];return 1}
                return 1 if $visit->($parent);
            }
            pop @stack;delete $visiting{$node};$done{$node}=1;return 0;
        };
        for my $node (sort keys %pending) {last if $visit->($node)}
        my %cycle=map {$_=>1} @cycle;
        my ($break)=grep {$cycle{$_->{child}} && $cycle{$_->{parent}} && defined($_->{nullable_column})} @edges;
        fail('replacement_required_cycle_strategy') unless $break;
        push @nullify,{table=>$break->{child},column=>$break->{nullable_column},constraint=>$break->{constraint}};
        @edges=grep {!($_->{child} eq $break->{child} && $_->{constraint} eq $break->{constraint})} @edges;
    }
    my $late_sessions=$clear{sessions} && !grep {$_->{child} eq 'sessions' && $_->{parent} ne 'sessions'} @edges;
    return {counts=>\%counts,nullify=>\@nullify,
        early=>[grep {!($late_sessions && $_ eq 'sessions')} @order],
        late=>$late_sessions ? ['sessions'] : [],preserved=>[sort grep {$KEEP{$_}} keys %$tables]};
}
sub backup {
    my ($class,$engine)=@_;
    require Koha::Plugin::Pro::Koha::Import::BackupCapture;
    require Koha::Plugin::Pro::Koha::Import::ConfigCapsule;
    my ($store,$job)=@{$engine}{qw(store job)};
    $job->{phase}='backing_up';$job->{updated_at}=time;$store->save($job);
    my $directory='backup-'.$job->{id};
    my $backup=Koha::Plugin::Pro::Koha::Import::Store->new("$store->{root}/$directory");
    my $connection=$engine->{options}{backup_connection};
    unless ($connection) {
        require C4::Context;
        $connection={user=>C4::Context->config('user'),password=>C4::Context->config('pass'),
            host=>C4::Context->config('hostname')//'localhost',port=>C4::Context->config('port')};
    }
    my $capture={id=>Koha::Plugin::Pro::Koha::Import::Store::id(),state=>'queued'};
    my $capsule=eval {Koha::Plugin::Pro::Koha::Import::ConfigCapsule->capture($engine->{db})};
    Koha::Plugin::Pro::Koha::Import::BackupCapture->capture($backup,$capture,$engine->{db},$connection,
        $capsule?(runtime=>$capsule):());
    fail('replacement_backup_failed') unless $capture->{state} eq 'completed';
    Koha::Plugin::Pro::Koha::Import::Archive->unpack($backup,$capture->{id});
    $job->{backup}={directory=>$directory,id=>$capture->{id},archive_bytes=>$capture->{archive_bytes},
        archive_sha256=>$capture->{archive_sha256},verified=>JSON::PP::true};
    $store->save($job);
    $engine->log_line("RECOVERY BACKUP VERIFIED: $directory/$capture->{id}.zip SHA-256 $capture->{archive_sha256}");
}
sub clear {
    my ($class,$engine,$plan,$late)=@_;
    my $db=$engine->{db};
    unless ($late) {
        for my $edge (@{$plan->{nullify}}) {
            $db->do('UPDATE '.qid($edge->{table}).' SET '.qid($edge->{column}).'=NULL WHERE '.qid($edge->{column}).' IS NOT NULL');
            $engine->log_line("REPLACEMENT: temporarily cleared nullable cycle $edge->{table}.$edge->{column} before deleting old rows");
        }
    }
    for my $table (@{$plan->{$late?'late':'early'}}) {
        $db->do('DELETE FROM '.qid($table));
        my ($remaining)=$db->selectrow_array('SELECT COUNT(*) FROM '.qid($table));
        fail('replacement_clear_verification_failed') if $remaining;
        $engine->log_line("REPLACEMENT: cleared old $table rows (previously $plan->{counts}{$table})");
    }
}
sub verify {
    my ($class,$engine,$plan)=@_;
    for my $table (sort keys %{$plan->{counts}}) {
        my ($actual)=$engine->{db}->selectrow_array('SELECT COUNT(*) FROM '.qid($table));
        my $expected=$engine->{counts}{$table}{inserted}//0;
        if ($actual!=$expected) {
            $engine->{job}{replacement_verification_state}='review';
            $engine->log_line("REPLACEMENT COUNT DISCREPANCY $table: expected $expected imported rows, found $actual; import will continue and the count needs human review.");
            next;
        }
        $engine->{job}{replacement_verification_state}//='verified';
        $engine->log_line("REPLACEMENT VERIFIED $table: rows=$actual; old unmatched rows=0");
    }
}
1;
