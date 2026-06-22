# Wildcard SSL + Global Load Balancer + Static Website Hosting

Deploy static websites on Google Cloud Storage behind a Global HTTPS Load Balancer, secured with a wildcard SSL certificate covering multiple subdomains — fully managed via Google Certificate Manager.

---

## Final Architecture

```
Domain (DNS)
    │
    ▼
Static IP
    │
    ▼
Forwarding Rule
    │
    ▼
Target HTTPS Proxy
    │
    ▼
Certificate Map  ──► Wildcard SSL Certificate
    │
    ▼
URL Map
    │
    ▼
Backend Bucket
    │
    ▼
Cloud Storage Bucket (static site files)
```

---

## Prerequisites

- A domain you control DNS for (this guide uses GoDaddy as the registrar)
- `gcloud` CLI authenticated with appropriate IAM permissions
- A GCP project with billing enabled

---

## Step 1 — DNS Authorization for Wildcard Certificate

Google needs to verify you own the domain before issuing a wildcard cert.

```bash
gcloud certificate-manager dns-authorizations create my-dns-auth \
  --domain="example.com"

# Get the generated CNAME record to add at your registrar
gcloud certificate-manager dns-authorizations describe my-dns-auth
```

The output gives you a CNAME record (an ACME DNS challenge) — add this exactly as shown in your DNS provider (GoDaddy, etc.).

### Add the CNAME in GoDaddy

1. Log into GoDaddy → DNS Management for your domain
2. Add a new **CNAME** record using the name and value from the `dns-authorizations describe` output
3. Save

### Verify Propagation

```bash
nslookup -type=CNAME _acme-challenge.example.com
```

Wait until this resolves to GoDaddy's nameservers returning the expected value — can take a few minutes to a few hours.

---

## Step 2 — Create the Wildcard Certificate

```bash
gcloud certificate-manager certificates create wildcard-cert \
  --domains="*.example.com,example.com" \
  --dns-authorizations=my-dns-auth
```

Check status until it shows `ACTIVE`:

```bash
gcloud certificate-manager certificates describe wildcard-cert
```

> ⚠️ A wildcard cert only covers **one level** of subdomain. `*.example.com` matches `app.example.com` but **not** `api.app.example.com`.

---

## Step 3 — Create a Certificate Map

Certificate Manager uses a "map" to bind certificates to specific hostnames on the proxy.

```bash
gcloud certificate-manager maps create my-cert-map

gcloud certificate-manager maps entries create root-entry \
  --map="my-cert-map" \
  --certificates="wildcard-cert" \
  --hostname="example.com"

gcloud certificate-manager maps entries create wildcard-entry \
  --map="my-cert-map" \
  --certificates="wildcard-cert" \
  --hostname="*.example.com"
```

---

## Step 4 — Create the Static Website Bucket

```bash
# Create bucket (name must match domain for some setups, otherwise any unique name works)
gsutil mb -l us-central1 gs://my-static-site-bucket

# Upload site files
gsutil cp index.html gs://my-static-site-bucket/

# Make objects publicly readable
gsutil iam ch allUsers:objectViewer gs://my-static-site-bucket
```

---

## Step 5 — Connect the Bucket to a Backend Bucket

```bash
gcloud compute backend-buckets create my-backend-bucket \
  --gcs-bucket-name=my-static-site-bucket
```

---

## Step 6 — Create the URL Map

```bash
gcloud compute url-maps create my-url-map \
  --default-backend-bucket=my-backend-bucket
```

This routes all incoming traffic to the backend bucket. For more advanced routing (multiple backends per path), edit the URL map with path matchers.

---

## Step 7 — Create the Target HTTPS Proxy

```bash
gcloud compute target-https-proxies create my-https-proxy \
  --url-map=my-url-map \
  --certificate-map=my-cert-map
```

> Do not also attach a Classic SSL certificate (`--ssl-certificates`) to the same proxy — mixing Certificate Manager certs and Classic SSL certs on one proxy causes binding conflicts.

---

## Step 8 — Reserve a Static IP

```bash
gcloud compute addresses create my-static-ip --global

# Get the IP value
gcloud compute addresses describe my-static-ip --global
```

> Using an ephemeral IP here is a common mistake — if the IP changes, your forwarding rule breaks and DNS goes stale. Always reserve a static IP first.

---

## Step 9 — Create the Forwarding Rule

```bash
gcloud compute forwarding-rules create my-forwarding-rule \
  --address=my-static-ip \
  --global \
  --target-https-proxy=my-https-proxy \
  --ports=443
```

If you need to change the target proxy or IP later, you must delete and recreate the forwarding rule — it can't be updated in place:

```bash
gcloud compute forwarding-rules delete my-forwarding-rule --global
gcloud compute forwarding-rules create my-forwarding-rule \
  --address=my-static-ip \
  --global \
  --target-https-proxy=my-https-proxy \
  --ports=443
```

---

## Step 10 — Point DNS at the Static IP

In GoDaddy DNS Management, add **A records**:

| Type | Name | Value |
|------|------|-------|
| A | @ | `<static-ip>` |
| A | * | `<static-ip>` |

---

## Verification Commands

```bash
# Check DNS authorization status
gcloud certificate-manager dns-authorizations describe my-dns-auth

# Check certificate status (wait for ACTIVE)
gcloud certificate-manager certificates describe wildcard-cert

# Check backend bucket health
gcloud compute backend-buckets describe my-backend-bucket

# Validate proxy + cert map binding
gcloud compute target-https-proxies describe my-https-proxy

# Confirm forwarding rule is live
gcloud compute forwarding-rules list

# Confirm static IP allocation
gcloud compute addresses describe my-static-ip --global

# DNS propagation check
nslookup example.com
nslookup app.example.com
```

---

## Troubleshooting

### `ERR_CONNECTION_RESET`
- Forwarding rule isn't bound to the right proxy, or the proxy has no valid certificate map attached yet. Re-check Steps 6–9.

### `NXDOMAIN`
- DNS A records haven't propagated yet, or weren't created. Re-check Step 10 and allow time for propagation.

### Certificate binding conflicts
- You likely have both a Classic SSL certificate and a Certificate Manager cert map attached to the same target proxy. Remove one — they can't coexist on the same proxy.

### Certificate stuck in `PROVISIONING`
- The DNS authorization CNAME hasn't propagated, or was entered incorrectly. Re-verify with `nslookup -type=CNAME`.

---

## Production Best Practices

- Always reserve a **static IP** before creating forwarding rules.
- Use **Certificate Manager + certificate maps** instead of Classic SSL for any new setup — it supports wildcards and is easier to rotate.
- Enforce **HTTPS only** — redirect HTTP to HTTPS at the URL map level (see [GoDaddy SSL guide](02-godaddy-ssl-on-gcp-lb.md#step-5--redirect-http-to-https-optional-but-recommended) for the redirect pattern).
- Validate DNS propagation with `nslookup` before assuming a step has failed.

---

**Next:** [GoDaddy SSL on GCP Load Balancer](02-godaddy-ssl-on-gcp-lb.md)
