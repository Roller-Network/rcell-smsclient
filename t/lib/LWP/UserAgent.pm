package LWP::UserAgent;

# Test stand-in for LWP::UserAgent: records new() and ssl_opts() calls to
# the file named by $ENV{STUB_LOG}, as "ua_new<TAB>key=value ..." and
# "ssl_opts<TAB>key=value ..." with keys sorted.

use strict;
use warnings;

sub new {
    my ($class, %args) = @_;
    _log('ua_new', %args);
    return bless {}, $class;
}

sub ssl_opts {
    my ($self, %opts) = @_;
    _log('ssl_opts', %opts);
    return;
}

sub _log {
    my ($call, %args) = @_;
    open(my $fh, '>>', $ENV{STUB_LOG}) or die "Can't open STUB_LOG ($!)";
    print $fh join("\t", $call,
        join(' ', map { "$_=$args{$_}" } sort keys %args)), "\n";
    close $fh;
    return;
}

1;
