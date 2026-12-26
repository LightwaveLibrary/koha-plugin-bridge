package Koha::Plugin::Pro::Koha::Import;
use strict;
use warnings;
use base qw(Koha::Plugins::Base);
use Fcntl qw(:DEFAULT);
use Digest::SHA;
use File::Path qw(remove_tree);
use File::Spec;
use File::Basename qw(basename);
use Koha::Plugin::Pro::Koha::Import::Store;
our $VERSION = '0.3.14';
our $metadata = {name=>'Koha Bridge Import', author=>'koha.pro',
    description=>'Replace the existing library dataset from an export ZIP, with verified recovery backup and automatic version adaptations.',
    date_authored=>'2026-11-15', date_updated=>'2026-12-26', minimum_version=>'3.18.00.000', version=>$VERSION};
sub new { my ($class,$args)=@_; $args||={}; $args->{metadata}=$metadata; return $class->SUPER::new($args) }
sub install { return 1 }
sub upgrade { return 1 }
sub uninstall {
    my ($self)=@_;
    my $path=eval { root() };
    return 0 unless defined($path) && File::Spec->file_name_is_absolute($path);
    my $expected=eval {
        require Koha::Plugin::Pro::Koha::Import::Environment;
        Koha::Plugin::Pro::Koha::Import::Environment->root('import');
    };
    return 0 unless defined($expected) && $path eq $expected;
    my @root=lstat($path);
    return 1 unless @root;
    return 0 unless -d _ && !-l _ && $root[4]==$> && !($root[2]&0077)
        && (basename($path) eq 'bridge-import' || basename($path) =~ /\Akoha-bridge-import-[0-9a-f]{64}\z/);
    my $store=eval {Koha::Plugin::Pro::Koha::Import::Store->new($path)};
    return 0 unless $store;
    # An active worker owns this lock. Keep its files intact and refuse cleanup.
    my $worker=$store->lock('worker.lock');
    return 0 unless $worker;
    my $errors;
    remove_tree($path,{safe=>1,error=>\$errors});
    return 0 if defined($errors) && @$errors;
    my $assets=eval {
        require Koha::Plugin::Pro::Koha::Import::Environment;
        my $conf=Koha::Plugin::Pro::Koha::Import::Environment->configuration;
        my ($instance)=$conf =~ m{\A/etc/koha/sites/([A-Za-z0-9_-]+)/koha-conf\.xml\z};
        return 1 unless $instance;
        my $public="/var/lib/koha/$instance/bridge-status-public";
        my @parent=lstat($public);return 1 unless @parent && -d _ && !-l _;
        my $target="$public/assets";my @st=lstat($target);return 1 unless @st;
        return 0 unless -d _ && !-l _ && $st[4]==$> && !($st[2]&0022);
        my $asset_errors;remove_tree($target,{safe=>1,error=>\$asset_errors});
        return defined($asset_errors) && @$asset_errors ? 0 : 1;
    };
    return 0 unless $assets;
    return 1;
}
sub tool { shift->configure(@_) }
sub escape { my ($s)=@_; $s//=''; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; return $s }
sub root {
    require Koha::Plugin::Pro::Koha::Import::Environment;
    return Koha::Plugin::Pro::Koha::Import::Environment->root('import');
}
sub enqueue {
    my ($store,$id,$digest,$bytes)=@_;
    require Koha::Plugin::Pro::Koha::Import::Replacement;
    my $receipt="$digest.receipt";my $retry=0;
    if (-e "$store->{root}/$receipt" || -l "$store->{root}/$receipt") {
        my $old=$store->open_private($receipt,O_RDONLY);read($old,my $old_id,33);close $old;
        die unless $old_id =~ /\A[0-9a-f]{32}\z/;
        my $previous=$store->read_status("$old_id.status.json");
        $retry=($previous && $previous->{state} eq 'failed' && ($previous->{error}//'') ne 'commit_outcome_unknown'
            && ($previous->{phase}//'') ne 'committing')
            || Koha::Plugin::Pro::Koha::Import::Replacement->upgrading_merge($previous,{mode=>'replace'});
        unless ($retry) {unlink("$store->{root}/$id.zip");return undef}
    }
    my $fh=$store->open_private($receipt,O_WRONLY|O_CREAT|($retry ? O_TRUNC : O_EXCL));
    print {$fh} $id or die;close($fh) or die;
    my $job={id=>$id,state=>'queued',mode=>'replace',updated_at=>time,archive_sha256=>$digest,archive_bytes=>$bytes};
    $store->save($job);
    eval {require Koha::Plugin::Pro::Koha::Import::PublicStatus;Koha::Plugin::Pro::Koha::Import::PublicStatus->publish($job)};
    Koha::Plugin::Pro::Koha::Import::Launcher->launch($store->{root});
    return $job;
}
sub configure {
    my ($self)=@_;
    require CGI; require C4::Context;
    require Koha::Plugin::Pro::Koha::Import::Security;
    require Koha::Plugin::Pro::Koha::Import::Launcher;
    my $cgi=$self->{cgi}||CGI->new;
    my $user=C4::Context->userenv;
    unless ((C4::Context->interface//'') eq 'intranet' && $user && (($user->{flags}//0)&1)) {
        print $cgi->header(-type=>'text/plain', -status=>'403 Forbidden'); print 'Superlibrarian access required.'; return;
    }
    my ($store,$job,$error);
    eval {
        $store=Koha::Plugin::Pro::Koha::Import::Store->new(root());
        my $control=$store->lock('control.lock') or die;
        $job=$store->read;
        if ($job && $job->{state} =~ /\A(?:queued|running)\z/ && time-($job->{updated_at}//0)>60) {
            my $worker=$store->lock('worker.lock');
            if ($worker) {
                $job->{state}='failed'; $job->{error}=($job->{phase}//'') eq 'committing' ? 'commit_outcome_unknown' : 'worker_interrupted';
                $store->save($job);
            }
        }
        1;
    } or $error='Private import storage is unavailable or busy.';
    my $session=$cgi->cookie('CGISESSID');
    my $tokens=eval {Koha::Plugin::Pro::Koha::Import::Security->new($store)};
    my $token=eval {$session && $tokens ? $tokens->generate_csrf({session_id=>$session}) : ''} // '';
    $error ||= 'Session security is unavailable. Reload the page or ask your administrator to check the plugin environment.' unless $tokens && (!$session || length($token));
    my $op=$cgi->param('op')//'';
    if ($op eq 'cud-import' || $op eq 'cud-replace-saved') {
        unless (($cgi->request_method//'') eq 'POST' && $session &&
            $tokens && $tokens->check_csrf({session_id=>$session,token=>scalar $cgi->param('csrf_token')})) {
            print $cgi->header(-type=>'text/plain', -status=>'403 Forbidden'); print 'Reload the page and try again.'; return;
        }
        eval {
            die unless $store && !$error;
            my $control=$store->lock('control.lock') or die;
            $job=$store->read;
            die if $job && $job->{state} =~ /\A(?:queued|running)\z/;
            my $saved=$op eq 'cud-replace-saved';
            die if $saved && (!$job || $job->{state} ne 'completed' || ($job->{mode}//'merge') eq 'replace');
            my $upload=$saved ? $store->open_private("$job->{id}.zip",O_RDONLY) : $cgi->upload('archive');
            die unless $upload;
            my $id=Koha::Plugin::Pro::Koha::Import::Store::id();
            my $output=$store->open_private("$id.zip",O_WRONLY|O_CREAT|O_EXCL);
            binmode $upload;
            my ($bytes,$sha)=(0,Digest::SHA->new(256));
            while (1) {
                my $n=read($upload,my $block,1024*1024); die unless defined $n; last unless $n;
                $bytes+=$n; die if $bytes>1024**4;
                print {$output} $block or die; $sha->add($block);
            }
            close($output) or die;
            die unless $bytes;
            my $digest=$sha->hexdigest;
            die if $saved && $digest ne $job->{archive_sha256};
            my $queued=enqueue($store,$id,$digest,$bytes);
            if ($queued) {$job=$queued}
            else {$error='This ZIP has already been submitted. Its original replacement and report are retained; it has not been imported again.'}
            1;
        } or $error='Import could not start. Check that you selected an export ZIP and that private storage is available.';
    } elsif ($op eq 'backup' && !$error && $job && $job->{backup}{verified}) {
        my $b=$job->{backup};
        my $fh=eval {
            die unless $b->{directory} =~ /\Abackup-[0-9a-f]{32}\z/ && $b->{id} =~ /\A[0-9a-f]{32}\z/;
            Koha::Plugin::Pro::Koha::Import::Store->new("$store->{root}/$b->{directory}")->open_private("$b->{id}.zip",O_RDONLY);
        };
        if ($fh) {
            print $cgi->header(-type=>'application/zip',-attachment=>'koha-existing-database-backup.zip',-cache_control=>'no-store');
            binmode STDOUT;while(read($fh,my $block,1024*1024)){print $block}close $fh;return;
        }
        $error='Recovery backup is unavailable.';
    } elsif ($op eq 'report' && !$error && $job) {
        my $fh=eval { $store->open_private("$job->{id}.report.txt",O_RDONLY) };
        if ($fh) {
            print $cgi->header(-type=>'text/plain', -charset=>'utf-8', -attachment=>"koha-import-$job->{id}-report.txt", -cache_control=>'no-store');
            while (read($fh,my $block,1024*1024)) { print $block } close $fh; return;
        }
        $error='The report is not available yet.';
    }
    print $cgi->header(-type=>'text/html', -charset=>'utf-8', -cache_control=>'no-store');
    my $busy=$job && $job->{state} =~ /\A(?:queued|running)\z/;
    print '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Import Koha</title>';
    print '<meta http-equiv="refresh" content="5;url=/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Import&amp;method=configure">' if $busy;
    print '<style>body{font:17px system-ui;max-width:760px;margin:60px auto;padding:20px;line-height:1.6}button{padding:12px 20px;font:inherit}.tip{margin:24px 0;padding:14px 20px;border-left:4px solid #b7791f;background:#fff8e6}.tip p{margin:8px 0 0}</style></head><body><h1>Import Koha</h1>';
    print '<p>Choose the ZIP from Koha Bridge Export. A verified recovery backup is created first. Import then replaces the existing library dataset with the ZIP data, adapting it to this Koha version. Destination table definitions and hosting settings are preserved; source library, authentication and mail settings are transposed where supported.</p>';
    print '<p role="alert">'.escape($error).'</p>' if $error;
    if ($busy) {
        my %labels=(applying_session_data=>'finishing account and session data',backing_up=>'creating and verifying the recovery backup');
        my $phase=$labels{$job->{phase}//''}//($job->{phase}//'queued');
        print '<p role="status">Import in progress: '.escape($phase).'. You can leave this page and return later.</p><p>Rows processed: '.escape($job->{processed_rows}//0).'.</p><p>Account and session changes are applied at the end. If your login changes when the import finishes, close your browser, reopen Koha, and log in again.</p>';
    } else {
        if ($job) {
            if ($job->{state} eq 'completed') {
                print '<p>Import finished. Download the report for anything adapted, skipped, or needing review.</p>';
                print '<p>Library configuration was applied. Restart destination Plack to load these XML settings before logging back in.</p>' if ($job->{configuration}{state}//'') eq 'applied_restart_required';
                print '<p>Library configuration was prepared but could not be published automatically. The report describes the remaining administrator action.</p>' if ($job->{configuration}{state}//'') eq 'prepared';
                print '<div role="status"><h2>Log back in before continuing</h2><p>Download your import report first. Then sign out of Koha, close all browser windows, reopen Koha, and log in again so your session uses the imported data and permissions.</p><p>If settings or pages still appear stale after logging back in, ask your server administrator to check whether the destination Plack or Apache service needs restarting.</p></div>';
            }
            else { print '<p>Import stopped: '.escape($job->{error}//'unknown').'. See the report for details.</p>' }
            print '<p><a href="/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Import&amp;method=configure&amp;op=report">Download import report</a></p>';
            print '<p><a href="/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Import&amp;method=configure&amp;op=backup">Download existing database backup</a></p>' if $job->{backup}{verified};
            if ($job->{state} eq 'completed' && ($job->{mode}//'merge') ne 'replace') {
                print '<p>The previous importer merged records and retained old destination data. Replace the library from the saved ZIP to remove that old dataset. A verified recovery backup is created before replacement.</p><form method="post" action="/cgi-bin/koha/plugins/run.pl"><input type="hidden" name="class" value="Koha::Plugin::Pro::Koha::Import"><input type="hidden" name="method" value="configure"><input type="hidden" name="op" value="cud-replace-saved"><input type="hidden" name="csrf_token" value="'.escape($token).'"><button>Replace library from saved ZIP</button></form>';
            }
        }
        print '<aside class="tip"><strong>Tip: is this site behind Cloudflare or another web firewall?</strong><p>Before you import, turn off its WAF and rate limiting rules for this site. They can block the upload or interrupt the progress page.</p><p>Cloudflare also rejects uploads over 100 MB on Free and Pro plans, or 200 MB on Business, even with those rules off. For a larger ZIP, switch this site\'s DNS record to "DNS only" during the import. That exposes the server\'s IP address, and the server needs its own valid HTTPS certificate.</p><p>Turn everything back on when the import finishes.</p></aside>';
        print '<form method="post" enctype="multipart/form-data" action="/cgi-bin/koha/plugins/run.pl"><input type="hidden" name="class" value="Koha::Plugin::Pro::Koha::Import"><input type="hidden" name="method" value="configure"><input type="hidden" name="op" value="cud-import"><input type="hidden" name="csrf_token" value="'.escape($token).'"><p><label>Export ZIP <input type="file" name="archive" accept=".zip,application/zip" required></label></p><button>Import ZIP</button></form>';
    }
    print q{<script>document.querySelectorAll('form').forEach(function(form){var op=form.querySelector('input[name="op"]');if(op&&/^cud-(?:import|replace-saved)$/.test(op.value)){form.addEventListener('submit',function(){window.open('/bridgestatus.html','_blank','noopener');});}});</script>};
    print '</body></html>';
}
1;
