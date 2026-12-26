package C4::Context;            # Stand-in for Koha's own class
use strict;
use warnings;
our ( %CONFIG, $DBH );
sub config    { return exists $CONFIG{ $_[1] } ? $CONFIG{ $_[1] } : $_[1] eq 'database' ? 'koha_test' : undef }
sub dbh       { return $DBH }
sub userenv   { return { flags => 1 } }
sub interface { return 'intranet' }
1;
