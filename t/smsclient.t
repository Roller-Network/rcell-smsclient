#!/usr/bin/perl
# Tests for smsclient.pl. The rCell is replaced by the stub REST::Client and
# LWP::UserAgent in t/lib, so no network access is needed; JSON and
# Config::IniFiles must be installed. Every run uses its own config and token file, so the real
# /etc/rcell-smsclient.conf and /tmp/smsclient.dat are never touched.
# Run from the repository root: prove -v t/

use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use JSON;
use Time::HiRes qw(time);
use Test::More;

my $script = "$FindBin::RealBin/../smsclient.pl";
my $stubs  = "$FindBin::RealBin/lib";
my $dir    = tempdir(CLEANUP => 1);
my $json   = JSON->new;
my $run    = 0;

# Run smsclient.pl with the stubs. Options:
#   args   => [...]      command-line arguments
#   stdin  => '...'      message text
#   config => '...'      config file contents; passed with -c. Unless the
#                        config sets them or has no [rcell] section,
#                        token_file is set to a per-run file and
#                        retry_delay to 0 so tests run quickly.
#   env    => {...}      STUB_* response codes
#   token  => '...'      token already saved from an earlier run, in the
#                        old "token=..." format
# Returns { exit, out, err, calls => [[method, args...], ...], token_file }
sub run_client {
    my (%o) = @_;
    $run++;
    my $base  = "$dir/run$run";
    my $log   = "$base.log";
    my $token = "$base.token";

    my @args = @{ $o{args} // [] };
    if (defined $o{config}) {
        my $config = $o{config};
        if ($config =~ /^\[rcell\]/m && $config !~ /^\s*token_file\b/m) {
            $config =~ s/^\[rcell\]\n/[rcell]\ntoken_file = $token\n/m;
        }
        if ($config =~ /^\[rcell\]/m && $config !~ /^\s*retry_delay\b/m) {
            $config =~ s/^\[rcell\]\n/[rcell]\nretry_delay = 0\n/m;
        }
        write_file("$base.conf", $config);
        unshift @args, '-c', "$base.conf";
    }
    if (defined $o{token}) {
        write_file($token, "# DO NOT ALTER THIS FILE!\ntoken=$o{token}\n");
    }
    write_file("$base.in", $o{stdin} // '');
    write_file($log, '');

    my $pid = fork() // die "fork failed: $!";
    if (!$pid) {
        delete @ENV{ grep { /^STUB_/ } keys %ENV };
        %ENV = (%ENV, %{ $o{env} // {} }, STUB_LOG => $log);
        open(STDIN,  '<', "$base.in")  or die $!;
        open(STDOUT, '>', "$base.out") or die $!;
        open(STDERR, '>', "$base.err") or die $!;
        exec($^X, "-I$stubs", $script, @args) or die "exec failed: $!";
    }
    waitpid($pid, 0);

    return {
        exit       => $? >> 8,
        out        => read_file("$base.out"),
        err        => read_file("$base.err"),
        calls      => [ map { [ split /\t/ ] } split /\n/, read_file($log) ],
        token_file => $token,
    };
}

sub write_file {
    my ($path, $data) = @_;
    open(my $fh, '>', $path) or die "Can't write $path ($!)";
    print $fh $data;
    close $fh;
    return;
}

sub read_file {
    my ($path) = @_;
    open(my $fh, '<', $path) or return '';
    local $/;
    my $data = <$fh>;
    close $fh;
    return $data // '';
}

# calls of one method, e.g. calls_of($r, 'GET')
sub calls_of {
    my ($r, $method) = @_;
    return grep { $_->[0] eq $method } @{ $r->{calls} };
}

# requests that would reach the rCell (not user agent setup)
sub rcell_requests {
    my ($r) = @_;
    return grep { $_->[0] =~ /^(?:setHost|GET|POST)$/ } @{ $r->{calls} };
}

sub posted_messages {
    my ($r) = @_;
    return map { $json->decode($_->[2]) } calls_of($r, 'POST');
}

my $config = <<'EOF';
; test rCell
[rcell]
host = http://rcell.example

# comment lines are ignored
username = alice
password = s3cr;et
EOF

#
# command line
#

{
    my $r = run_client(args => ['-h']);
    is($r->{exit}, 0, '-h exits 0');
    like($r->{out}, qr/^Usage: smsclient\.pl \[-c config\] -p number$/m, '-h prints usage');
    like($r->{out}, qr/^\s+-c\s+Config file/m, 'usage documents -c');
    is(scalar(rcell_requests($r)), 0, '-h does not contact the rCell');
}

{
    my $r = run_client(config => $config, stdin => "hi\n");
    like($r->{out}, qr/Usage:/, 'usage shown when -p is missing');
    is(scalar(rcell_requests($r)), 0, 'missing -p does not contact the rCell');
}

for my $number ('555123456', '55512345678', '555-123-4567', 'abcdefghij') {
    my $r = run_client(config => $config, args => ['-p', $number], stdin => "hi\n");
    isnt($r->{exit}, 0, "invalid number '$number' is an error");
    like($r->{err}, qr/Invalid format for phone number/, "invalid number '$number' reported");
    is(scalar(rcell_requests($r)), 0, "invalid number '$number' does not contact the rCell");
}

#
# config file
#

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 0, 'send with a config file exits 0');
    my ($host) = calls_of($r, 'setHost');
    is($host->[1], 'http://rcell.example', 'host comes from the config file');
    my ($login) = grep { $_->[1] =~ m{^/api/login} } calls_of($r, 'GET');
    is($login->[1], '/api/login?username=alice&password=s3cr;et',
        'username and password come from the config file, taken literally');
}

{
    my $r = run_client(config => "[rcell]\n", args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 0, 'settings left out use the defaults');
    my ($host) = calls_of($r, 'setHost');
    is($host->[1], 'https://rcell', 'default host');
    my ($login) = grep { $_->[1] =~ m{^/api/login} } calls_of($r, 'GET');
    is($login->[1], '/api/login?username=rcelluser&password=rcellpassword',
        'default username and password');
}

{
    my $r = run_client(config => "[rcell]\nhost = http://x\nbogus = 1\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'unknown setting is an error');
    like($r->{err}, qr/unknown setting 'bogus' in \[rcell\]/, 'unknown setting reported');
    is(scalar(rcell_requests($r)), 0, 'unknown setting does not contact the rCell');
}

{
    my $r = run_client(config => "[rcell]\nhost = http://x\n[other]\nkey = 1\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'unknown section is an error');
    like($r->{err}, qr/unknown section \[other\]/, 'unknown section reported');
}

{
    my $r = run_client(config => "[rcell]\nhost = http://a\nhost = http://b\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'setting given twice is an error');
    like($r->{err}, qr/'host' is set more than once/, 'setting given twice reported');
    is(scalar(rcell_requests($r)), 0, 'setting given twice does not contact the rCell');
}

{
    my $r = run_client(config => "host = http://x\n", args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'setting outside [rcell] is an error');
    like($r->{err}, qr/parameter found outside a section/, 'setting outside a section reported');
}

{
    my $r = run_client(config => "[rcell]\nhost http://x\n", args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'malformed line is an error');
    like($r->{err}, qr/Line \d+ in file .* is malformed:\s+host http:\/\/x/,
        'malformed line reported with its line number');
}

{
    my $r = run_client(args => ['-c', "$dir/missing.conf", '-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, 'missing -c file is an error');
    like($r->{err}, qr/Can't open \Q$dir\E\/missing\.conf/, 'missing -c file reported');
    is(scalar(rcell_requests($r)), 0, 'missing -c file does not contact the rCell');
}

#
# SSL options
#

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => "hi\n");
    my @ssl = map { $_->[1] } calls_of($r, 'ssl_opts');
    is_deeply(\@ssl, ['SSL_verify_mode=0 verify_hostname=0'],
        'certificate checks off by default');
    my ($new) = calls_of($r, 'new');
    is($new->[1], 'LWP::UserAgent', 'REST::Client uses the configured user agent');
}

{
    my $r = run_client(config => "${config}ssl_verify = 1\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    my @ssl = map { $_->[1] } calls_of($r, 'ssl_opts');
    is_deeply(\@ssl, ['SSL_verify_mode=1 verify_hostname=1'],
        'ssl_verify = 1 turns certificate checks on');
}

{
    my $r = run_client(config => "${config}ssl_verify = 1\nssl_ca_file = /etc/ssl/rcell.pem\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    my @ssl = map { $_->[1] } calls_of($r, 'ssl_opts');
    is_deeply(\@ssl, ['SSL_verify_mode=1 verify_hostname=1', 'SSL_ca_file=/etc/ssl/rcell.pem'],
        'ssl_ca_file is used when verifying');
}

#
# login and token handling
#

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => "hi\n");
    is(read_file($r->{token_file}), "NEWTOKEN\n", 'token saved to token_file after login');
    my ($post) = calls_of($r, 'POST');
    is($post->[1], '/api/sms/outbox?token=NEWTOKEN', 'message sent with the new token');
}

{
    my $r = run_client(config => $config, token => 'SAVED', env => { STUB_WHOAMI => 200 },
        args => ['-p', '5551234567'], stdin => "hi\n");
    my @gets = map { $_->[1] } calls_of($r, 'GET');
    is_deeply(\@gets, ['/api/whoami?token=SAVED'], 'valid saved token skips login');
    my ($post) = calls_of($r, 'POST');
    is($post->[1], '/api/sms/outbox?token=SAVED', 'message sent with the saved token');
}

{
    my $token = "$dir/bare.token";
    write_file($token, "BARE\n");
    my $r = run_client(config => "[rcell]\ntoken_file = $token\n", env => { STUB_WHOAMI => 200 },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is_deeply([ map { $_->[1] } calls_of($r, 'GET') ], ['/api/whoami?token=BARE'],
        'token saved on a line of its own is read');
}

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => "hi\n");
    my $mode = (stat($r->{token_file}))[2] % oct(1000);    # permission bits
    is(sprintf('%04o', $mode), '0600', 'token file readable only by its owner');
    ok(!-e "$r->{token_file}.lock", 'no lock file left beside the token file');
    my @left = grep { /^\Q$r->{token_file}\E\./ } glob("$dir/*");
    is_deeply(\@left, [], 'no temporary token files left behind');
}

{
    my $r = run_client(config => "${config}token_file = $dir/no-such-dir/token\n",
        args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 0, 'token that cannot be saved does not stop the send');
    like($r->{err}, qr/Can't save token to \Q$dir\E\/no-such-dir\/token/, 'failure to save the token reported');
    is(scalar(calls_of($r, 'POST')), 1, 'message sent even though the token was not saved');
}

{
    my $r = run_client(config => $config, token => 'STALE', env => { STUB_LOGIN => '409,200' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    my @gets = map { $_->[1] } calls_of($r, 'GET');
    is_deeply(\@gets, [
        '/api/whoami?token=STALE',
        '/api/login?username=alice&password=s3cr;et',
        '/api/logout?username=alice&password=s3cr;et',
        '/api/login?username=alice&password=s3cr;et',
    ], 'login conflict (409) forces a logout and logs in again');
    is(read_file($r->{token_file}), "NEWTOKEN\n", 'old-format token replaced after forced logout');
}

{
    my $r = run_client(config => $config, env => { STUB_WHOAMI => 500 },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 1, 'rCell error (500) on token check exits 1');
    like($r->{err}, qr/rCell error checking the login token \(HTTP 500\)/,
        'rCell error on token check reported');
    is(scalar(calls_of($r, 'POST')), 0, 'nothing sent after a 500 on token check');
}

#
# message handling
#

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'],
        stdin => "line one\r\nline two\n");
    my ($msg) = posted_messages($r);
    is_deeply($msg, { recipients => ['5551234567'], message => 'line one line two ' },
        'lines joined with spaces, recipient set');
    my ($post) = calls_of($r, 'POST');
    is($post->[3], 'application/json', 'posted as JSON');
}

{
    my $long = join('', map { chr(ord('a') + $_ % 26) } 0 .. 199);
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => $long);
    my ($msg) = posted_messages($r);
    is($msg->{message}, substr($long, 0, 160), 'message truncated to 160 characters');
}

{
    my $r = run_client(config => $config, env => { STUB_POST => '500,200' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 2, 'failed send is retried until it succeeds');
    is($r->{exit}, 0, 'exit 0 after a successful retry');
}

{
    my $r = run_client(config => $config, env => { STUB_POST => '500' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 5, 'gives up after 5 failed sends');
    is($r->{exit}, 1, 'exit 1 when the message could not be sent');
    like($r->{err}, qr/rCell did not accept the message after 5 attempts \(HTTP 500\)/,
        'failure to send reported');
}

#
# rCell errors
#

{
    my $r = run_client(config => "${config}retries = 2\n", env => { STUB_POST => '500' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 2, 'retries setting limits the attempts');
}

{
    my $start = time();
    run_client(config => "${config}retries = 2\nretry_delay = 1\n", env => { STUB_POST => '500' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    my $elapsed = time() - $start;
    cmp_ok($elapsed, '>=', 1, 'retry_delay waits between attempts');
    cmp_ok($elapsed, '<', 2, 'no wait after the last attempt');
}

for my $code (401, 403) {
    my $r = run_client(config => $config, token => 'GOOD', env => {
            STUB_WHOAMI => 200, STUB_POST => "$code,200" },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 0, "token rejected while sending ($code): message still sent");
    is_deeply([ map { $_->[1] } calls_of($r, 'POST') ], [
        '/api/sms/outbox?token=GOOD',
        '/api/sms/outbox?token=NEWTOKEN',
    ], "token rejected while sending ($code): logs in again and resends");
    like(read_file($r->{token_file}), qr/NEWTOKEN/, "token rejected while sending ($code): new token saved");
}

{
    my $r = run_client(config => "${config}retries = 1\n", env => { STUB_POST => '401,401' },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 2, 'logs in again only once per message');
    is($r->{exit}, 1, 'token rejected after logging in again: exit 1');
}

for my $code (400, 404, 413) {
    my $r = run_client(config => $config, env => { STUB_POST => $code },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 1, "rejected message ($code) is not retried");
    is($r->{exit}, 1, "rejected message ($code): exit 1");
    like($r->{err}, qr/rCell rejected the message \(HTTP $code\)/, "rejected message ($code) reported");
}

for my $code (408, 429) {
    my $r = run_client(config => $config, env => { STUB_POST => "$code,200" },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is(scalar(calls_of($r, 'POST')), 2, "temporary refusal ($code) is retried");
    is($r->{exit}, 0, "temporary refusal ($code): sent on retry");
}

{
    my $r = run_client(config => $config, env => { STUB_LOGIN => 500 },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 1, 'login failure: exit 1');
    like($r->{err}, qr/rCell login failed \(HTTP 500\)/, 'login failure reported');
    is(scalar(calls_of($r, 'POST')), 0, 'login failure: nothing sent');
}

for my $body ('{"result":{}}', 'not json', '[]') {
    my $r = run_client(config => $config, env => { STUB_LOGIN_BODY => $body },
        args => ['-p', '5551234567'], stdin => "hi\n");
    is($r->{exit}, 1, "login without a token ($body): exit 1");
    like($r->{err}, qr/rCell login failed \(HTTP 200\)/, "login without a token ($body) reported");
    is(scalar(calls_of($r, 'POST')), 0, "login without a token ($body): nothing sent");
}

{
    my $r = run_client(config => $config, args => ['-p', '5551234567'], stdin => "hi\n");
    my ($ua) = calls_of($r, 'ua_new');
    is($ua->[1], 'timeout=15', 'HTTP timeout defaults to 15 seconds');
    $r = run_client(config => "${config}http_timeout = 30\n", args => ['-p', '5551234567'], stdin => "hi\n");
    ($ua) = calls_of($r, 'ua_new');
    is($ua->[1], 'timeout=30', 'http_timeout setting is used');
}

for my $bad ('retries = 0', 'retries = two', 'http_timeout = 0', 'retry_delay = -1', 'retry_delay = 1.5') {
    my $r = run_client(config => "${config}$bad\n", args => ['-p', '5551234567'], stdin => "hi\n");
    isnt($r->{exit}, 0, "invalid setting '$bad' is an error");
    like($r->{err}, qr/must be a whole number/, "invalid setting '$bad' reported");
    is(scalar(rcell_requests($r)), 0, "invalid setting '$bad' does not contact the rCell");
}

done_testing();
