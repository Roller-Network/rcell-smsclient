#!/usr/bin/perl
#
#    SMS client for the Multicom MultiConnect rCell 100
#    https://github.com/Roller-Network/rcell-smsclient
#
#  Created: November 10, 2016
#  Released: October 9, 2021
#
#    rcell-smsclient: SMS client for the Multicom MultiConnect rCell 100
#    Copyright (C) 2021  Seth Mattinen
#
#    This program is free software: you can redistribute it and/or modify
#    it under the terms of the GNU General Public License as published by
#    the Free Software Foundation, either version 3 of the License, or
#    (at your option) any later version.
#
#    This program is distributed in the hope that it will be useful,
#    but WITHOUT ANY WARRANTY; without even the implied warranty of
#    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#    GNU General Public License for more details.
#
#    You should have received a copy of the GNU General Public License
#    along with this program.  If not, see <https://www.gnu.org/licenses/>.
#

use strict;
use Getopt::Std;
use REST::Client;
use JSON;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use LWP::UserAgent;
use IO::Socket::SSL;
use Config::IniFiles;
use Data::Dumper;

#
# Configuration defaults. Don't edit these here: set them in
# /etc/rcell-smsclient.conf (or the file given with -c). See
# rcell-smsclient.conf.example.
#
my %config = (
    # URL of your multitech rcell
    host        => "https://rcell",
    # username and password used to connect to the api to submit messages
    username    => "rcelluser",
    password    => "rcellpassword",
    # The rCell uses a self-signed certificate by default, which will not
    # verify. If you install a certificate that does, set ssl_verify = 1
    # (and ssl_ca_file if it isn't signed by a CA in the system store).
    ssl_verify  => 0,
    ssl_ca_file => "",
    # where the login token is saved between runs
    token_file  => "/tmp/smsclient.dat",
    # attempts to send a message, and seconds to wait between attempts
    retries      => 5,
    retry_delay  => 2,
    # seconds to wait for each response from the rCell
    http_timeout => 15,
);


my %options = ();
getopts("hvp:c:", \%options);
my $doDebug = ($options{'v'}) ? 1 : 0;

if (defined($options{'h'}) || !defined($options{'p'})) {
    print <<'EOF';

Usage: smsclient.pl [-c config] -p number

    Takes SMS content on standard input and sends on EOF

    Example:
    echo "test message" | smsclient.pl -p 9995550100

    Required options:
    -p  Phone number to send SMS to

    Other options:
    -c  Config file (default /etc/rcell-smsclient.conf)
    -v  Verbose mode
    -h  Show this help message

    Developed for the Multicom MultiConnect rCell 100
    https://github.com/Roller-Network/rcell-smsclient
EOF
exit;

}

my $configFile = $options{'c'} // "/etc/rcell-smsclient.conf";
if (defined($options{'c'}) || -e $configFile) {
    load_config($configFile, \%config);
}

for my $key (qw(retries http_timeout)) {
    die "$key must be a whole number of 1 or more\n" unless $config{$key} =~ /^[1-9][0-9]*$/;
}
die "retry_delay must be a whole number of seconds\n" unless $config{retry_delay} =~ /^[0-9]+$/;

my $smshost       = $config{host};
my $rcelluser     = $config{username};
my $rcellpassword = $config{password};

my $ua = LWP::UserAgent->new(timeout => $config{http_timeout});
if ($config{ssl_verify}) {
    $ua->ssl_opts(verify_hostname => 1, SSL_verify_mode => SSL_VERIFY_PEER);
    $ua->ssl_opts(SSL_ca_file => $config{ssl_ca_file}) if $config{ssl_ca_file};
}
else {
    $ua->ssl_opts(verify_hostname => 0, SSL_verify_mode => SSL_VERIFY_NONE);
}

# 10 digit NANP
if ($options{'p'} !~ /^[0-9]{10}$/) {
    die ("Invalid format for phone number.");
}

my $sms = REST::Client->new({ useragent => $ua, timeout => $config{http_timeout} });
$sms->setHost($smshost);
my $json = JSON->new->allow_nonref;

# get token
my $token = read_token() // '';

# check token
$sms->GET("/api/whoami?token=$token");

# REST::Client reports a failed connection as a 500, so logging in would
# only fail the same way
if ($sms->responseCode() eq '500' ){
    print Dumper($sms) if $doDebug;
    fail("rCell error checking the login token (HTTP 500): " . $sms->responseContent());
}

# anything other than a 200 means we need to log in
if ($sms->responseCode() ne '200' ){
    $token = rcell_login();
    write_token($token);
}

print "Ready!\n" if $doDebug;

# read message from stdin and trim to 160
my $smsMessage = "";
while (<STDIN>) {
    s/\r?\n$/ /;
    $smsMessage .= $_;
}
$smsMessage = substr ($smsMessage, 0, 160);

# assemble for submission
my $smsRcpt = $options{'p'};
my $smsScalar =  {
    recipients => [ "$smsRcpt" ],
    message => "$smsMessage",
};
my $smsJson = $json->encode ($smsScalar);

print "\n$smsJson\n" if $doDebug;

# send the message
my $attempts = 0;
my $relogged = 0;
my $code;
while ($attempts < $config{retries}) {
    $sms->POST(
            "/api/sms/outbox?token=$token",
            $smsJson,
            {'Content-type' => 'application/json'}
            );
    $code = $sms->responseCode();
    last if $code eq '200';

    # the token went stale: log in again and resend (not counted as an attempt)
    if (($code eq '401' || $code eq '403') && !$relogged) {
        $relogged = 1;
        $token = rcell_login();
        write_token($token);
        next;
    }

    # any other 4xx means the rCell won't take this message, so retrying
    # can't help; 408 (timeout) and 429 (too many requests) are worth a retry
    if ($code =~ /^4/ && $code ne '408' && $code ne '429') {
        fail("rCell rejected the message (HTTP $code): " . $sms->responseContent());
    }

    $attempts++;
    sleep $config{retry_delay} if $attempts < $config{retries};
}

print $sms->responseContent() if $doDebug;

if ($code ne '200') {
    fail("rCell did not accept the message after $config{retries} attempts (HTTP $code): "
        . $sms->responseContent());
}

exit;


# Log in and return the new token. Exits if the rCell doesn't give one.
sub rcell_login {
    print "Logging in..." if $doDebug;
    $sms->GET("/api/login?username=$rcelluser&password=$rcellpassword");

    # force logout
    if ($sms->responseCode() eq '409') {
        print " forcing logout..." if $doDebug;
        $sms->GET("/api/logout?username=$rcelluser&password=$rcellpassword");
        $sms->GET("/api/login?username=$rcelluser&password=$rcellpassword");
    }
    print Dumper($sms) if $doDebug;

    my $code = $sms->responseCode();
    my $resp = ($code eq '200') ? eval { $json->decode($sms->responseContent()) } : undef;
    my $newToken = (ref($resp) eq 'HASH' && ref($resp->{result}) eq 'HASH')
        ? $resp->{result}->{token} : undef;

    if (!$newToken) {
        print " failed!\n" if $doDebug;
        fail("rCell login failed (HTTP $code): " . $sms->responseContent());
    }
    print " ok!\n" if $doDebug;
    return $newToken;
}

# Report that the message wasn't sent and exit non-zero, so the caller (such
# as Nagios) can tell.
sub fail {
    my ($message) = @_;
    print STDERR "$message\n";
    exit 1;
}

# Settings come from the [rcell] section of an INI file. Anything else in
# the file is an error, so a misspelled setting isn't silently ignored.
sub load_config {
    my ($file, $cfg) = @_;

    open(my $fh, '<', $file) or die "Can't open $file ($!)\n";
    close $fh;

    my $ini = Config::IniFiles->new(-file => $file, -allowempty => 1)
        or die "Can't load $file: " . join("; ", @Config::IniFiles::errors) . "\n";

    for my $section ($ini->Sections) {
        die "$file: unknown section [$section]\n" unless $section eq 'rcell';
    }
    for my $key ($ini->Parameters('rcell')) {
        die "$file: unknown setting '$key' in [rcell]\n" unless exists $cfg->{$key};
        my @values = $ini->val('rcell', $key);
        die "$file: '$key' is set more than once in [rcell]\n" if @values > 1;
        $cfg->{$key} = $values[0];
    }
    return;
}

# The token is saved on a line of its own. Also reads the "token=..."
# format older versions wrote, so an existing token file keeps working.
sub read_token {
    open(my $fh, '<', $config{token_file}) or return;
    my $token;
    while (my $line = <$fh>) {
        $line =~ s/\r?\n$//;
        next if $line =~ /^#/ || $line !~ /\S/;
        ($token = $line) =~ s/^token=//;
        last;
    }
    close $fh;
    return (defined($token) && length($token)) ? substr($token, 0, 512) : undef;
}

# Write to a temporary file and rename it into place, so a concurrent run
# never reads a partly written token. The token is a live rCell session,
# so only the owner can read the file. Failing to save it isn't fatal: the
# next run just logs in again.
sub write_token {
    my ($token) = @_;
    my $file = $config{token_file};
    my $tmp = "$file.$$";

    unlink $tmp;
    my $fh;
    if (!sysopen($fh, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600)) {  ## no critic (ProhibitBitwiseOperators)
        warn "Can't save token to $file ($!)\n";
        return;
    }
    print $fh "$token\n";
    close $fh;

    if (!rename($tmp, $file)) {
        warn "Can't save token to $file ($!)\n";
        unlink $tmp;
    }
    return;
}

