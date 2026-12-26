package Koha::Plugin::Pro::Koha::Export;
use strict;
use warnings;
use base qw(Koha::Plugins::Base);
use Fcntl qw(:DEFAULT);
use Koha::Plugin::Pro::Koha::Export::Store;
use Koha::Plugin::Pro::Koha::Export::Translation;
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
sub escape { return Koha::Plugin::Pro::Koha::Export::Translation::escape(@_) }
sub root {
    require Koha::Plugin::Pro::Koha::Export::Environment;
    return Koha::Plugin::Pro::Koha::Export::Environment->root('export');
}
sub item_labels {
    my ($t,$job)=@_;
    require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
    my $labels=Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_labels;
    return join(', ',map {$t->html("item_$_")} grep {$labels->{$_}} @{$job->{items}});
}
sub export_form {
    my ($t,$token,$button)=@_;
    require Koha::Plugin::Pro::Koha::Export::ConfigCapsule;
    my $rows='';
    for my $item (@{Koha::Plugin::Pro::Koha::Export::ConfigCapsule->optional_items}) {
        my ($key,$state)=@{$item}{qw(key state)};
        next if $key eq 'cas' && $state eq 'none';
        my $images=$key eq 'template_images';
        my $detail=$state eq 'none' || !defined($item->{detail}) ? ''
            : ': '.($images ? $t->html('image_files',count=>$item->{detail}) : escape($item->{detail}));
        $rows.='<li><label><input type="checkbox" name="item" value="'.$key.'"'
            .($state eq 'on' ? ' checked' : $state eq 'none' ? ' disabled' : '').'> <strong>'.$t->html("item_$key")
            .'</strong></label> <span class="state '.$state.'">'.$t->html($images && $state eq 'on' ? 'state_found' : "state_$state").$detail.'</span></li>';
    }
    return '<form method="post" action="/cgi-bin/koha/plugins/run.pl"><input type="hidden" name="class" value="Koha::Plugin::Pro::Koha::Export"><input type="hidden" name="method" value="configure"><input type="hidden" name="op" value="cud-create"><input type="hidden" name="csrf_token" value="'.escape($token).'"><input type="hidden" name="choose_items" value="1">'
        .'<fieldset><legend>'.$t->html('items_legend').'</legend><p>'.$t->html('items_intro').'</p><ul>'.$rows.'</ul>'
        .'<p>'.$t->html('items_note',file=>\'<code>koha-conf.xml</code>').'</p></fieldset><button>'.$t->html($button).'</button></form>';
}
sub configure {
    my ($self) = @_;
    require CGI; require C4::Context;
    require Koha::Plugin::Pro::Koha::Export::Security;
    require Koha::Plugin::Pro::Koha::Export::Worker;
    my $cgi = $self->{cgi} || CGI->new;
    my $t = Koha::Plugin::Pro::Koha::Export::Translation->new(Koha::Plugin::Pro::Koha::Export::Translation::koha_language($cgi));
    my $user = C4::Context->userenv;
    unless ((C4::Context->interface//'') eq 'intranet' && $user && (($user->{flags}//0)&1)) {
        print $cgi->header(-type=>'text/html', -charset=>'utf-8', -status=>'403 Forbidden'); print $t->html('superlibrarian'); return;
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
    } or $error = 'storage_unavailable';
    my $session = $cgi->cookie('CGISESSID');
    my $tokens = eval {Koha::Plugin::Pro::Koha::Export::Security->new($store)};
    my $token = eval {$session && $tokens ? $tokens->generate_csrf({session_id=>$session}) : ''} // '';
    $error ||= 'session_unavailable' unless $tokens && (!$session || length($token));
    my $op = $cgi->param('op')//'';
    if ($op eq 'cud-create') {
        unless (($cgi->request_method//'') eq 'POST' && $session &&
            $tokens && $tokens->check_csrf({session_id=>$session, token=>scalar $cgi->param('csrf_token')})) {
            print $cgi->header(-type=>'text/html', -charset=>'utf-8', -status=>'403 Forbidden'); print $t->html('reload'); return;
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
        } or $error = 'start_failed';
    } elsif ($op eq 'download' && !$error && $job && $job->{state} eq 'completed') {
        my $fh = eval { $store->open_private("$job->{id}.zip", O_RDONLY) };
        if ($fh && -s $fh == $job->{archive_bytes}) {
            print $cgi->header(-type=>'application/zip', -attachment=>"koha-export-$job->{id}.zip",
                -Content_Length=>$job->{archive_bytes}, -cache_control=>'no-store');
            binmode STDOUT;
            while (read($fh, my $block, 1024*1024)) { print $block }
            close $fh; return;
        }
        $error = 'zip_unavailable';
    }
    print $cgi->header(-type=>'text/html', -charset=>'utf-8', -cache_control=>'no-store');
    my $busy = $job && $job->{state} =~ /\A(?:queued|running)\z/;
    print '<!doctype html><html lang="'.$t->language.'"><head><meta charset="utf-8"><title>'.$t->html('title').'</title>';
    print '<meta http-equiv="refresh" content="5;url=/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Export&amp;method=configure">' if $busy;
    print '<style>body{font:17px system-ui;max-width:760px;margin:60px auto;padding:20px;line-height:1.6}button,.button{padding:12px 20px;font:inherit}code{overflow-wrap:anywhere}fieldset{margin:24px 0;padding:8px 20px;border:1px solid #c4d6eb;border-radius:8px}legend{font-weight:700;padding:0 6px}fieldset ul{list-style:none;padding:0}fieldset li{margin:10px 0}.state{margin-left:6px;padding:2px 10px;border-radius:12px;font-size:.85em;background:#eef1f5;color:#4d5b6b}.state.on{background:#e0f2ea;color:#1d5f45}</style></head><body><h1>'.$t->html('heading').'</h1>';
    print '<p>'.$t->html('intro').'</p>';
    print '<p role="alert">'.$t->html($error).'</p>' if $error;
    if ($busy) {
        print '<p role="status">'.$t->html('creating').'</p><p>'.$t->html('sql_read',bytes=>$job->{sql_bytes}//0).'</p>';
    } elsif ($job && $job->{state} eq 'completed') {
        print '<p>'.$t->html('ready',tables=>$job->{table_count},bytes=>$job->{archive_bytes}).'</p>';
        print '<p>'.$t->html('items_included',items=>\(item_labels($t,$job)||$t->html('items_none'))).'</p>' if $job->{items};
        print '<p>'.$t->html('nontransactional').'</p>' if @{$job->{nontransactional_tables}||[]};
        print '<p><a class="button" href="/cgi-bin/koha/plugins/run.pl?class=Koha::Plugin::Pro::Koha::Export&amp;method=configure&amp;op=download">'.$t->html('download').'</a></p><p>SHA-256: <code>'.escape($job->{archive_sha256}).'</code></p>';
        print export_form($t,$token,'create_fresh');
    } else {
        if ($job) {
            print '<p>'.$t->html(defined($job->{failed_phase}) ? 'failed_during' : 'failed',
                error=>$job->{error},phase=>$job->{failed_phase}).'</p>';
            print '<p><strong>'.$t->html('diagnostic').'</strong> '.escape($job->{failure_detail}).'</p>' if defined($job->{failure_detail}) && length($job->{failure_detail});
        }
        if ($job && ($job->{error}//'') eq 'official_reference_unavailable') {
            # Older failed jobs did not record their detected release. Read it
            # locally without changing Koha data or requiring another capture.
            my $release=eval {
                require Koha::Plugin::Pro::Koha::Export::Capture;
                Koha::Plugin::Pro::Koha::Export::Capture->release_info(C4::Context->dbh);
            };
            $release ||= $job;
            print '<p>'.$t->html('unsupported',version=>\('<strong>'.escape($release->{koha_database_version}//$t->plain('unknown')).'</strong>'),
                families=>join(', ',@{$release->{supported_families}||[]})).'</p>';
        }
        print export_form($t,$token,'create');
    }
    print '</body></html>';
}
1;
