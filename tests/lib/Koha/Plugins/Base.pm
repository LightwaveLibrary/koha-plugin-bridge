package Koha::Plugins::Base;    # Stand-in for Koha's own class
sub new { my ( $class, $args ) = @_; return bless {%$args}, $class }
1;
