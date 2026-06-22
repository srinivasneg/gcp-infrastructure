# Keyless CI/CD: Jenkins + Keycloak + Google Workload Identity Federation

A production runbook for eliminating long-lived Google service-account JSON keys from a CI/CD pipeline, replacing them with short-lived, federated authentication via **Workload Identity Federation (WIF)** and a self-hosted **Keycloak** identity provider.

---

## The Problem: Static Service Account Keys

The original Jenkins backup job authenticated to Google Cloud using a service-account JSON key stored on disk:

```bash
gcloud auth activate-service-account \
  --key-file=/var/lib/jenkins/service_accounts/devops.json

gsutil cp backup.zip gs://bucket-name/
```

```
Jenkins Server
    │
    ▼
Service Account JSON Key File (on disk, never expires)
    │
    ▼
gcloud auth activate-service-account
    │
    ▼
Google Cloud Storage Upload
```

### Why This Is a Real Risk

| Risk | Detail |
|------|--------|
| **Long-lived credentials** | The key never expires and can be copied and reused from anywhere in the world. |
| **Server compromise = permanent breach** | If Jenkins is compromised, the key can be stolen and used outside the organization indefinitely — even after the server is shut down. |
| **Operational overhead** | Rotating the key means updating Jenkins jobs, deleting old keys, and redistributing new ones — risk of an outage on every rotation. |
| **Against modern security guidance** | Google's own recommendation is to avoid service-account JSON keys wherever possible, in favor of short-lived, federated credentials. |

---

## The Target Architecture

```
Jenkins (On-Prem VM)
        │
        ▼
Keycloak OIDC Authentication        ← Jenkins authenticates to Keycloak, not Google
        │
        ▼
Google Workload Identity Federation ← Google validates the Keycloak token
        │
        ▼
Temporary GCP Access Token          ← short-lived, auto-expiring
        │
        ▼
Google Cloud Storage Upload
```

No Google credentials of any kind are stored on the Jenkins server. The only secret Jenkins holds is a Keycloak client secret — which only grants access to Keycloak, not directly to Google.

---

## Part 1 — Google Cloud Setup

### 1.1 Create a Dedicated Service Account

Isolate permissions to exactly what this job needs — nothing more.

```bash
gcloud iam service-accounts create jenkins-gitbackup \
  --display-name="Jenkins Backup Uploader" \
  --project=devops-353405
```

Resulting identity: `jenkins-gitbackup@devops-353405.iam.gserviceaccount.com`

Grant it only the permissions it needs (e.g., object creation on a specific bucket) — avoid broad roles like `Storage Admin` project-wide.

### 1.2 Create a Workload Identity Pool

**Console path:** IAM & Admin → Workload Identity Federation → Create Pool

```bash
gcloud iam workload-identity-pools create jenkins \
  --location="global" \
  --display-name="Jenkins WIF Pool"
```

This pool will trust external identities issued by Keycloak.

### 1.3 Create the OIDC Provider

```bash
gcloud iam workload-identity-pools providers create-oidc keycloak-provider \
  --location="global" \
  --workload-identity-pool="jenkins" \
  --issuer-uri="https://idam.example.com/realms/jenkins" \
  --attribute-mapping="google.subject=assertion.sub" \
  --allowed-audiences="jenkins-gcp,account"
```

| Setting | Value |
|---------|-------|
| Provider Name | `keycloak-provider` |
| Issuer URL | `https://idam.example.com/realms/jenkins` |

### 1.4 Audience Configuration — A Common Gotcha

During testing, Google rejected Keycloak tokens with this error:

```
The audience in ID Token [account] does not match expected audience
```

**Cause:** Keycloak's default token audience is `"aud":"account"`, but the WIF provider was initially configured to expect `jenkins-gcp` only.

**Fix:** allow both audiences on the provider:

```
Allowed audiences:
  jenkins-gcp
  account
```

> If you control the Keycloak client's audience mapper, the cleaner long-term fix is to add a custom **audience mapper** in Keycloak that sets the audience to `jenkins-gcp` explicitly, rather than relying on Google to accept multiple audiences. See [Process Improvement Recommendations](#process-improvement-recommendations) below.

### 1.5 Attribute Mapping

Google needs to derive an identity from the incoming token:

| Google Attribute | OIDC Value |
|---|---|
| `google.subject` | `assertion.sub` |

This tells Google to use the Keycloak token's `sub` claim as the federated identity.

### 1.6 Grant Service Account Impersonation

Federated identities from the pool need explicit permission to impersonate the service account:

```bash
gcloud iam service-accounts add-iam-policy-binding \
  jenkins-gitbackup@devops-353405.iam.gserviceaccount.com \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/16559798453/locations/global/workloadIdentityPools/jenkins/*"
```

> This grants impersonation to **any** valid identity from the pool. For tighter security, scope the `principalSet` to a specific subject/attribute rather than the wildcard `*` — see [Process Improvement Recommendations](#process-improvement-recommendations).

---

## Part 2 — Keycloak Setup

### 2.1 Create an OIDC Client

In Keycloak, create a client: `jenkins-gcp`

### 2.2 Enable Service Accounts (Machine-to-Machine)

| Setting | Value |
|---|---|
| Client Authentication | Enabled |
| Service Accounts | Enabled |

This enables the `client_credentials` OAuth flow — machine-to-machine authentication with no human login involved.

### 2.3 Generate a Client Secret

Keycloak generates a client secret. **This is the only secret Jenkins will store** — and it only grants access to Keycloak, not Google directly. Even if leaked, the blast radius is limited to whatever Keycloak itself can do, and it can be rotated independently of Google.

---

## Part 3 — Jenkins Integration

### 3.1 Store Secrets in Jenkins Credentials Manager

Never hardcode secrets in job scripts. Store them as managed credentials:

| Credential | Type |
|---|---|
| `KC_SECRET` | Secret Text |
| `WIF_CONFIG` | Secret File |

This means secrets are masked in logs, centrally managed, access-controlled, and easy to rotate without editing job scripts.

### 3.2 Generate the WIF Credential Configuration File

Google requires a credential configuration file that tells `gcloud` how to exchange an external OIDC token for temporary Google credentials:

```bash
gcloud iam workload-identity-pools create-cred-config \
  projects/16559798453/locations/global/workloadIdentityPools/jenkins/providers/keycloak-provider \
  --service-account=jenkins-gitbackup@devops-353405.iam.gserviceaccount.com \
  --credential-source-file=/tmp/keycloak-token.txt \
  --output-file=wif-config.json
```

> This file contains **no secrets** — only federation metadata (pool, provider, service account, token file path). It's safe to store as a Jenkins "Secret File" credential, but even if exposed, it grants nothing on its own.

See [`configs/wif-provider-config.json.example`](../configs/wif-provider-config.json.example) for the file structure.

---

## Part 4 — Runtime Authentication Flow

```
Step 1   Jenkins runs the backup job (pg_dump, zip)
Step 2   Jenkins requests a token from Keycloak
            curl https://idam.example.com/realms/jenkins/protocol/openid-connect/token
            (sends client_id + client_secret)
Step 3   Keycloak validates credentials, returns a short-lived access_token
Step 4   Token is written to /tmp/keycloak-token.txt (runtime only, never persisted)
Step 5   gcloud reads the WIF credential config + the Keycloak token,
            contacts Google's Security Token Service
Step 6   Google validates: issuer URL, audience, signature, WIF provider rules
Step 7   Google exchanges the token for short-lived GCP credentials
Step 8   Jenkins uploads the backup:
            gcloud storage cp backup.zip gs://bucket/
```

At no point does a long-lived Google credential exist on the Jenkins server.

See [`scripts/jenkins_wif_backup_upload.sh`](../scripts/jenkins_wif_backup_upload.sh) for the full implementation.

---

## Problems Resolved During Setup

### Audience Mismatch

```
The audience in ID Token [account] does not match expected audience
```
**Fix:** allowed `account` as a secondary audience in the WIF provider config (see [1.4](#14-audience-configuration--a-common-gotcha)).

### `gsutil` Doesn't Refresh WIF Tokens Reliably

`gsutil` had issues refreshing tokens obtained via Workload Identity Federation mid-operation.

**Fix:** migrated to `gcloud storage cp`, which has full native support for WIF token refresh.

### Cloud Storage Permission Errors on Overwrite

Uploads failed because overwriting/resuming an existing object required delete permissions the service account didn't have.

**Fix:** either grant a temporary `Object Admin` role scoped to the bucket, or — the better long-term choice — switch to unique, timestamped filenames so overwrites never happen.

### Jenkins Secret Injection Issues

Environment variables expected by the script were missing at runtime.

**Fix:** properly configured Jenkins credential bindings (`withCredentials` block) instead of assuming global environment variables were available.

---

## Final Security Comparison

| Security Property | Before (JSON Key) | After (WIF) |
|---|---|---|
| Long-lived credential on disk | ❌ Yes | ✅ No |
| Credential expires automatically | ❌ No | ✅ Yes |
| Federated / centrally audited identity | ❌ No | ✅ Yes |
| Easy credential rotation | ❌ No (manual file swap) | ✅ Yes (rotate at Keycloak) |
| Blast radius if Jenkins is compromised | High — permanent GCP access | Low — Keycloak secret only, short-lived tokens |

---

## Process Improvement Recommendations

Beyond the working setup above, these are the next steps worth implementing to harden this further:

1. **Scope the `principalSet` binding precisely.** The current binding (`.../workloadIdentityPools/jenkins/*`) trusts *any* identity from the pool. Once you have a stable `sub` claim from the Keycloak service account, scope it to that specific subject:
   ```
   principal://iam.googleapis.com/projects/.../workloadIdentityPools/jenkins/subject/<specific-sub>
   ```
2. **Add an explicit audience mapper in Keycloak** for the `jenkins-gcp` client, rather than relying on Google accepting Keycloak's default `account` audience. This keeps the trust boundary explicit rather than incidental.
3. **Move database passwords out of scripts and into Jenkins Credentials** (or a secrets manager) — the WIF work secures the *cloud upload* leg, but the DB connection string is an equally sensitive secret if it's still inline.
4. **Evaluate HashiCorp Vault or Google Secret Manager** for centralizing all remaining secrets (Keycloak client secret included), so Jenkins itself never needs to be the system of record for any credential.
5. **Enable Cloud Storage bucket lifecycle rules** to automatically expire old backups, limiting how much sensitive data sits in the bucket at any time.
6. **Turn on Cloud Audit Logs** for the service account and WIF pool, so every impersonation event is traceable to a specific Keycloak token.
7. **Use upload-only IAM roles.** Confirm the service account has `storage.objects.create` scoped to the specific bucket — not a broader `Storage Admin` role — so a compromised token can write backups but can't read, list, or delete other data.

---

## Quick Reference

```bash
# Create service account
gcloud iam service-accounts create jenkins-gitbackup --project=PROJECT_ID

# Create WIF pool
gcloud iam workload-identity-pools create jenkins --location=global

# Create OIDC provider
gcloud iam workload-identity-pools providers create-oidc keycloak-provider \
  --location=global --workload-identity-pool=jenkins \
  --issuer-uri=https://idam.example.com/realms/jenkins \
  --attribute-mapping=google.subject=assertion.sub \
  --allowed-audiences=jenkins-gcp,account

# Grant impersonation
gcloud iam service-accounts add-iam-policy-binding SA_EMAIL \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/projects/PROJECT_NUM/locations/global/workloadIdentityPools/jenkins/*"

# Generate credential config
gcloud iam workload-identity-pools create-cred-config \
  projects/PROJECT_NUM/locations/global/workloadIdentityPools/jenkins/providers/keycloak-provider \
  --service-account=SA_EMAIL \
  --credential-source-file=/tmp/keycloak-token.txt \
  --output-file=wif-config.json

# Upload using WIF-derived credentials
gcloud storage cp backup.zip gs://bucket/
```

---

**Next:** [App Engine CI/CD with GitHub Actions](04-appengine-cicd-github-actions.md)
