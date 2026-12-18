# Zoho Creator OAuth Setup Guide (Catalyst → Creator)

**Target Creator App:** `Organic Diversion` (`organic-diversion`, workspace `organicdiversionllc`, environment `development`)  
**Target Catalyst Function:** `od_fleet_api` (`Project-Rainfall`, `Development`)

---

## 1. API Endpoints & Scopes

- **Creator REST API Base URL:** `https://www.zohoapis.com/creator/v2.1`
- **Zoho Accounts OAuth URL:** `https://accounts.zoho.com/oauth/v2/token`
- **Environment Header:** `environment: development` (strictly targets Creator `development`; Stage/Production are never called)
- **Required OAuth Scopes:**
  - `ZohoCreator.report.READ`
  - `ZohoCreator.report.UPDATE`
  - `ZohoCreator.form.CREATE`

---

## 2. Required Catalyst Environment Variables (Server-Side Only)

Configure these in **Catalyst Console → Project-Rainfall (Development) → Functions → `od_fleet_api` → Environment Variables** (or via Catalyst CLI after `catalyst login`):

| Variable | Description | Example / Default |
|---|---|---|
| `CREATOR_API_BASE_URL` | Zoho Creator v2.1 API base | `https://www.zohoapis.com/creator/v2.1` |
| `ZOHO_ACCOUNTS_URL` | Zoho OAuth token endpoint | `https://accounts.zoho.com/oauth/v2/token` |
| `CREATOR_OWNER_NAME` | Creator workspace owner | `organicdiversionllc` |
| `CREATOR_APP_LINK_NAME` | Creator app link name | `organic-diversion` |
| `CREATOR_ENVIRONMENT` | Target Creator environment | `development` |
| `CREATOR_CLIENT_ID` | Zoho Self-Client / Server OAuth Client ID | *(user-supplied secret)* |
| `CREATOR_CLIENT_SECRET` | Zoho OAuth Client Secret | *(user-supplied secret)* |
| `CREATOR_REFRESH_TOKEN` | Long-lived Zoho OAuth Refresh Token | *(user-supplied secret)* |
| `ADMIN_EMAILS` | Comma-separated Admin/Dispatcher emails | `developer@organicdiversion.com` |

**Security Rule:** Never place `CREATOR_CLIENT_SECRET` or `CREATOR_REFRESH_TOKEN` in Flutter, the web dashboard, git, or logs.

---

## 3. Steps Required to Unblock Live Deployment & OAuth

1. **Catalyst CLI Login:** Run `catalyst login` in the `backend/` directory and select `Project-Rainfall` (`179945000000014023`, Org `950513011`).
2. **Generate Creator OAuth Self-Client Token:** In Zoho API Console (`api-console.zoho.com`), create a Self-Client (or Server-based Client), generate a grant token with the 3 scopes above, and exchange it for a `refresh_token`.
3. **Deploy Function:** Run `catalyst deploy` from `backend/` and set the environment variables above on `od_fleet_api`.
4. **Initialize Stratus:** Open **Catalyst Console → Stratus** once in an authenticated browser session, then create the `od-driver-attachments` bucket (`protected`, encryption enabled).
