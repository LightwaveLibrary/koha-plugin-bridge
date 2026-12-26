package Koha::Plugin::Pro::Koha::Import::ContentUpgrade;
use strict;
use warnings;
use Fcntl qw(:DEFAULT);
use MIME::Base64 qw(encode_base64 decode_base64);
use JSON::PP;

our $REFERENCE='https://raw.githubusercontent.com/Koha-Community/Koha/23.11.x/installer/data/mysql/db_revs/230600041.pl';
sub fail {die "Koha import: $_[0]\n"}
sub json {Koha::Plugin::Pro::Koha::Import::Store::json($_[0])}
sub run {
    my ($class,$engine)=@_;
    my $source=$engine->{source}{additional_contents} or return;
    my %columns=map {$_->{name}=>1} @{$source->{columns}};
    return unless $columns{idnew} && $columns{content} && $columns{lang};
    return unless $engine->{destination}{additional_contents_localizations};
    my ($store,$id)=@{$engine}{qw(store id)};
    my $path="$id.additional_contents.rows";
    return unless -e "$store->{root}/$path";
    my $in=$store->open_private($path,O_RDONLY);
    my (%minimum,%metadata);
    my $decode=sub {
        my ($record)=@_;my %row;
        @row{@{$record->{columns}}}=map {!defined($_)?undef:decode_base64($_)} @{$record->{values}};
        return \%row;
    };
    my $key=sub {my ($row)=@_;return json([@{$row}{qw(category code branchcode)}])};
    while (my $line=<$in>) {
        my $record=JSON::PP->new->utf8->decode($line);my $row=$decode->($record);my $group=$key->($row);
        fail('invalid_legacy_content_identity') unless ($row->{idnew}//'') =~ /\A[1-9][0-9]*\z/;
        if (!exists($minimum{$group}) || $row->{idnew}<$minimum{$group}) {
            $minimum{$group}=$row->{idnew};
            my %parent=%$row;delete @parent{qw(content title lang)};$parent{id}=delete $parent{idnew};
            $metadata{$group}={record=>$record,row=>\%parent};
        }
    }
    seek($in,0,0) or fail('content_upgrade_read_failed');
    my $parents=$store->open_private("$path.upgraded",O_WRONLY|O_CREAT|O_EXCL);
    my $children=$store->open_private("$id.additional_contents_localizations.rows",O_WRONLY|O_CREAT|O_EXCL);
    my $write=sub {
        my ($fh,$table,$row,$original)=@_;my @names=sort keys %$row;
        print {$fh} json({table=>$table,columns=>\@names,values=>[map {defined($row->{$_})?encode_base64($row->{$_},''):undef} @names],
            line=>$original->{line},row=>$original->{row}})."\n" or fail('content_upgrade_write_failed');
    };
    my %languages;my $count=0;
    while (my $line=<$in>) {
        my $record=JSON::PP->new->utf8->decode($line);my $row=$decode->($record);my $group=$key->($row);
        my $language=json([$group,$row->{lang}]);
        fail('duplicate_legacy_content_language') if $languages{$language}++;
        my $child={id=>$row->{idnew},additional_content_id=>$minimum{$group},
            map {$_=>$row->{$_}} qw(title content lang updated_on)};
        $write->($children,'additional_contents_localizations',$child,$record);++$count;
    }
    for my $group (sort {$minimum{$a}<=>$minimum{$b}} keys %minimum) {
        $write->($parents,'additional_contents',$metadata{$group}{row},$metadata{$group}{record});
    }
    close($in);close($parents) or fail('content_upgrade_write_failed');close($children) or fail('content_upgrade_write_failed');
    rename("$store->{root}/$path.upgraded","$store->{root}/$path") or fail('content_upgrade_write_failed');
    my @parent_columns=sort keys %{$metadata{(keys %metadata)[0]}{row}};
    $engine->{source}{additional_contents}={%$source,columns=>[map {{name=>$_}} @parent_columns]};
    $engine->{source}{additional_contents_localizations}={name=>'additional_contents_localizations',columns=>[map {{name=>$_}} qw(id additional_content_id title content lang updated_on)]};
    $engine->{counts}{additional_contents}{source_received}=$engine->{counts}{additional_contents}{received};
    $engine->{counts}{additional_contents}{received}=scalar keys %minimum;
    $engine->{counts}{additional_contents_localizations}{received}=$count;
    $engine->log_line('VERSION UPGRADE: split legacy additional_contents into '.scalar(keys %minimum)." parent rows and $count localized content rows; reference $REFERENCE");
}
1;
