package Koha::Plugin::Pro::Koha::Export;
use strict;
use warnings;
use base qw(Koha::Plugins::Base);
use Fcntl qw(:DEFAULT);
use Koha::Plugin::Pro::Koha::Export::Store;
our $VERSION = '0.3.14';
our $metadata = {name=>'Koha Bridge Export', author=>'koha.pro',
    description=>'One-time read-only export of official Koha tables to a downloadable ZIP.',
    date_authored=>'2026-11-15', date_updated=>'2026-12-26',
    minimum_version=>'3.18.00.000', version=>$VERSION};
sub new {
    my ($class, $args) = @_; $args ||= {}; $args->{metadata} = $metadata;
    # Koha automatically writes an installed plugin's version during construction.
    # File-only updates of an existing exporter must leave that metadata untouched.
    my $probe = bless {class=>$class}, $class;
    if ($probe->retrieve_data('__INSTALLED__')) {
        no warnings 'redefine';
        local *Koha::Plugin::Pro::Koha::Export::store_data = sub {
            my ($self,$v)=@_;
            die "Koha export: constructor_write_rejected\n" unless ref($v) eq 'HASH' && keys(%$v)==1 && exists($v->{__INSTALLED_VERSION__});
            return 1;
        };
        return $class->SUPER::new($args);
    }
    return $class->SUPER::new($args);
}
sub install { return 1 }
sub upgrade { return 1 }
sub tool { shift->configure(@_) }
sub escape { my ($s) = @_; $s //= ''; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; return $s }
sub root {
    require Koha::Plugin::Pro::Koha::Export::Environment;
    return Koha::Plugin::Pro::Koha::Export::Environment->root('export');
}
sub item_labels {
    my ($job)=@_;
    require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
    my $labels=Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_labels;
    return join(', ',map {$labels->{$_}} grep {$labels->{$_}} @{$job->{items}});
}
sub export_form {
    my ($token,$button)=@_;
    require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
    my %states=(on=>'Set on this server',off=>'Filled in, but turned off',default=>'Koha default',none=>'Not set on this server');
    my $rows='';
    for my $item (@{Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_items}) {
        my ($key,$state)=@{$item}{qw(key state)};
        next if $key eq 'cas' && $state eq 'none';
        my $detail=$state ne 'none' && defined($item->{detail}) ? ': '.escape($item->{detail}) : '';
        $rows.='<li><label><input type="checkbox" name="item" value="'.$key.'"'
            .($state eq 'on' ? ' checked' : $state eq 'none' ? ' disabled' : '').'> <strong>'.escape($item->{label})
            .'</strong></label> <span class="state '.$state.'">'.($key eq 'template_images' && $state eq 'on' ? 'Found on this server' : $states{$state}).$detail.'</span></li>';
    }
    return '<form method="post" action="/cgi-bin/koha/plugins/run.pl"><input type="hidden" name="class" value="Koha::Plugin::Pro::Koha::Export"><input type="hidden" name="method" value="configure"><input type="hidden" name="op" value="cud-create"><input type="hidden" name="csrf_token" value="'.escape($token).'"><input type="hidden" name="choose_items" value="1">'
        .'<fieldset><legend>Optional items to bring across</legend><p>Library data and the settings kept in Koha\'s database are always included. Tick what else the ZIP should carry.</p><ul>'.$rows.'</ul>'
        .'<p>Apart from template images, these are kept in this server\'s <code>koha-conf.xml</code> file. The import prepares them, and the optional Koha Bridge server files apply them on the new server. Without the server files, set them there by hand. Template images also need the server files to show.</p></fieldset><button>'.$button.'</button></form>';
}
sub configure {
    my ($self) = @_;
    require CGI; require C4::Context;
    require Koha::Plugin::Pro::Koha::Export::Security;
    require Koha::Plugin::Pro::Koha::Export::Worker;
    my $cgi = $self->{cgi} || CGI->new;
    my $user = C4::Context->userenv;
    unless ((C4::Context->interface//'') eq 'intranet' && $user && (($user->{flags}//0)&1)) {
        print $cgi->header(-type=>'text/plain', -status=>'403 Forbidden'); print 'Superlibrarian access required.'; return;
    }
    my ($store, $job, $error);
    eval {
        $store = Koha::Plugin::Pro::Koha::Export::Store->new(root());
        my $control = $store->lock('control.lock') or die "Busy\n";
        $job = $store->read;
        if ($job && $job->{state} =~ /\A(?:queued|running)\z/ && time-($job->{updated_at}//0)>60) {
            my $worker = $store->lock('worker.lock');
            if ($worker) {
                unlink("$store->{root}/$job->{id}.cnf");
                unlink("$store->{root}/$job->{id}.partial");
                $job->{state}='failed'; $job->{error}='worker_interrupted'; $store->save($job);
            }
        }
        1;
    } or $error = 'Private export storage is unavailable or busy.';
    my $session = $cgi->cookie('CGISESSID');
    my $tokens = eval {Koha::Plugin::Pro::Koha::Export::Security->new($store)};
    my $token = eval {$session && $tokens ? $tokens->generate_csrf({session_id=>$session}) : ''} // '';
    $error ||= 'Session security is unavailable. Reload the page or ask your administrator to check the plugin environment.' unless $tokens && (!$session || length($token));
    my $op = $cgi->param('op')//'';
    if ($op eq 'cud-create') {
        unless (($cgi->request_method//'') eq 'POST' && $session &&
            $tokens && $tokens->check_csrf({session_id=>$session, token=>scalar $cgi->param('csrf_token')})) {
            print $cgi->header(-type=>'text/plain', -status=>'403 Forbidden'); print 'Reload the page and try again.'; return;
        }
        eval {
            die unless $store && !$error;
            my $control = $store->lock('control.lock') or die;
            $job = $store->read;
            if (!$job || $job->{state} eq 'failed' || $job->{state} eq 'completed') {
                # Verify prerequisite before accepting an asynchronous job.
                require Koha::Plugin::Pro::Koha::Export::Capture;
                Koha::Plugin::Pro::Koha::Export::Capture->executable;
                $job = {id=>Koha::Plugin::Pro::Koha::Export::Store::id(), state=>'queued', updated_at=>time};
                if ($cgi->param('choose_items')) {
                    require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
                    my $known = Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_labels;
                    my @ticked = $cgi->can('multi_param') ? $cgi->multi_param('item') : $cgi->param('item');
                    $job->{items} = [grep {$known->{$_}} @ticked];
                }
                $store->save($job);
                Koha::Plugin::Pro::Koha::Export::Worker->launch($store->{root});
            }
            1;
        } or $error = 'Export could not start. Check private storage and the native MariaDB dump client.';
    } elsif ($op eq 'download' && !$error && $job && $job->{state} eq 'completed') {
        my $fh = eval { $store->open_private("$job->{id}.zip", O_RDONLY) };
        if ($fh && -s $fh == $job->{archive_bytes}) {
            print $cgi->header(-type=>'application/zip', -attachment=>"koha-export-$job->{id}.zip",
                -Content_Length=>$job->{archive_bytes}, -cache_control=>'no-store');
            binmode STDOUT;
            while (read($fh, my $block, 1024*1024)) { print $block }
            close $fh; return;
        }
        $error = 'The completed export is unavailable.';
    }
    print $cgi->header(-type=>'text/html', -charset=>'utf-8', -cache_control=>'no-store');
    my $busy = $job && $job->{state} =~ /\A(?:queued|running)\z/;
    print '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Koha export</title>';
    print '<meta http-equiv="refresh" content="5;url=/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Export&amp;method=configure">' if $busy;
    print '<style>body{font:17px system-ui;max-width:760px;margin:60px auto;padding:20px;line-height:1.6}button,.button{padding:12px 20px;font:inherit}code{overflow-wrap:anywhere}fieldset{margin:24px 0;padding:8px 20px;border:1px solid #c4d6eb;border-radius:8px}legend{font-weight:700;padding:0 6px}fieldset ul{list-style:none;padding:0}fieldset li{margin:10px 0}.state{margin-left:6px;padding:2px 10px;border-radius:12px;font-size:.85em;background:#eef1f5;color:#4d5b6b}.state.on{background:#e0f2ea;color:#1d5f45}</style></head><body><h1>Export Koha</h1>';
    print '<p>Create one ZIP containing all official Koha tables and the source configuration, including the database password and encryption keys. Keep the ZIP private. Source data and configuration are read only. Uploaded documents and other library assets are separate.</p>';
    print '<p role="alert">'.escape($error).'</p>' if $error;
    if ($busy) {
        print '<p role="status">Creating your export. You can leave this page and return later.</p><p>SQL read: '.escape($job->{sql_bytes}//0).' bytes.</p>';
    } elsif ($job && $job->{state} eq 'completed') {
        print '<p>Your export is ready. '.escape($job->{table_count}).' tables; '.escape($job->{archive_bytes}).' bytes.</p>';
        print '<p>Optional items included: '.escape(item_labels($job)||'none').'.</p>' if $job->{items};
        print '<p>Some tables use nontransactional storage. Their live contents were read without adding table locks, so concurrent changes may be reflected at different times. This is recorded in the ZIP for destination review.</p>' if @{$job->{nontransactional_tables}||[]};
        print '<p><a class="button" href="/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Export&amp;method=configure&amp;op=download">Download ZIP</a></p><p>SHA-256: <code>'.escape($job->{archive_sha256}).'</code></p>';
        print export_form($token,'Create fresh export');
    } else {
        if ($job) {
            print '<p>Previous export did not complete: '.escape($job->{error})
                .(defined($job->{failed_phase}) ? ' (during '.escape($job->{failed_phase}).')' : '').'.</p>';
            print '<p><strong>Worker diagnostic:</strong> '.escape($job->{failure_detail}).'</p>' if defined($job->{failure_detail}) && length($job->{failure_detail});
        }
        if ($job && ($job->{error}//'') eq 'official_reference_unavailable') {
            # Older failed jobs did not record their detected release. Read it
            # locally without changing Koha data or requiring another capture.
            my $release=eval {
                require Koha::Plugin::Pro::Koha::Export::Capture;
                Koha::Plugin::Pro::Koha::Export::Capture->release_info(C4::Context->dbh);
            };
            $release ||= $job;
            print '<p>This server reports Koha database version <strong>'.escape($release->{koha_database_version}//'unknown').'</strong>. Its official table reference is not bundled with this exporter. Supported release families: '.escape(join(', ',@{$release->{supported_families}||[]})).'. The exporter must be updated with the matching official reference before retrying.</p>';
        }
        print export_form($token,'Create export');
    }
    print '</body></html>';
}
1;
