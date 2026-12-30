#!/usr/bin/env bash
# Makes a private HTTPS certificate for Quill's "Fully Local" install mode.
# Run by the Makefile on every build, so each build gets a new root and key.
set -euo pipefail
command -v openssl >/dev/null || { echo "openssl not found. In MSYS2 run: pacman -S openssl"; exit 1; }
OUT="${1:?usage: make-local-cert.sh OUTPUT_DIR [A|B]}"
KIND="${2:-A}"
# A only covers this device. B has no limits and a short life, to compare against A.
if [ "$KIND" = B ]; then
  DAYS=90; LIMITS=""
else
  DAYS=800; LIMITS="nameConstraints = critical,permitted;DNS:localhost,permitted;IP:127.0.0.1/255.255.255.255"
fi
[ -e "$OUT" ] && { echo "$OUT already exists. Move or delete it first."; exit 1; }
umask 077
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir "$OUT"

# Config files rather than -subj, because MSYS2 rewrites arguments starting with "/"
cat > "$TMP/ca.cnf" <<C
[req]
prompt = no
distinguished_name = dn
x509_extensions = ext
[dn]
CN = Quill Root $KIND
[ext]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
$LIMITS
C
cat > "$TMP/leaf.cnf" <<C
[req]
prompt = no
distinguished_name = dn
[dn]
CN = localhost
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
C

openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DAYS" -config "$TMP/ca.cnf" \
  -keyout "$TMP/ca.key" -out "$OUT/QuillRoot.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -sha256 -config "$TMP/leaf.cnf" \
  -keyout "$OUT/server.pem" -out "$TMP/leaf.csr" 2>/dev/null
openssl x509 -req -sha256 -days "$((DAYS - 1))" -in "$TMP/leaf.csr" -CA "$OUT/QuillRoot.crt" -CAkey "$TMP/ca.key" \
  -set_serial "0x$(openssl rand -hex 15)" -extfile "$TMP/leaf.cnf" -extensions ext -out "$OUT/server.crt" 2>/dev/null
printf 'localhost' > "$OUT/commonName.txt"

openssl verify -CAfile "$OUT/QuillRoot.crt" "$OUT/server.crt"
# The root's own key is deleted on exit, so nothing else can ever be signed with it.
echo "Done. Files are in $OUT (keep server.pem private)."
