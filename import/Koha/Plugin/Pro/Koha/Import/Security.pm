package Koha::Plugin::Pro::Koha::Import::Security;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use Digest::SHA qw(hmac_sha256_hex);
use Koha::Plugin::Pro::Koha::Import::Store;

sub new {
    my ($class,$store)=@_;
    return Koha::Token->new if eval {require Koha::Token;1};
    # Old Koha releases predate Koha::Token. Do not fall back when an installed
    # Token module failed because of another missing dependency or runtime error.
    die $@ unless $@ =~ /Can't locate Koha\/Token\.pm in \@INC/;
    return bless {store=>$store},$class;
}
sub secret {
    my ($self)=@_;
    return $self->{secret} if $self->{secret};
    my $store=$self->{store} or return undef;
    unless (-e "$store->{root}/csrf-secret" || -l "$store->{root}/csrf-secret") {
        my $fh=eval {$store->open_private('csrf-secret',O_WRONLY|O_CREAT|O_EXCL)};
        if ($fh) {
            print {$fh} Koha::Plugin::Pro::Koha::Import::Store::id().Koha::Plugin::Pro::Koha::Import::Store::id()
                or die "Koha import: security_secret_unavailable\n";
            close($fh) or die "Koha import: security_secret_unavailable\n";
        }
    }
    my $fh=$store->open_private('csrf-secret',O_RDONLY);
    my $n=read($fh,my $secret,65);
    die "Koha import: security_secret_unavailable\n" unless defined($n) && $n==64 && $secret =~ /\A[0-9a-f]{64}\z/;
    return $self->{secret}=$secret;
}
sub generate_csrf {
    my ($self,$args)=@_;
    my $session=$args->{session_id}//'';
    return '' unless length($session) && length($session)<=4096;
    my $secret=$self->secret or return '';
    my $timestamp=time;
    return $timestamp.'.'.hmac_sha256_hex($session."\0".$timestamp,$secret);
}
sub check_csrf {
    my ($self,$args)=@_;
    my $session=$args->{session_id}//'';
    my $token=$args->{token}//'';
    return 0 unless length($session) && length($session)<=4096 && $token =~ /\A([0-9]{10,12})\.([0-9a-f]{64})\z/;
    my ($timestamp,$supplied)=($1,$2);
    return 0 unless time>=$timestamp && time-$timestamp<=8*3600;
    my $secret=$self->secret or return 0;
    my $expected=hmac_sha256_hex($session."\0".$timestamp,$secret);
    return ($expected ^ $supplied) eq ("\0" x 64) ? 1 : 0;
}
1;
