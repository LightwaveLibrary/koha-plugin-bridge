package C4::Context;            # Stand-in for Koha's own class
sub config    { return $_[1] eq 'database' ? 'koha_test' : undef }
sub userenv   { return { flags => 1 } }
sub interface { return 'intranet' }
1;
