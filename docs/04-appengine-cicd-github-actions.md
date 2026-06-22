# App Engine Deployment with GitHub Actions

Automate deployment of a Java/Maven application to Google App Engine using a GitHub Actions workflow, triggered manually or on push.

> **Note:** This guide uses a service-account JSON key stored as a GitHub Secret, which was the original working approach. If you're setting this up fresh, consider adapting the [Workload Identity Federation guide](03-workload-identity-federation.md) to authenticate GitHub Actions to GCP instead — GitHub Actions has native OIDC support, which removes the need to store any Google key material as a repo secret at all. See [Process Improvement](#process-improvement-moving-to-keyless-auth) at the end of this doc.

---

## Why Automate This

A manual deployment process for a non-trivial app is slow and error-prone. Automating it via CI/CD gives you:

- **Continuous Integration and Delivery (CI/CD)** — every push can be built, tested, and deployed consistently
- **Version control** — every deployment traces back to a specific commit
- **Reduced risk of human error** — no manual `gcloud` commands run from someone's laptop

---

## Step 1 — Create the Workflow File

In your GitHub repository:

1. Go to the repo → **Actions** tab
2. Click **New workflow** → **set up a workflow yourself** (or choose a Java/Maven starter template)
3. This creates a `.github/workflows/*.yml` file in your repo

---

## Step 2 — Generate a Service Account Key in GCP

1. Open GCP Console → **IAM & Admin**
2. Go to **Service Accounts**
3. Select the **App Engine default service account** (or a dedicated deploy service account)
4. Go to **Keys** → **Add Key** → **Create new key** → JSON
5. The key file downloads automatically

> Treat this file as highly sensitive — see the [Workload Identity Federation guide](03-workload-identity-federation.md) for why long-lived keys like this are a security risk, and how to eliminate them entirely.

---

## Step 3 — Add the Key as a GitHub Secret

1. Convert the downloaded JSON key to Base64:
   ```bash
   base64 -i service-account-key.json | tr -d '\n' > key-base64.txt
   ```
2. In GitHub: repo → **Settings → Security → Secrets and variables → Actions**
3. Click **New repository secret**
4. Name it following your project's naming convention (e.g., `GCP_SA_KEY_APPNAME`)
5. Paste the Base64 content as the value
6. Click **Add secret**

---

## Step 4 — Build the Workflow YAML

```yaml
name: Deploy to App Engine

on:
  workflow_dispatch:   # manual trigger only — change to push/pull_request for auto-deploy

jobs:
  deploy:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout code
        uses: actions/checkout@v2

      - name: Set up JDK
        uses: actions/setup-java@v3
        with:
          java-version: '17'
          distribution: 'temurin'

      - name: Build with Maven
        run: mvn clean install

      - name: Install Maven Wrapper
        run: mvn -N io.takari:maven:wrapper

      - name: Decode service account key
        run: echo "${{ secrets.GCP_SA_KEY_APPNAME }}" | base64 -d > ${{ github.workspace }}/gcp-key.json

      - name: Set up Cloud SDK
        uses: google-github-actions/setup-gcloud@v0
        with:
          service_account_key: ${{ secrets.GCP_SA_KEY_APPNAME }}
          project_id: your-gcp-project-id

      - name: Set GCP project
        run: gcloud config set project your-gcp-project-id

      - name: Deploy to App Engine
        run: |
          VERSION=$((1 + RANDOM % 100000))
          gcloud app deploy app.yaml --version=$VERSION --quiet
```

See [`configs/appengine-deploy.yml`](../configs/appengine-deploy.yml) for the full ready-to-use template.

---

## Command Reference

| Command | Purpose |
|---|---|
| `on: workflow_dispatch:` | Runs only when manually triggered (vs. automatically on push) |
| `runs-on: ubuntu-latest` | Sets the OS environment for the job |
| `actions/checkout@v2` | Checks out the repo code into the runner |
| `mvn clean install` | Cleans previous build artifacts, builds and installs dependencies |
| `mvn -N io.takari:maven:wrapper` | Installs the Maven wrapper so Maven doesn't need to be pre-installed on the runner |
| `google-github-actions/setup-gcloud@v0` | Installs and authenticates the gcloud CLI in the workflow |
| `gcloud config set project <id>` | Sets the active project for all subsequent gcloud commands |
| `gcloud app deploy app.yaml --version=$VERSION` | Deploys the app to App Engine under a specific version label |

---

## Step 5 — Run the Workflow

1. Go to **Actions** tab in GitHub
2. Select the **App Engine Deployment** workflow
3. Click **Run workflow**
4. Monitor the run — logs show build output and deployment status

---

## Step 6 — Verify the Deployment

1. GCP Console → **App Engine → Versions**
2. Confirm the new version number matches what the workflow generated
3. Optionally split traffic to the new version, or promote it directly depending on your `app.yaml` and deploy flags

---

## Process Improvement: Moving to Keyless Auth

The setup above stores a long-lived service-account key as a GitHub secret. GitHub Secrets are encrypted at rest and masked in logs, which mitigates some risk, but the key itself still never expires.

A stronger setup uses **GitHub's native OIDC provider** with Workload Identity Federation (the same underlying mechanism covered in the [WIF guide](03-workload-identity-federation.md), but with GitHub Actions as the identity source instead of Keycloak):

```yaml
- id: auth
  uses: google-github-actions/auth@v2
  with:
    workload_identity_provider: 'projects/PROJECT_NUM/locations/global/workloadIdentityPools/github-pool/providers/github-provider'
    service_account: 'deploy-sa@PROJECT_ID.iam.gserviceaccount.com'
```

This removes the need to store *any* Google credential material in GitHub Secrets — GitHub's own OIDC token is exchanged for short-lived GCP credentials at runtime, exactly like the Jenkins/Keycloak flow. This is the recommended direction for any new pipeline.

---

**Next:** [PostgreSQL → BigQuery → Looker Studio Pipeline](05-postgres-bigquery-lookerstudio.md)
