# CSE 415 Cloud Gallery

A small multi-cloud photo gallery. Users sign in with Microsoft Entra ID, upload
photos, and an event-triggered function on AWS creates thumbnails and reports
back to the API on Azure. Everything is created with Terraform and deployed by
GitHub Actions through OIDC (no cloud keys in the repository).

**Demo video (≤ 10 min):** https://www.youtube.com/watch?v=UT58pD5DRT4
**Live site (while deployed):** https://stgalleryweb18626b.z1.web.core.windows.net

## Architecture

```mermaid
flowchart LR
    user([Browser])

    subgraph Google
        ga[GA4<br/>custom event upload_photo]
    end

    subgraph Azure["Azure (Sweden Central)"]
        web[Storage static website<br/>HTML/JS + MSAL]
        entra[Microsoft Entra ID<br/>app registration]
        api[Azure Functions<br/>Flex Consumption, Python]
        cosmos[(Cosmos DB<br/>free tier)]
        kv[Key Vault]
        mi[Managed identity]
    end

    subgraph AWS["AWS (eu-central-1)"]
        s3[(S3 bucket<br/>private)]
        lambda[Lambda<br/>thumbnail]
        sm[Secrets Manager]
    end

    user -->|1. sign in| entra
    user -->|loads site| web
    user -->|2. API call + access token| api
    api -->|validates token| entra
    api -->|photo metadata| cosmos
    api -->|AWS keys, callback secret| kv
    api -.->|uses| mi
    api -->|3. presigned PUT URL| user
    user -->|4. upload photo| s3
    s3 -->|5. ObjectCreated event| lambda
    lambda -->|reads callback secret| sm
    lambda -->|writes thumbnail| s3
    lambda -->|6. signed callback| api
    user -->|custom events| ga
```

### Upload flow

1. The user signs in with Microsoft Entra ID (MSAL.js, authorization code flow with PKCE).
2. The browser calls `POST /api/photos` with the access token. The API validates the
   token (signature against Entra's public keys, audience, issuer, expiry, scope),
   stores an `uploading` record in Cosmos DB and returns a presigned S3 `PUT` URL.
3. The browser uploads the file straight to the private S3 bucket.
4. The S3 `ObjectCreated` event triggers the Lambda, which writes a 320 px thumbnail
   to `thumbs/` and calls `POST /api/callback/thumbnail` on Azure. The body is signed
   with HMAC-SHA256 using a shared secret (Secrets Manager on AWS, Key Vault on Azure).
5. The API marks the photo `ready`. The gallery lists photos with short-lived
   presigned `GET` URLs, so the bucket is never public.
6. The front end sends the GA4 custom event `upload_photo` (also `login`, `delete_photo`).

## Which component runs where, and why

| Component | Cloud | Service | Why here |
|---|---|---|---|
| Web front end | Azure | Storage static website | Static hosting that costs almost nothing. Static Web Apps was the first choice, but it is not offered in the regions my Azure for Students subscription may use (policy: Germany West Central, Sweden Central, France Central, Spain Central, Poland Central). |
| Sign-in | Azure | Microsoft Entra ID | Required by the assignment; the API validates the tokens itself. |
| API | Azure | Functions, Flex Consumption (Python 3.11) | Serverless, scales to zero, managed identity support for storage, Key Vault and Cosmos DB. |
| Database | Azure | Cosmos DB for NoSQL, free tier | 1000 RU/s and 25 GB free. Partition key `/userId`. Accessed with Entra RBAC only; account keys are disabled. |
| Secrets | Azure | Key Vault (RBAC) | Holds the AWS presigning keys and the callback secret. The pipeline can write, the API can only read. |
| Object storage | AWS | S3, private | Cheap object storage with native upload events. Public access is fully blocked. |
| Event-driven function | AWS | Lambda (Python 3.12, Pillow) | Triggered by the S3 upload event, not by HTTP. |
| Secrets | AWS | Secrets Manager | Holds the callback secret the Lambda uses to sign its request to Azure. |
| Analytics | Google | GA4 | Page views plus custom events from `gtag`. |

The two clouds talk in both directions: Azure → AWS (presigned S3 URLs, object
deletes) and AWS → Azure (signed thumbnail callback).

## Security and secrets

- **No secrets in the repository or its history.** Every pull request runs
  [gitleaks](https://github.com/gitleaks/gitleaks).
- **No cloud credentials in GitHub.** Actions log in to Azure and AWS with OIDC
  federation. Only IDs are stored, as repository variables.
- **No secrets in app settings.** The Function App settings contain only names and
  endpoints. The API reads secrets from Key Vault at runtime with its managed identity.
- **No keys for Azure services.** The API reaches Cosmos DB, Key Vault and its own
  storage through a user-assigned managed identity; Cosmos DB local auth and shared
  keys on the function storage account are disabled.
- **Least privilege where it matters:** the Lambda can only read `uploads/`, write
  `thumbs/` and read one secret. The presigning IAM user can only work on objects in
  the photo bucket.

## Repository layout

```
api/                 Azure Functions app (token validation, photos API, callback)
lambda/thumbnail/    S3-triggered Lambda
web/                 Front end (config.js is generated at deploy time)
infra/aws/           Terraform stack for AWS (state in S3)
infra/azure/         Terraform stack for Azure and Entra ID (state in Azure Blob)
bootstrap/           One-time scripts for what Terraform cannot create for itself
scripts/             Lambda build script
.github/workflows/   PR checks + plan, deploy, destroy
tests/               Unit tests run on every PR
```

## Infrastructure as code

Two stacks, one per cloud, each with remote state:

| Stack | State backend | Locking |
|---|---|---|
| `infra/aws` | S3 bucket `tfstate-cse415-<account>` (versioned, private) | S3 native lock file |
| `infra/azure` | Blob container `tfstate` in `tfstate18626b48a9` (versioned) | Blob lease |

The Azure stack reads the AWS stack's outputs through `terraform_remote_state`
(bucket name, presigning keys, callback secret) and stores them in Key Vault. The
Lambda's callback URL is built from the Function App name, which is a fixed input to
both stacks, so there is no cycle between them.

### Resources created by hand (and why)

These are created once by `bootstrap/azure-bootstrap.sh` and `bootstrap/aws-bootstrap.sh`
(run in Azure Cloud Shell and AWS CloudShell). Terraform cannot create them for
itself, because they must exist before Terraform can store state or log in:

| Resource | Cloud | Reason |
|---|---|---|
| Resource group `tfstate-rg`, storage account + `tfstate` container | Azure | Remote state backend |
| S3 bucket `tfstate-cse415-<account>` | AWS | Remote state backend |
| Entra app `gh-actions-cse415` + federated credentials (main, pull_request) + roles + Graph permission `Application.ReadWrite.OwnedBy` | Azure | Identity GitHub Actions logs in with (OIDC); the Graph permission lets Terraform create the gallery's app registration |
| IAM OIDC provider + role `gh-actions-cse415` | AWS | Identity GitHub Actions logs in with (OIDC) |
| Budget alerts (USD 5/month) on both accounts | Both | Created before anything else, as the assignment asks |
| GA4 property and web stream | Google | Not a cloud resource managed by Terraform |

GitHub now includes immutable owner and repository IDs in the OIDC subject
(`repo:umurpasa@55125651/cse415-cloud-gallery@1482225649:...`); the trust
policies use that format.

## CI/CD

| Workflow | Trigger | What it does |
|---|---|---|
| `pr.yml` | Pull request to `main` | gitleaks, unit tests, `terraform fmt`, then `terraform validate` + `plan` for both clouds; posts a plan summary on the PR |
| `deploy.yml` | Merge (push) to `main` | Build Lambda → apply AWS → apply Azure → deploy function code → generate `config.js` and upload the site → smoke test |
| `destroy.yml` | Manual, type `destroy` | `terraform destroy` on Azure, then AWS |

## How to deploy

1. Run the two bootstrap scripts once (AWS CloudShell and Azure Cloud Shell):
   ```
   curl -sL https://raw.githubusercontent.com/umurpasa/cse415-cloud-gallery/main/bootstrap/aws-bootstrap.sh | BUDGET_EMAIL=you@example.com bash
   curl -sL https://raw.githubusercontent.com/umurpasa/cse415-cloud-gallery/main/bootstrap/azure-bootstrap.sh | BUDGET_EMAIL=you@example.com bash
   ```
2. Add the printed values as repository variables (Settings → Secrets and variables
   → Actions → Variables): `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`,
   `TFSTATE_AZURE_SA`, `AWS_ROLE_ARN`, `TFSTATE_AWS_BUCKET`, and `GA4_MEASUREMENT_ID`.
3. Push to `main` (or run **Deploy** manually). The site URL is printed in the run summary.
4. When finished, run **Destroy** with the input `destroy`.

## Cost

Everything uses free tiers, free offers and student credits; the design avoids
always-on resources (no VMs, NAT gateways or Kubernetes).

| Service | Pricing used | Expected monthly cost at demo usage |
|---|---|---|
| Azure Functions Flex Consumption | Monthly free grant (executions and GB-s) | $0 |
| Cosmos DB | Free tier (1000 RU/s, 25 GB); database uses 400 RU/s | $0 |
| Key Vault | ~$0.03 per 10,000 operations | < $0.01 |
| Storage accounts (site, function, state) | LRS, a few MB | < $0.05 |
| S3 | A few MB, a few hundred requests | < $0.01 |
| Lambda | Free tier (1M requests / month) | $0 |
| Secrets Manager | $0.40 per secret per month, prorated | ≈ $0.40 |
| CloudWatch Logs | 7-day retention, KB of logs | $0 |
| **Total** | | **under $1 / month** (well below the USD 30 limit) |

Budget alerts at USD 5 are set on both accounts.

### Actual cost (4 December 2026, project deployed since 3 December)

**Azure:** current charges for December are **$0.00** (forecast $3.52 for the month,
extrapolated from the first days of deployments). The $1.45 in the November period
is an earlier homework (two VMs), not this project. $98.55 of the $100 student
credit remains.

![Azure cost summary](docs/cost-azure.png)

**AWS:** amount used **$0.00** against the $5 budget (Cost Explorer was still
preparing its first data when this was taken).

![AWS budget](docs/cost-aws-budget.png)

## Contributions

Solo project: Umur Paşa (20220808606) — architecture, cloud setup, testing, video.
Developed with Claude (Anthropic) as a coding assistant; the commits it co-authored
are marked in the history.

## What I would improve

- Replace the AWS access key used for presigning with keyless federation
  (Azure managed identity → AWS `AssumeRoleWithWebIdentity`).
- Put a queue (SQS) between the S3 event and the callback so failed callbacks are retried.
- Move the front end to Static Web Apps or a CDN with a custom domain on a
  subscription with more regions.
- Separate dev and prod environments with GitHub environments and approvals.
