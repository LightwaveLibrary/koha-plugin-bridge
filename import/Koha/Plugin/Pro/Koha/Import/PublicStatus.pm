package Koha::Plugin::Pro::Koha::Import::PublicStatus;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use File::Spec;
use Digest::SHA qw(sha256_hex);
use Koha::Plugin::Pro::Koha::Import::Store;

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
sub page {
    return <<'HTML';
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>Koha Bridge import status</title><style>body{font:18px system-ui,sans-serif;max-width:700px;margin:8vh auto;padding:24px;color:#17304c}h1{color:#07366a}.card{padding:22px;border:1px solid #ccd7e4;border-radius:12px;background:#f7f9fc}.state{font-size:1.4em;font-weight:700}.muted{color:#52677d}dt{font-weight:650;margin-top:15px}dd{margin-left:0}#error{color:#982f20}</style></head><body><main><h1>Koha Bridge import status</h1><div class="card"><p id="state" class="state">Checking status…</p><p id="updated" class="muted"></p><dl><dt>Phase</dt><dd id="phase">—</dd><dt>Current table</dt><dd id="table">—</dd><dt>Rows processed</dt><dd id="rows">—</dd><dt>Catalog search index</dt><dd id="index">Not started</dd></dl><p id="error"></p></div><p class="muted">This page shows progress only. It does not provide access to Koha or import records.</p></main><script>
async function refresh(){try{const r=await fetch('/bridgestatus.json?t='+Date.now(),{cache:'no-store'});if(!r.ok)throw new Error();const s=await r.json();const names={queued:'Queued',running:'Import running',completed:'Import complete',failed:'Import stopped'};const phases={rebuilding_catalog_index:'Rebuilding the bibliographic and authority search indexes',applying_template_images:'Installing source template images and updating style references'};const indexes={running:'Rebuilding bibliographic and authority indexes',completed:'Rebuild complete',failed:'Rebuild failed; see the import report',unsupported:'Automatic rebuild unavailable for this search engine',unavailable:'Koha rebuild utility unavailable'};document.getElementById('state').textContent=names[s.state]||'Status unavailable';document.getElementById('phase').textContent=phases[s.phase]||s.phase||'—';document.getElementById('table').textContent=s.current_table||'—';document.getElementById('rows').textContent=Number(s.processed_rows||0).toLocaleString();document.getElementById('index').textContent=indexes[s.catalog_index_state]||'Not started';document.getElementById('updated').textContent=s.updated_at?('Last update: '+new Date(s.updated_at*1000).toLocaleString()):'';document.getElementById('error').textContent=s.state==='failed'?'See the private Koha Bridge report for details.':'';}catch(e){document.getElementById('state').textContent='Status page is waiting for an import job.';document.getElementById('updated').textContent='This page refreshes automatically.'}}refresh();setInterval(refresh,5000);
</script></body></html>
HTML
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
    atomic_file($dir,'bridgestatus.html',page(),0644) unless -f "$dir/bridgestatus.html";
    my %status=map {exists($job->{$_})?($_=>$job->{$_}):()} qw(state phase current_table processed_rows updated_at catalog_index_updated_at);
    $status{catalog_index_state}=$job->{catalog_index_state}
        if ($job->{catalog_index_state}//'') =~ /\A(?:running|completed|failed|unsupported|unavailable)\z/;
    $status{error}=$job->{error} if defined($job->{error}) && $job->{error}=~/\A[a-z_]+\z/;
    my $json=Koha::Plugin::Pro::Koha::Import::Store::json(\%status);
    atomic_file($dir,'bridgestatus.json',$json,0644);
}
1;
