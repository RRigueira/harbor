#!/bin/sh
# Prints the SHA-1 of the signing certificate to use for team $1: its Apple Development
# certificate if installed, else any certificate named after the team, else nothing.
team=$1
identities=$(security find-identity -v -p codesigning)
certificates=$(security find-certificate -a -Z -p -c "Apple Development")
for hash in $(printf '%s\n' "$identities" | awk '/"Apple Development:/ { print $2 }'); do
    if printf '%s\n' "$certificates" |
        awk -v hash="$hash" '/^SHA-1 hash:/ { found = ($3 == hash) } found && /BEGIN CERT/ { pem = 1 } pem { print } /END CERT/ { pem = 0 }' |
        openssl x509 -noout -subject 2>/dev/null | grep -Eq "OU *= *$team"; then
        echo "$hash"
        exit 0
    fi
done
printf '%s\n' "$identities" | grep "($team)\"" | head -1 | awk '{ print $2 }'
