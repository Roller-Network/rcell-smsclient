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
    https://github.com/WillCodeForCats/rcell-smsclient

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

| Setting       | Default              | Meaning                            |
| ------------- | -------------------- | ---------------------------------- |
| `host`        | `https://rcell`      | URL of your rCell                  |
| `username`    | `rcelluser`          | API user that submits messages     |
| `password`    | `rcellpassword`      | Password for `username`            |
| `ssl_verify`  | `0`                  | Verify the rCell's certificate     |
| `ssl_ca_file` | (none)               | CA file used when `ssl_verify = 1` |
| `token_file`  | `/tmp/smsclient.dat` | Where the login token is saved     |

Certificate checks are off by default because the rCell ships with a
self-signed certificate.

Requires Perl with REST::Client, LWP::UserAgent, LWP::Protocol::https,
IO::Socket::SSL, JSON and Config::IniFiles (on Debian or Ubuntu:
`librest-client-perl libwww-perl liblwp-protocol-https-perl
libio-socket-ssl-perl libjson-perl libconfig-inifiles-perl`).

## MultiConnect® rCell 100 Series

<https://www.multitech.com/brands/multiconnect-rcell-100-series>
