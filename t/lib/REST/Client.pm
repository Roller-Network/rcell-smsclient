package REST::Client;

# Test stand-in for REST::Client: answers like an rCell without any network
# access, and records every call to the file named by $ENV{STUB_LOG}.
#
# Response codes come from the environment, each a comma-separated list
# used one per call (the last code repeats):
#   STUB_WHOAMI  /api/whoami   (default 401: token not valid)
#   STUB_LOGIN   /api/login    (default 200)
#   STUB_POST    /api/sms/outbox POST (default 200)
# A successful login returns the token "NEWTOKEN", or the body in
# STUB_LOGIN_BODY if that's set.

use strict;
use warnings;

my %calls;

sub new {
    my ($class, $args) = @_;
    $args ||= {};
    _log('new', ref($args->{useragent}) || '');
    return bless { code => 0, content => '' }, $class;
}

sub setHost {
    my ($self, $host) = @_;
    _log('setHost', $host);
    return;
}

sub GET {
    my ($self, $url) = @_;
    _log('GET', $url);
    my ($endpoint) = $url =~ m{^/api/(\w+)};
    $endpoint //= '';

    if ($endpoint eq 'login') {
        $self->{code} = _next_code('STUB_LOGIN', 200);
        $self->{content} = ($self->{code} eq '200')
            ? ($ENV{STUB_LOGIN_BODY} // '{"result":{"token":"NEWTOKEN"}}') : '{}';
    }
    elsif ($endpoint eq 'whoami') {
        $self->{code} = _next_code('STUB_WHOAMI', 401);
        $self->{content} = '{}';
    }
    else {
        $self->{code} = 200;
        $self->{content} = '{}';
    }
    return;
}

sub POST {
    my ($self, $url, $body, $headers) = @_;
    $headers ||= {};
    _log('POST', $url, $body, $headers->{'Content-type'} // '');
    $self->{code} = _next_code('STUB_POST', 200);
    $self->{content} = '{"status":"success"}';
    return;
}

sub responseCode    { my ($self) = @_; return $self->{code} }
sub responseContent { my ($self) = @_; return $self->{content} }

sub _next_code {
    my ($var, $default) = @_;
    my @codes = split /,/, ($ENV{$var} // $default);
    my $n = $calls{$var}++;
    return $n < @codes ? $codes[$n] : $codes[-1];
}

sub _log {
    my @fields = @_;
    open(my $fh, '>>', $ENV{STUB_LOG}) or die "Can't open STUB_LOG ($!)";
    print $fh join("\t", @fields), "\n";
    close $fh;
    return;
}

1;
