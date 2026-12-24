# rcell-smsclient

SMS client for the Multicom MultiConnect rCell 100

Usage: smsclient.pl [-c config] -p number

    Takes SMS content on standard input and sends on EOF

    Required options:
    -p  Phone number to send SMS to

    Other options:
    -c  Config file (default /etc/rcell-smsclient.conf)
    -v  Verbose mode
    -h  Show this help message

    Example:
    echo "test message" | smsclient.pl -p 9995550100

    Developed for the Multicom MultiConnect rCell 100
    https://github.com/Roller-Network/rcell-smsclient

## Configuration

Settings are read from `/etc/rcell-smsclient.conf`, or the file given with
`-c`. Copy `rcell-smsclient.conf.example` there and set `host`, `username`
and `password`. The file holds the rCell password, so make it readable only
by the user that runs smsclient.

The file is INI format, read with Config::IniFiles, and settings go in the
`[rcell]` section:

    [rcell]
    host = https://rcell.example.net
    username = smsclient
    password = changeme

Values are used exactly as written, so don't quote them, and put comments
(`#` or `;`) on their own lines. An unknown section or setting, or one set
twice, is an error.

| Setting        | Default              | Meaning                            |
| -------------- | -------------------- | ---------------------------------- |
| `host`         | `https://rcell`      | URL of your rCell                  |
| `username`     | `rcelluser`          | API user that submits messages     |
| `password`     | `rcellpassword`      | Password for `username`            |
| `ssl_verify`   | `0`                  | Verify the rCell's certificate     |
| `ssl_ca_file`  | (none)               | CA file used when `ssl_verify = 1` |
| `token_file`   | `/tmp/smsclient.dat` | Where the login token is saved     |
| `retries`      | `5`                  | Attempts to send a message         |
| `retry_delay`  | `2`                  | Seconds between attempts           |
| `http_timeout` | `15`                 | Seconds to wait for the rCell      |

Certificate checks are off by default because the rCell ships with a
self-signed certificate.

## Exit status

smsclient exits 0 once the rCell accepts the message. It exits 1, with the
reason on standard error, if the message wasn't sent: the rCell couldn't be
reached, login failed, the rCell rejected the message, or every attempt
failed. A rejected or stale login token (HTTP 401 or 403) is replaced by
logging in again once. Other 4xx responses are not retried, since the rCell
won't accept the message however often it's sent; 408 and 429 are.

Requires Perl with REST::Client, LWP::UserAgent, LWP::Protocol::https,
IO::Socket::SSL, JSON and Config::IniFiles (on Debian or Ubuntu:
`librest-client-perl libwww-perl liblwp-protocol-https-perl
libio-socket-ssl-perl libjson-perl libconfig-inifiles-perl`).

## MultiConnect® rCell 100 Series

<https://www.multitech.com/brands/multiconnect-rcell-100-series>
