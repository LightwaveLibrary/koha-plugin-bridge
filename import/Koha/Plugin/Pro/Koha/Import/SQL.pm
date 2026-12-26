package Koha::Plugin::Pro::Koha::Import::SQL;
# Parse native dump literals. Nothing from the source is executed as SQL.
use strict;
use warnings;
sub fail { die "Koha import: invalid_dump_syntax\n" }
sub rows {
    my ($class, $fh, $tables, $callback) = @_;
    my ($pending, $line_number) = ('', 0);
    while (defined(my $line = <$fh>)) {
        ++$line_number;
        if (!$pending && ($line =~ /\A\s*\z/ || $line =~ m{\A/\*M!999999\\- enable the sandbox mode \*/\s*\z}
            || $line =~ /\A(?:SET \@OLD_AUTOCOMMIT=\@\@AUTOCOMMIT, \@\@AUTOCOMMIT=0;|COMMIT;|SET AUTOCOMMIT=\@OLD_AUTOCOMMIT;)\s*\z/)) { next }
        $pending .= $line;
        fail() if length($pending) > 1073741824;
        next unless $line =~ /;\s*\z/;
        $class->statement($pending, $tables, $callback, $line_number);
        $pending = '';
    }
    fail() if length $pending;
}
sub statement {
    my ($class, $sql, $tables, $callback, $line) = @_;
    $sql =~ /\AINSERT INTO `([a-zA-Z0-9_]+)` \(([^\n]+?)\) VALUES (.*);\s*\z/s or fail();
    my ($table, $column_sql, $values) = ($1, $2, $3);
    fail() unless $tables->{$table};
    my @columns = $column_sql =~ /`([a-zA-Z0-9_]+)`/g;
    fail() unless @columns && $column_sql eq join(', ', map { "`$_`" } @columns);
    my %known = map { $_->{name} => 1 } @{$tables->{$table}{columns}};
    my %seen;
    fail() if grep { !$known{$_} || $seen{$_}++ } @columns;
    pos($values) = 0;
    my $row_number = 0;
    while ((pos($values)//0) < length($values)) {
        $values =~ /\G\s*\(/gc or fail();
        my @row;
        for my $i (0..$#columns) {
            my $value;
            if ($values =~ /\GNULL/gc) { $value = undef }
            elsif ($values =~ /\G0x([0-9a-fA-F]+)/gc) { fail() if length($1)%2; $value = pack('H*', $1) }
            elsif ($values =~ /\G(?:_binary\s*)?'((?:[^'\\]|\\.|'')*)'/gcs) {
                $value = $1;
                $value =~ s/''/'/g;
                my %esc = ('0'=>"\0", n=>"\n", r=>"\r", t=>"\t", b=>"\b", Z=>"\x1a");
                $value =~ s/\\(.)/exists($esc{$1}) ? $esc{$1} : $1/gse;
            } elsif ($values =~ /\G([-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?)/gc) { $value = $1 }
            elsif ($values =~ /\GDEFAULT/gc) { $value = {generated_default=>1} }
            else { fail() }
            push @row, $value;
            my $delimiter = $i==$#columns ? ')' : ',';
            $values =~ /\G\Q$delimiter\E/gc or fail();
        }
        $callback->($table, \@columns, \@row, $line, ++$row_number);
        last if (pos($values)//0) == length($values);
        $values =~ /\G,/gc or fail();
        fail() if (pos($values)//0) == length($values);
    }
    fail() unless $row_number;
}
1;
