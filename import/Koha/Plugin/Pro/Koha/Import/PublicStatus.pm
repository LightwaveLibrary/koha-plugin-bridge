package Koha::Plugin::Pro::Koha::Import::PublicStatus;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use File::Spec;
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use Koha::Plugin::Pro::Koha::Import::Store;
use Koha::Plugin::Pro::Koha::Import::Translation;

sub directory {
    my $conf=$ENV{KOHA_CONF}//'';
    return unless $conf =~ m{\A/etc/koha/sites/([A-Za-z0-9_-]+)/koha-conf\.xml\z};
    return "/var/lib/koha/$1/bridge-status-public";
}
sub assets_enabled {
    my $dir=directory() or return;
    my $sentinel=File::Spec->catfile($dir,'.bridge-assets-enabled');
    my @s=lstat($sentinel);
    return @s && -f _ && !-l _ && $s[4]==0 && !($s[2]&0022);
}
# Anyone can open this page without signing in to Koha, so it holds every language
# and picks one from its address or the browser.
sub strings {
    my $class='Koha::Plugin::Pro::Koha::Import::Translation';
    my %languages;
    for my $name ('en',Koha::Plugin::Pro::Koha::Import::Translation::languages()) {
        my $text=$class->new($name)->{text};
        $languages{$name}={map {$_=>$text->{$_}} grep {/\A(?:status|phase|index)_/} keys %$text};
    }
    my $json=JSON::PP->new->ascii->canonical->encode(\%languages);
    $json =~ s/</\\u003c/g;
    return $json;
}
sub page {
    my $page=<<'HTML';
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title data-text="status_title">Koha Bridge import status</title><style>body{font:18px system-ui,sans-serif;max-width:700px;margin:8vh auto;padding:24px;color:#17304c}h1{color:#07366a}.card{padding:22px;border:1px solid #ccd7e4;border-radius:12px;background:#f7f9fc}.state{font-size:1.4em;font-weight:700}.muted{color:#52677d}dt{font-weight:650;margin-top:15px}dd{margin-left:0}#error{color:#982f20}</style></head><body><main><h1 data-text="status_title">Koha Bridge import status</h1><div class="card"><p id="state" class="state" data-text="status_checking"></p><p id="updated" class="muted"></p><dl><dt data-text="status_phase"></dt><dd id="phase">—</dd><dt data-text="status_table"></dt><dd id="table">—</dd><dt data-text="status_rows"></dt><dd id="rows">—</dd><dt data-text="status_index"></dt><dd id="index" data-text="index_none"></dd></dl><p id="error"></p></div><p class="muted" data-text="status_private"></p></main><script>
const languages=__STRINGS__;
const wanted=[new URLSearchParams(location.search).get('language'),...(navigator.languages||[navigator.language])].filter(Boolean);
const language=wanted.flatMap(l=>[l,l.split('-')[0]]).find(l=>Object.hasOwn(languages,l))||'en';
const text=Object.assign({},languages.en,languages[language]);
document.documentElement.lang=language;
document.querySelectorAll('[data-text]').forEach(e=>{e.textContent=text[e.dataset.text];});
const show=(id,value)=>{document.getElementById(id).textContent=value;};
async function refresh(){try{const r=await fetch('/bridgestatus.json?t='+Date.now(),{cache:'no-store'});if(!r.ok)throw new Error();const s=await r.json();show('state',text['status_'+s.state]||text.status_unavailable);
const phase=s.phase==='finished'?text.status_finished:text['phase_'+s.phase];
show('phase',phase?phase.charAt(0).toLocaleUpperCase(language)+phase.slice(1):s.phase||'—');
show('table',s.current_table||'—');
show('rows',Number(s.processed_rows||0).toLocaleString(language));
show('index',text['index_'+s.catalog_index_state]||text.index_none);
show('updated',s.updated_at?text.status_updated.replace('{time}',new Date(s.updated_at*1000).toLocaleString(language)):'');
show('error',s.state==='failed'?text.status_error:'');
}catch(e){show('state',text.status_waiting);show('updated',text.status_refreshes);}}refresh();setInterval(refresh,5000);
</script></body></html>
HTML
    my $strings=strings();
    $page =~ s/__STRINGS__/$strings/;
    return $page;
}
sub atomic_file {
    my ($dir,$name,$raw,$mode)=@_;
    my $tmp='.status-'.unpack('H*',substr(sha256_hex(rand().time().$$),0,16));
    my $path=File::Spec->catfile($dir,$tmp);
    sysopen my $fh,$path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,$mode or return;
    chmod($mode,$path);print {$fh} $raw;close($fh) or do {unlink $path;return};
    rename($path,File::Spec->catfile($dir,$name)) or do {unlink $path;return};
}
sub publish {
    my ($class,$job)=@_;my $dir=directory() or return;
    unless (-e $dir || -l $dir) {mkdir($dir,0755) or return}
    my @st=lstat($dir);return unless @st && -d _ && !-l _ && $st[4]==$> && !($st[2]&0022);
    # Each new import refreshes the page, so an updated plugin replaces an older one.
    atomic_file($dir,'bridgestatus.html',page(),0644) if ($job->{state}//'') eq 'queued' || !-f "$dir/bridgestatus.html";
    my %status=map {exists($job->{$_})?($_=>$job->{$_}):()} qw(state phase current_table processed_rows updated_at catalog_index_updated_at);
    $status{catalog_index_state}=$job->{catalog_index_state}
        if ($job->{catalog_index_state}//'') =~ /\A(?:running|completed|failed|unsupported|unavailable)\z/;
    $status{error}=$job->{error} if defined($job->{error}) && $job->{error}=~/\A[a-z_]+\z/;
    my $json=Koha::Plugin::Pro::Koha::Import::Store::json(\%status);
    atomic_file($dir,'bridgestatus.json',$json,0644);
}
1;
