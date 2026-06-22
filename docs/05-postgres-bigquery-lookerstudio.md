# End-to-End Data Pipeline: PostgreSQL → BigQuery → Looker Studio

A guide to syncing data from a PostgreSQL database (Google Cloud SQL) into BigQuery using **Fivetran**, then visualizing it in **Looker Studio**.

---

## Architecture

```
PostgreSQL (Cloud SQL)
        │
        ▼
     Fivetran          ← managed ELT connector, handles sync + schema changes
        │
        ▼
     BigQuery           ← data warehouse
        │
        ▼
   Looker Studio        ← BI / dashboards
```

---

## Part 1 — Connect PostgreSQL to Fivetran

### Step 1 — Whitelist Network Access (Both Directions)

This step is bidirectional and easy to get half-right:

1. **Cloud SQL side:** Add Fivetran's published IP ranges to your Cloud SQL instance's **Authorized Networks**. (Fivetran publishes its current IP list in their connector setup docs — always pull the current list rather than hardcoding it, since it can change.)
2. **Fivetran side:** Ensure your Cloud SQL instance's **public IP** is what you enter as the host — Fivetran needs a reachable address, not just an internal/private IP, unless you're using Fivetran's private networking option (SSH tunnel or VPC peering, which is recommended for production — see [Process Improvements](#process-improvements)).

### Step 2 — Add the Connector in Fivetran

1. Log into the Fivetran dashboard
2. **Add a Connector** → select the PostgreSQL/Cloud SQL connector
3. Enter connection details:
   - **Host** (Cloud SQL public IP)
   - **Port** (default `5432`)
   - **Database name**
   - **Username** / **Password**

### Step 3 — Enable SSL (Recommended)

If your Cloud SQL instance enforces SSL:
1. Download the SSL certificates from the Cloud SQL instance's **Connections → Security** tab
2. Upload the client certificate, client key, and server CA cert into Fivetran's connector configuration

### Step 4 — Test and Configure Sync Frequency

1. Click **Test Connection** — Fivetran validates connectivity and read permissions
2. Set the **sync frequency** (e.g., every 15 minutes, hourly, daily) based on how fresh your dashboards need to be — more frequent syncs cost more in Fivetran's row-based pricing model

---

## Part 2 — Connect Fivetran to BigQuery

### Step 1 — Add BigQuery as a Destination

In Fivetran, add **BigQuery** as the destination for the connector created above.

### Step 2 — Authenticate via OAuth

Authenticate using a Google account (or service account) with BigQuery access. The identity used needs these IAM roles at minimum:

| Role | Why |
|---|---|
| `BigQuery Data Editor` | Write data into datasets/tables |
| `BigQuery User` | Run queries, create datasets |
| `BigQuery Job User` | Execute load/query jobs |

> If you're authenticating a service account here rather than a human Google account, this is a good candidate for [Workload Identity Federation](03-workload-identity-federation.md) instead of a static key, depending on what Fivetran's integration supports at the time you set this up.

### Step 3 — Create or Select a BigQuery Dataset

Fivetran will prompt for a destination dataset. Either:
- Create a new dataset dedicated to this sync (recommended — keeps raw synced data separate from your own transformed tables), or
- Use an existing dataset

### Step 4 — Test and Run Initial Sync

Test the connection, then trigger the initial historical sync. Large tables can take a while on first sync — monitor progress in the Fivetran dashboard.

---

## Part 3 — Monitor the Sync

- **Track sync status** in the Fivetran dashboard — it shows per-table sync progress, row counts, and errors.
- **Verify data in BigQuery** once the initial sync completes:
  ```sql
  SELECT COUNT(*) FROM `your_project.your_dataset.your_table`;
  ```
- Spot-check a few rows against the source PostgreSQL table to confirm data integrity.

---

## Part 4 — Querying and Managing Data in BigQuery

### Sample Verification Query

```sql
SELECT *
FROM `your_project.your_dataset.your_table`
ORDER BY updated_at DESC
LIMIT 100;
```

### Partitioning and Clustering (Performance, at Scale)

For large tables, partition by date and cluster by frequently-filtered columns to reduce query cost and improve speed:

```sql
CREATE TABLE `your_project.your_dataset.orders_partitioned`
PARTITION BY DATE(order_date)
CLUSTER BY customer_id AS
SELECT * FROM `your_project.your_dataset.orders`;
```

### Creating Reporting Views

Build a view on top of the raw synced table so Looker Studio queries a clean, business-friendly layer instead of the raw Fivetran output:

```sql
CREATE VIEW `your_project.your_dataset.orders_report` AS
SELECT
  order_id,
  customer_id,
  order_date,
  total_amount,
  status
FROM `your_project.your_dataset.orders`
WHERE _fivetran_deleted = FALSE;   -- Fivetran soft-deletes rows; filter these out in reporting views
```

> Fivetran adds metadata columns like `_fivetran_synced` and `_fivetran_deleted` to every synced table — always filter out soft-deleted rows in reporting views, or deleted source records will still appear in your dashboards.

---

## Part 5 — Visualizing Data in Looker Studio

### Step 1 — Create a New Report

1. Go to [Looker Studio](https://lookerstudio.google.com/)
2. **Create → Blank Report** (or pick a template if one fits your data shape)

### Step 2 — Add BigQuery as a Data Source

1. Select **BigQuery** as the data source type
2. Choose your **Google Cloud project**, then the **dataset**, then the **table or view**
   - Point this at your reporting **view** (Part 4), not the raw Fivetran table, so schema changes upstream don't break your dashboard
3. Authorize Looker Studio to access the BigQuery project if prompted

### Step 3 — Build the Report

- **Add charts:** drag in bar charts, line charts, tables, scorecards — bind each to the relevant dimensions/metrics from your view
- **Add filters:** date range filters, dropdown filters on key dimensions (e.g., region, status, product category)
- **Configure interactivity:** set up filter controls so viewers can drill into the data without editing the report

### Step 4 — Enable Auto-Refresh

Looker Studio caches BigQuery results for a period; set the data freshness/refresh interval so it aligns with your Fivetran sync frequency — refreshing the dashboard more often than the underlying data changes wastes BigQuery query costs without adding value.

---

## Process Improvements

The original setup is functional for a small-to-medium pipeline. For a more robust production version, consider:

1. **Use a private connectivity method instead of a public IP.** Cloud SQL's public IP + IP allowlisting works but exposes the database to the internet, gated only by IP rules. Fivetran supports SSH tunneling and VPC peering for Cloud SQL connectors — either removes the need for a public IP entirely.
2. **Separate raw and modeled data.** Keep the Fivetran-synced dataset as an immutable "raw" layer, and build all reporting views in a separate dataset. This makes it safe to let Fivetran manage schema migrations without risking your dashboards.
3. **Add a transformation layer (dbt) between BigQuery and Looker Studio** if your reporting logic grows beyond a few views — this gives you version-controlled, testable SQL instead of ad hoc views.
4. **Set up Fivetran sync alerts** (email/Slack) for failed syncs, so a broken connector doesn't silently produce stale dashboards.
5. **Audit who has edit access to the BigQuery dataset and the Looker Studio report separately** — these are two different permission systems (IAM vs. Looker Studio sharing) and it's easy to assume one covers the other.

---

## Quick Reference

```sql
-- Row count check after sync
SELECT COUNT(*) FROM `project.dataset.table`;

-- Filter out Fivetran soft-deletes
SELECT * FROM `project.dataset.table` WHERE _fivetran_deleted = FALSE;

-- Partitioned + clustered table for performance
CREATE TABLE `project.dataset.table_optimized`
PARTITION BY DATE(date_column)
CLUSTER BY key_column AS
SELECT * FROM `project.dataset.table`;
```

**IAM roles needed for the BigQuery destination identity:**
```
roles/bigquery.dataEditor
roles/bigquery.user
roles/bigquery.jobUser
```

---

**Back to:** [README](../README.md)
