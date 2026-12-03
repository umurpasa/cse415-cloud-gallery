# CSE 415 Cloud Gallery

A small multi-cloud photo gallery: users sign in with Microsoft Entra ID, upload
photos, and an event-triggered function on AWS creates thumbnails.

*Work in progress — full README (architecture diagram, costs, video) coming.*

| Part | Cloud | Service |
|---|---|---|
| Web front end | Azure | Storage static website |
| API | Azure | Functions, Flex Consumption (Python) |
| Database | Azure | Cosmos DB (free tier) |
| Secrets | Azure + AWS | Key Vault, Secrets Manager |
| Sign-in | Azure | Microsoft Entra ID |
| Photo storage | AWS | S3 (private) |
| Thumbnail function | AWS | Lambda, triggered by S3 upload |
| Analytics | Google | GA4 |
