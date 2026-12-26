package Koha::Plugin::Pro::Koha::Export::Worker;
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use POSIX qw(setsid _exit);
use Koha::Plugin::Pro::Koha::Export::Store;
use Koha::Plugin::Pro::Koha::Export::Environment;

sub launch {
    my ($class, $root) = @_;
    my $conf = Koha::Plugin::Pro::Koha::Export::Environment->configuration;
    my $module = abs_path($INC{'Koha/Plugin/Pro/Koha/Export/Worker.pm'});
    (my $library = $module) =~ s{Koha/Plugin/Pro/Koha/Export/Worker\.pm\z}{};
    require C4::Context;
    my $koha_lib = dirname(dirname(abs_path($INC{'C4/Context.pm'})));
    my $pid = fork;
    die "Koha export: worker_launch_failed\n" unless defined $pid;
    if (!$pid) {
        eval {
            setsid() >= 0 or die;
            my $child = fork; die unless defined $child; _exit(0) if $child;
            umask 0077;
            chdir($root) or die;
            open STDIN, '<', '/dev/null' or die;
            open STDOUT, '>', '/dev/null' or die;
            open STDERR, '>', '/dev/null' or die;
            opendir my $fds, '/proc/self/fd' or die;
            my @fds = grep { /\A\d+\z/ && $_ > 2 } readdir($fds); closedir $fds;
            POSIX::close($_) for @fds;
            $ENV{PERL5LIB} = join(':', $library, $koha_lib);
            exec {$^X} $^X, '-I'.$library, '-M'.$class, '-e', $class.'->run(@ARGV)', '--', $root;
        };
        _exit(1);
    }
    waitpid($pid, 0);
    return 1;
}
sub run {
    my ($class, $root) = @_;
    my $store = Koha::Plugin::Pro::Koha::Export::Store->new($root);
    my $lock = $store->lock('worker.lock') or return;
    my $job = $store->read;
    return unless $job && $job->{state} eq 'queued';
    eval {
        $job->{phase}='loading_koha_context';$job->{updated_at}=time;$store->save($job);
        require C4::Context;
        $job->{phase}='loading_export_modules';$job->{updated_at}=time;$store->save($job);
        require Koha::Plugin::Pro::Koha::Export::Capture;
        require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
        $job->{phase}='connecting_source_database';$job->{updated_at}=time;$store->save($job);
        my $db = C4::Context->dbh->clone({AutoCommit=>1, RaiseError=>1, PrintError=>0,
            HandleError=>undef, mysql_auto_reconnect=>0});
        $job->{phase}='checking_source_database';$job->{updated_at}=time;$store->save($job);
        my ($database) = $db->selectrow_array('SELECT DATABASE()');
        die "Koha export: instance_database_mismatch\n" unless $database eq C4::Context->config('database');
        my %connection = (user=>C4::Context->config('user'), password=>C4::Context->config('pass'),
            host=>C4::Context->config('hostname')//'localhost', port=>C4::Context->config('port'));
        $job->{phase}='capturing_source_configuration';$job->{updated_at}=time;$store->save($job);
        my $capsule=Koha::Plugin::Pro::Koha::Export::ConfigCapsule->capture($db,$job->{items});
        $job->{phase}='capturing_database';$job->{updated_at}=time;$store->save($job);
        Koha::Plugin::Pro::Koha::Export::Capture->capture($store, $job, $db, \%connection,runtime=>$capsule);
        $db->disconnect;
        1;
    } or do {
        my $error=$@;
        $job->{failed_phase}=$job->{phase}//'starting_worker';
        $job->{state} = 'failed'; $job->{error} = $error =~ /\AKoha export: ([a-z_]+)\n\z/ ? $1 : 'worker_failed'; $job->{updated_at} = time;
        my $detail=$error//'worker_exception_without_text';
        $detail =~ s{([A-Za-z_]*(?:password|passwd|pass|secret|token|api[_-]?key)[A-Za-z_]*\s*[=:]\s*)[^\s,;]+}{$1 . '[redacted]'}eig;
        $detail =~ s{(mysql://[^:\s]+:)[^@\s]+@}{$1 . '[redacted]@'}eig;
        $detail =~ s/[\r\n\x00-\x1f\x7f]+/ /g;$detail =~ s/\s+/ /g;
        $job->{failure_detail}=substr($detail,0,500);
        $store->save($job);
    };
}
1;
