#!/usr/bin/perl
use strict;
use warnings;
use JSON::PP;

binmode(STDIN);
binmode(STDOUT);
$| = 1;
my $origin = $ARGV[0] // "";
while (read(STDIN, my $header, 4) == 4) {
    my $length = unpack("L", $header);
    read(STDIN, my $body, $length);
    my $reply = encode_json({ text => "pong", echo => decode_json($body), origin => $origin });
    print pack("L", length($reply)) . $reply;
}
