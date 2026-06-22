#!/bin/bash
# jenkins_wif_backup_upload.sh
#
# Keyless backup upload to Google Cloud Storage using Keycloak + Workload
# Identity Federation. No Google service-account JSON key is used or stored.
#
# Intended to run inside a Jenkins pipeline step, with KC_CLIENT_ID,
# KC_CLIENT_SECRET, KC_TOKEN_URL, WIF_CONFIG_PATH, GCS_BUCKET, and
# BACKUP_FILE injected via Jenkins Credentials bindings.
#
# Required environment variables:
#   KC_TOKEN_URL      e.g. https://idam.example.com/realms/jenkins/protocol/openid-connect/token
#   KC_CLIENT_ID       e.g. jenkins-gcp
#   KC_CLIENT_SECRET   Keycloak client secret (inject via Jenkins credentials, never hardcode)
#   WIF_CONFIG_PATH    Path to the WIF credential config JSON (see configs/wif-provider-config.json.example)
#   GCS_BUCKET         Destination bucket, e.g. gs://my-backup-bucket
#   BACKUP_FILE        Path to the local backup file to upload

set -euo pipefail

: "${KC_TOKEN_URL:?KC_TOKEN_URL is required}"
: "${KC_CLIENT_ID:?KC_CLIENT_ID is required}"
: "${KC_CLIENT_SECRET:?KC_CLIENT_SECRET is required}"
: "${WIF_CONFIG_PATH:?WIF_CONFIG_PATH is required}"
: "${GCS_BUCKET:?GCS_BUCKET is required}"
: "${BACKUP_FILE:?BACKUP_FILE is required}"

TOKEN_FILE="/tmp/keycloak-token.txt"

cleanup() {
  # Never leave the token sitting on disk after the job finishes
  rm -f "$TOKEN_FILE"
}
trap cleanup EXIT

echo "[1/4] Requesting token from Keycloak..."
curl -s -X POST "$KC_TOKEN_URL" \
  -d "client_id=${KC_CLIENT_ID}" \
  -d "client_secret=${KC_CLIENT_SECRET}" \
  -d "grant_type=client_credentials" \
  | python3 -c "import sys, json; print(json.load(sys.stdin)['access_token'])" \
  > "$TOKEN_FILE"

if [ ! -s "$TOKEN_FILE" ]; then
  echo "ERROR: failed to obtain Keycloak token" >&2
  exit 1
fi
echo "  ✓ Token acquired (expires shortly — used immediately below)"

echo "[2/4] Exchanging Keycloak token for short-lived GCP credentials via WIF..."
gcloud auth login --cred-file="$WIF_CONFIG_PATH" --quiet

echo "[3/4] Verifying active identity..."
gcloud auth list --filter=status:ACTIVE --format="value(account)"

echo "[4/4] Uploading backup to Cloud Storage..."
# Use a unique, timestamped filename — overwriting existing objects
# requires delete permissions the upload-only service account doesn't have.
TIMESTAMPED_NAME="$(basename "$BACKUP_FILE" .zip)_$(date +%Y%m%d_%H%M%S).zip"

gcloud storage cp "$BACKUP_FILE" "${GCS_BUCKET}/${TIMESTAMPED_NAME}"

echo ""
echo "=== Upload complete ==="
echo "  Uploaded as: ${GCS_BUCKET}/${TIMESTAMPED_NAME}"
echo "  No long-lived Google credentials were used or stored on this server."
