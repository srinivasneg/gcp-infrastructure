# GCP Infrastructure Guide

A collection of production-tested runbooks for Google Cloud Platform infrastructure: wildcard SSL + static hosting via Global Load Balancer, GoDaddy SSL on GCP, keyless CI/CD authentication using Workload Identity Federation, automated App Engine deployments via GitHub Actions, and a full ELT pipeline from PostgreSQL to BigQuery to Looker Studio.

> Written from real-world DevOps experience deploying and securing infrastructure on GCP.

---

## 📁 Repository Structure

```
gcp-infrastructure/
├── docs/
│   ├── 01-wildcard-ssl-load-balancer.md      # Certificate Manager + Global LB + static hosting
│   ├── 02-godaddy-ssl-on-gcp-lb.md           # Using a GoDaddy cert on a Classic SSL GCP LB
│   ├── 03-workload-identity-federation.md    # Keyless Jenkins → GCP auth via Keycloak + WIF
│   ├── 04-appengine-cicd-github-actions.md   # GitHub Actions → App Engine deployment
│   └── 05-postgres-bigquery-lookerstudio.md  # Fivetran ELT pipeline + Looker Studio dashboards
├── configs/
│   ├── appengine-deploy.yml                  # GitHub Actions workflow template
│   ├── wif-provider-config.json.example       # WIF credential config template
│   └── url-map-https-redirect.yaml.example    # HTTP→HTTPS redirect URL map
└── scripts/
    ├── setup_wildcard_ssl.sh                 # End-to-end Certificate Manager automation
    ├── jenkins_wif_backup_upload.sh          # Keycloak token → WIF → GCS upload
    └── rekey_godaddy_csr.sh                  # Generate CSR/key for GoDaddy rekey
```

> Architecture diagrams are included inline (as ASCII) within each doc, next to the relevant steps.

---

## 🚀 Quick Start

| Goal | Guide |
|------|-------|
| Host a static site behind a Global LB with wildcard SSL | [Wildcard SSL + Load Balancer](docs/01-wildcard-ssl-load-balancer.md) |
| Use an existing GoDaddy SSL cert on a GCP Load Balancer | [GoDaddy SSL on GCP](docs/02-godaddy-ssl-on-gcp-lb.md) |
| Remove static service-account keys from CI/CD | [Workload Identity Federation](docs/03-workload-identity-federation.md) |
| Auto-deploy to App Engine from GitHub | [App Engine CI/CD](docs/04-appengine-cicd-github-actions.md) |
| Build a Postgres → BigQuery → Looker Studio pipeline | [Data Pipeline](docs/05-postgres-bigquery-lookerstudio.md) |

---

## 🛠️ Tech Stack Covered

| Area | Tools |
|------|-------|
| Networking & SSL | Certificate Manager, Global HTTPS Load Balancer, Cloud DNS, GoDaddy DNS |
| Storage & Hosting | Cloud Storage (static website hosting), Backend Buckets |
| Identity & Security | Workload Identity Federation, Keycloak (OIDC), IAM | 
| CI/CD | GitHub Actions, Jenkins, gcloud CLI |
| Compute | App Engine |
| Data & Analytics | Cloud SQL (PostgreSQL), Fivetran, BigQuery, Looker Studio |

---

## 📌 Key Lessons from Production

- **Wildcard certs only cover one level of subdomain.** `*.example.com` matches `app.example.com` but not `api.app.example.com`.
- **Ephemeral IPs break forwarding rules under load.** Reserve a static IP before binding it to a forwarding rule — switching IPs after the fact forces you to delete and recreate the rule.
- **Mixing Classic SSL and Certificate Manager certs on the same proxy causes conflicts.** Pick one approach per target proxy and stay consistent.
- **Workload Identity Federation eliminates the single biggest CI/CD security risk:** a leaked, never-expiring service-account JSON key. Tokens exchanged through WIF are short-lived and automatically expire.
- **Token audience mismatches are the #1 WIF setup error.** If your IdP issues a token with `"aud":"account"` but your WIF provider expects something else, authentication silently fails — fix this by allowing both audiences during testing.
- **`gsutil` does not refresh WIF tokens reliably mid-operation.** Use `gcloud storage cp` instead, which fully supports Workload Identity Federation token refresh.
- **GoDaddy-issued certs without a CSR are owned by GoDaddy** — you can't export the private key. You must "rekey" with your own CSR before GCP (or anything else) can use the certificate.
- **Whitelist Fivetran's IP ranges in Cloud SQL authorized networks**, not just the reverse — both sides need to trust each other.

---

## 📄 License

MIT — use freely, attribution appreciated.
