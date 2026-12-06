#!/usr/bin/env bash
set -euo pipefail
umask 077
pki="$HOME/.local/share/site-a-pki"
mkdir -p "$pki"
cd "$pki"
if [[ ! -f ca.key && ! -f ca.crt ]]; then
  openssl req -x509 -newkey rsa:3072 -nodes -days 365 -sha256 -keyout ca.key -out ca.crt -subj '/CN=Site A Lab CA' -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign'
fi
[[ -f ca.key && -f ca.crt ]] || { echo 'Incomplete CA: inspect PKI directory'; exit 1; }
openssl req -new -newkey rsa:2048 -nodes -keyout student.key -out student.csr -subj '/CN=student.lab.test'
printf 'subjectAltName=DNS:student.lab.test
extendedKeyUsage=serverAuth
keyUsage=digitalSignature,keyEncipherment
' > student.ext
openssl x509 -req -in student.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out student.crt -days 90 -sha256 -extfile student.ext
cat student.crt student.key > student.pem
printf 'CA certificate (trust on client only): %s/ca.crt
' "$pki"
