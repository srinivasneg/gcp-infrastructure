# Using a GoDaddy SSL Certificate on a GCP Load Balancer

If you already own a GoDaddy SSL certificate and want to use it on a GCP HTTPS Load Balancer (rather than issuing a new Google-managed certificate), follow this guide. This applies to **Classic SSL certificates** on GCP, as opposed to Certificate Manager (see the [wildcard SSL guide](01-wildcard-ssl-load-balancer.md) for that approach).

---

## Why Rekeying Is Necessary

If your original GoDaddy SSL certificate was issued **without you generating a CSR yourself**, GoDaddy generated the private key on your behalf — and keeps it. You cannot export that private key, and **GCP requires the private key** to install the certificate on a Load Balancer.

The fix: **rekey** the certificate using your own CSR, so you control the private key.

---

## Step 1 — Generate a CSR and Private Key

On your local machine or server:

```bash
openssl req -new -newkey rsa:2048 -nodes -keyout yourdomain.key -out yourdomain.csr
```

You'll be prompted for:

| Field | Example |
|-------|---------|
| Country Name | `US` |
| State or Province | — |
| Locality | — |
| Organization Name | — |
| **Common Name** | `www.example.com` or `example.com` — **must match your domain** |
| Email address | — |

This produces:
- `yourdomain.key` — your private key. **Keep this safe — you will upload it to GCP.**
- `yourdomain.csr` — the certificate signing request you'll submit to GoDaddy.

---

## Step 2 — Rekey the Certificate in GoDaddy

1. Log into your GoDaddy account
2. Navigate to **SSL Certificates**
3. Find your certificate → click **Rekey & Manage**
4. Paste the contents of `yourdomain.csr`
5. Submit

Re-issuance can take a few minutes to a couple of hours.

---

## Step 3 — Download the Reissued Certificate

Once re-issued, download:
- Your domain certificate (e.g., `yourdomain.crt`)
- The intermediate bundle (e.g., `gd_bundle-g2.crt`)

You should now have three files:
- `yourdomain.key` (from Step 1)
- `yourdomain.crt` (from GoDaddy)
- `gd_bundle-g2.crt` (from GoDaddy)

---

## Step 4 — Build the Full Chain

GCP needs the certificate and intermediate chain combined into a single file:

```bash
cat yourdomain.crt gd_bundle-g2.crt > fullchain.pem
```

Final set of files needed for GCP:
- `fullchain.pem` — combined certificate + intermediates
- `yourdomain.key` — private key

---

## Step 5 — Upload to the GCP Load Balancer

1. GCP Console → **Network Services → Load Balancing**
2. Select your existing Load Balancer → **Edit**
3. Go to **Frontend Configuration → Add Frontend**
4. Configure:
   - **Protocol:** HTTPS
   - **Port:** 443
   - **IP Address:** use your existing reserved IP
5. Click **Create a new certificate**
6. Fill in:
   - **Name:** `my-ssl-cert`
   - **Certificate (PEM):** paste contents of `fullchain.pem`
   - **Private Key (PEM):** paste contents of `yourdomain.key`
7. Click **Create**, then **Save and Update** the Load Balancer

---

## Step 6 — Redirect HTTP to HTTPS (Recommended)

1. In the Load Balancer, click **Edit URL Map**
2. For the default route (`/*`), set the action to **Redirect to HTTPS**
3. **Code:** `301`

See [`configs/url-map-https-redirect.yaml.example`](../configs/url-map-https-redirect.yaml.example) for the equivalent declarative config.

This ensures all HTTP traffic is permanently redirected to HTTPS.

---

## Step 7 — Wait for Propagation and Test

Wait 5–10 minutes for the certificate to activate, then visit `https://yourdomain.com` and verify:

- The site loads with a secure padlock
- No certificate warnings
- HTTP traffic redirects to HTTPS automatically

---

## Quick Reference

```bash
# Generate CSR + key
openssl req -new -newkey rsa:2048 -nodes -keyout yourdomain.key -out yourdomain.csr

# Combine cert + intermediate chain
cat yourdomain.crt gd_bundle-g2.crt > fullchain.pem

# Verify certificate details
openssl x509 -in yourdomain.crt -text -noout

# Verify the key matches the cert (the modulus hashes should match)
openssl x509 -noout -modulus -in yourdomain.crt | openssl md5
openssl rsa -noout -modulus -in yourdomain.key | openssl md5
```

---

## Troubleshooting

**GCP rejects the certificate upload:**
- Confirm `fullchain.pem` includes both the domain cert and intermediate bundle, in that order (domain cert first).
- Confirm the private key matches the certificate using the modulus check above.

**Browser still shows certificate warning after upload:**
- Allow time for propagation (5–10 minutes).
- Confirm DNS is pointing to the Load Balancer's IP, not an old IP.
- Hard-refresh / clear browser cache.

---

**Next:** [Workload Identity Federation](03-workload-identity-federation.md)
