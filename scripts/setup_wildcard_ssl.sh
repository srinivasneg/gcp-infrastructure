#!/bin/bash
# setup_wildcard_ssl.sh — Automate wildcard SSL + Load Balancer setup on GCP
#
# Walks through: DNS authorization, certificate creation, certificate map,
# backend bucket, URL map, HTTPS proxy, static IP, and forwarding rule.
#
# Usage:
#   bash setup_wildcard_ssl.sh <domain> <bucket-name>
#
# Example:
#   bash setup_wildcard_ssl.sh example.com my-static-site-bucket
#
# Requires: gcloud CLI authenticated with appropriate permissions.

set -e

DOMAIN="${1:?Usage: $0 <domain> <bucket-name>}"
BUCKET="${2:?Usage: $0 <domain> <bucket-name>}"

DNS_AUTH="${DOMAIN//./-}-dns-auth"
CERT_NAME="${DOMAIN//./-}-wildcard-cert"
CERT_MAP="${DOMAIN//./-}-cert-map"
BACKEND_BUCKET="${DOMAIN//./-}-backend-bucket"
URL_MAP="${DOMAIN//./-}-url-map"
HTTPS_PROXY="${DOMAIN//./-}-https-proxy"
STATIC_IP="${DOMAIN//./-}-static-ip"
FORWARDING_RULE="${DOMAIN//./-}-forwarding-rule"

echo "=== Wildcard SSL + Load Balancer Setup ==="
echo "Domain : $DOMAIN"
echo "Bucket : $BUCKET"
echo ""

echo "[1/9] Creating DNS authorization..."
gcloud certificate-manager dns-authorizations create "$DNS_AUTH" \
  --domain="$DOMAIN" 2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "  >>> ACTION REQUIRED <<<"
echo "  Add this CNAME record at your DNS registrar before continuing:"
gcloud certificate-manager dns-authorizations describe "$DNS_AUTH" \
  --format="value(dnsResourceRecord)"
echo ""
read -p "Press Enter once the CNAME has been added and has propagated... "

echo ""
echo "[2/9] Creating wildcard certificate (this may take a while to go ACTIVE)..."
gcloud certificate-manager certificates create "$CERT_NAME" \
  --domains="*.${DOMAIN},${DOMAIN}" \
  --dns-authorizations="$DNS_AUTH" 2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "[3/9] Creating certificate map..."
gcloud certificate-manager maps create "$CERT_MAP" 2>/dev/null || echo "  (already exists, continuing)"

gcloud certificate-manager maps entries create "root-entry-${DOMAIN//./-}" \
  --map="$CERT_MAP" --certificates="$CERT_NAME" --hostname="$DOMAIN" 2>/dev/null || true

gcloud certificate-manager maps entries create "wildcard-entry-${DOMAIN//./-}" \
  --map="$CERT_MAP" --certificates="$CERT_NAME" --hostname="*.${DOMAIN}" 2>/dev/null || true

echo ""
echo "[4/9] Creating storage bucket and enabling public read..."
gsutil mb -l us-central1 "gs://${BUCKET}" 2>/dev/null || echo "  (bucket already exists, continuing)"
gsutil iam ch allUsers:objectViewer "gs://${BUCKET}"

echo ""
echo "[5/9] Creating backend bucket..."
gcloud compute backend-buckets create "$BACKEND_BUCKET" \
  --gcs-bucket-name="$BUCKET" 2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "[6/9] Creating URL map..."
gcloud compute url-maps create "$URL_MAP" \
  --default-backend-bucket="$BACKEND_BUCKET" 2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "[7/9] Creating target HTTPS proxy..."
gcloud compute target-https-proxies create "$HTTPS_PROXY" \
  --url-map="$URL_MAP" --certificate-map="$CERT_MAP" 2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "[8/9] Reserving static IP..."
gcloud compute addresses create "$STATIC_IP" --global 2>/dev/null || echo "  (already exists, continuing)"
IP_ADDRESS=$(gcloud compute addresses describe "$STATIC_IP" --global --format="value(address)")

echo ""
echo "[9/9] Creating forwarding rule..."
gcloud compute forwarding-rules create "$FORWARDING_RULE" \
  --address="$STATIC_IP" --global --target-https-proxy="$HTTPS_PROXY" --ports=443 \
  2>/dev/null || echo "  (already exists, continuing)"

echo ""
echo "=== Setup complete ==="
echo ""
echo "Add these DNS records at your registrar:"
echo "  A    @    $IP_ADDRESS"
echo "  A    *    $IP_ADDRESS"
echo ""
echo "Verify with:"
echo "  gcloud certificate-manager certificates describe $CERT_NAME"
echo "  nslookup $DOMAIN"
