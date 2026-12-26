package Koha::Plugin::Pro::Koha::Import::Worker;
use strict;
use warnings;
use Koha::Plugin::Pro::Koha::Import::Store;
sub run {
    my ($class,$root)=@_;
    my $store=Koha::Plugin::Pro::Koha::Import::Store->new($root);
    my $lock=$store->lock('worker.lock') or return;
    my $job=$store->read;
    return unless $job && $job->{state} eq 'queued';
    eval {
        require C4::Context;
        require Koha::Plugin::Pro::Koha::Import::Engine;
        my $db=C4::Context->dbh->clone({AutoCommit=>1, RaiseError=>1, PrintError=>0,
            HandleError=>undef, mysql_auto_reconnect=>0, mysql_enable_utf8mb4=>1});
        my ($database)=$db->selectrow_array('SELECT DATABASE()');
        die "Instance mismatch\n" unless $database eq C4::Context->config('database');
        Koha::Plugin::Pro::Koha::Import::Engine->run($store,$job,$db);
        eval { $db->disconnect };
        1;
    } or do {
        $job->{state}=($job->{phase}//'') eq 'finished' ? 'completed' : 'failed';
        $job->{error}=($job->{phase}//'') eq 'committing' ? 'commit_outcome_unknown' : 'worker_failed'; $job->{updated_at}=time;
        $store->save($job);
    };
}
1;
