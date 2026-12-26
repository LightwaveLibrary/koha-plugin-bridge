package Koha::Plugin::Pro::Koha::Export::Store;
use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock);
use JSON::PP;
use File::Spec;

sub fail { die "Koha export: $_[0]\n" }
sub json { JSON::PP->new->utf8->canonical->encode($_[0]) }
sub new {
    my ($class, $root) = @_;
    fail('invalid_private_directory') unless File::Spec->file_name_is_absolute($root);
    if (!-e $root && !-l $root) { mkdir($root, 0700) or fail('private_directory_unavailable') }
    my @s = lstat($root);
    fail('unsafe_private_directory') unless @s && -d _ && !-l _ && $s[4] == $> && !($s[2] & 0077);
    return bless {root => $root}, $class;
}
sub read {
    my ($self) = @_;
    return $self->read_status('status.json');
}
sub read_status {
    my ($self,$name) = @_;
    return undef unless -e "$self->{root}/$name" || -l "$self->{root}/$name";
    my $fh = $self->open_private($name, O_RDONLY);
    my $n = CORE::read($fh, my $raw, 65537);
    fail('invalid_status') unless defined($n) && $n <= 65536;
    my $v = eval { JSON::PP->new->utf8->decode($raw) };
    fail('invalid_status') unless ref($v) eq 'HASH' && ($v->{id}//'') =~ /\A[0-9a-f]{32}\z/
        && ($v->{state}//'') =~ /\A(?:queued|running|completed|failed)\z/;
    return $v;
}
sub open_private {
    my ($self, $name, $flags) = @_;
    fail('invalid_filename') unless $name =~ /\A[a-zA-Z0-9_.-]+\z/;
    sysopen my $fh, "$self->{root}/$name", $flags | O_NOFOLLOW, 0600 or fail('private_file_unavailable');
    my @s = stat($fh);
    fail('unsafe_private_file') unless @s && -f $fh && $s[4] == $> && !($s[2] & 0077) && $s[3] == 1;
    return $fh;
}
sub save {
    my ($self, $v) = @_;
    fail('invalid_job_identity') unless ($v->{id}//'') =~ /\A[0-9a-f]{32}\z/;
    $self->write_status("$v->{id}.status.json",$v);
    $self->write_status('status.json',$v);
}
sub write_status {
    my ($self,$name,$v) = @_;
    my $fh = $self->open_private('status.tmp', O_WRONLY|O_CREAT|O_TRUNC);
    print {$fh} json($v) or fail('status_write_failed');
    close($fh) or fail('status_write_failed');
    rename("$self->{root}/status.tmp", "$self->{root}/$name") or fail('status_write_failed');
}
sub lock {
    my ($self, $name) = @_;
    my $fh = $self->open_private($name, O_RDWR|O_CREAT);
    return flock($fh, LOCK_EX|LOCK_NB) ? $fh : undef;
}
sub id {
    open my $fh, '<:raw', '/dev/urandom' or fail('randomness_unavailable');
    CORE::read($fh, my $bytes, 16) == 16 or fail('randomness_unavailable');
    return unpack('H*', $bytes);
}
1;
