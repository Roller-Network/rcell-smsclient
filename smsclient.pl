#!/usr/bin/perl
#
#    SMS client for the Multicom MultiConnect rCell 100
#    https://github.com/WillCodeForCats/rcell-smsclient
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
    https://github.com/WillCodeForCats/rcell-smsclient
EOF
exit;

}

my $configFile = $options{'c'} // "/etc/rcell-smsclient.conf";
if (defined($options{'c'}) || -e $configFile) {
    load_config($configFile, \%config);
}

my $smshost       = $config{host};
my $rcelluser     = $config{username};
my $rcellpassword = $config{password};

my $ua = LWP::UserAgent->new();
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

my $sms = REST::Client->new({ useragent => $ua });
$sms->setHost($smshost);
my $json = JSON->new->allow_nonref;

# get token
my $token = read_token() // '';

# check token
$sms->GET("/api/whoami?token=$token");

if ($sms->responseCode() eq '500' ){
    print Dumper($sms) if $doDebug;
    die $sms->responseContent();
}

# anything other than a 200 means we need to log in
if ($sms->responseCode() ne '200' ){
    # log in
    print "Logging in..." if $doDebug;
    $sms->GET("/api/login?username=$rcelluser&password=$rcellpassword");

    # force logout
    if ($sms->responseCode() eq '409') {
        print " forcing logout..." if $doDebug;
        $sms->GET("/api/logout?username=$rcelluser&password=$rcellpassword");
        $sms->GET("/api/login?username=$rcelluser&password=$rcellpassword");
    }
    print " ok!\n" if $doDebug;
    print Dumper($sms) if $doDebug;

    # save token to file
    my $resp = $json->decode( $sms->responseContent() );
    $token = $resp->{result}->{token};
    write_token($token) if $token;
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
my $retries = 0;
do {
    $sms->POST(
            "/api/sms/outbox?token=$token",
            $smsJson,
            {'Content-type' => 'application/json'}
            );
    if ($sms->responseCode() ne '200') {
        $retries++;
        sleep 2;
    }
    else {
        $retries = 6;
    }
} while ($retries < 5);

print $sms->responseContent() if $doDebug;

exit;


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

