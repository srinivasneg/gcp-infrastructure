#!/bin/bash
# rekey_godaddy_csr.sh — Generate a CSR + private key for GoDaddy SSL rekey
#
# Use this when you need to "rekey" a GoDaddy SSL certificate so that you
# control the private key (required before it can be used on a GCP Load
# Balancer). See docs/02-godaddy-ssl-on-gcp-lb.md for the full process.
#
# Usage:
#   bash rekey_godaddy_csr.sh yourdomain.com

set -e

DOMAIN="${1:?Usage: $0 <domain>}"
KEY_FILE="${DOMAIN}.key"
CSR_FILE="${DOMAIN}.csr"

echo "=== Generating CSR + Private Key for: $DOMAIN ==="
echo ""
echo "You will be prompted for certificate details."
echo "IMPORTANT: Common Name must be exactly: $DOMAIN (or www.$DOMAIN)"
echo ""

openssl req -new -newkey rsa:2048 -nodes \
  -keyout "$KEY_FILE" \
  -out "$CSR_FILE"

echo ""
echo "=== Files generated ==="
echo "  Private key (KEEP SECURE, upload to GCP later): $KEY_FILE"
echo "  CSR (submit to GoDaddy 'Rekey & Manage'):        $CSR_FILE"
echo ""
echo "Next steps:"
echo "  1. Log into GoDaddy → SSL Certificates → find your cert → 'Rekey & Manage'"
echo "  2. Paste the contents of $CSR_FILE"
echo "  3. Wait for reissue, download yourdomain.crt + gd_bundle-g2.crt"
echo "  4. Run: cat ${DOMAIN}.crt gd_bundle-g2.crt > fullchain.pem"
echo "  5. Upload fullchain.pem + ${KEY_FILE} to your GCP Load Balancer frontend"
echo ""
echo "CSR contents (for reference):"
echo "─────────────────────────────"
cat "$CSR_FILE"
