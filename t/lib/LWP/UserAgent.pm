package LWP::UserAgent;

# Test stand-in for LWP::UserAgent: records ssl_opts() calls to the file
# named by $ENV{STUB_LOG}, as "ssl_opts<TAB>key=value ..." with keys sorted.

use strict;
use warnings;

sub new {
    my ($class) = @_;
    return bless {}, $class;
}

sub ssl_opts {
    my ($self, %opts) = @_;
    open(my $fh, '>>', $ENV{STUB_LOG}) or die "Can't open STUB_LOG ($!)";
    print $fh join("\t", 'ssl_opts',
        join(' ', map { "$_=$opts{$_}" } sort keys %opts)), "\n";
    close $fh;
    return;
}

1;
