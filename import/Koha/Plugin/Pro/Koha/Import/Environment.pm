package Koha::Plugin::Pro::Koha::Import::Environment;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Spec;
use Digest::SHA qw(sha256_hex);
sub configuration {
    my $conf=$ENV{KOHA_CONF}//'';
    die "Koha import: instance_configuration_required\n" unless File::Spec->file_name_is_absolute($conf) && -f $conf && -r $conf;
    return $conf;
}
sub root {
    my ($class,$purpose)=@_;
    die "Koha import: invalid_private_directory\n" unless $purpose =~ /\A(?:export|import)\z/;
    my $conf=$class->configuration;
    if ($conf =~ m{\A/etc/koha/sites/([A-Za-z0-9_-]+)/koha-conf\.xml\z}) {
        return "/var/lib/koha/$1/bridge-$purpose";
    }
    require C4::Context;
    my $identity=join("\0",abs_path($conf),C4::Context->config('database')//'',"$>");
    # A private, per-configuration fallback outside the web-served plugin tree.
    return File::Spec->catdir(File::Spec->tmpdir,'koha-bridge-'.$purpose.'-'.sha256_hex($identity));
}
1;
