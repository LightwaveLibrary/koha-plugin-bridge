package Koha::Plugin::Pro::Koha::Import::Launcher;
use strict;
use warnings;
use File::Basename qw(dirname);
use Cwd qw(abs_path);
use POSIX qw(setsid _exit);
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::Environment;

sub launch {
    my ($ignored, $root) = @_;
    my $class = 'Koha::Plugin::Pro::Koha::Import::Worker';
    my $conf = Koha::Plugin::Pro::Koha::Import::Environment->configuration;
    my $module = abs_path($INC{'Koha/Plugin/Pro/Koha/Import/Launcher.pm'});
    (my $library = $module) =~ s{Koha/Plugin/Pro/Koha/Import/Launcher\.pm\z}{};
    require C4::Context;
    my $koha_lib = dirname(dirname(abs_path($INC{'C4/Context.pm'})));
    my $pid = fork;
    die "Koha import: worker_launch_failed\n" unless defined $pid;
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
1;
