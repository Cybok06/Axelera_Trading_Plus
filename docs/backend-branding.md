# AXELERA TRADING PLUS backend branding

The backend now uses **AXELERA TRADING PLUS** in generated reports, PDF metadata, SMS message bodies, API health output, and executive assistant prompts. The Android call-sync app's visible title is **AXELERA Call Sync**.

The following deployment settings can be changed when the corresponding external service is ready:

| Setting | Purpose |
| --- | --- |
| `AXELERA_SMS_SENDER_ID` | Arkesel sender ID registered for the new brand. Until set, the existing sender ID remains in use. |
| `AXELERA_PAYSTACK_EMAIL` | Company email used to construct Paystack customer contact addresses. Until set, the existing address remains in use. |
| `AXELERA_EXTERNAL_API_BASE_URL` | Public external API URL in generated integration guides. Until set, the current working URL remains. |
| `AXELERA_API_KEY` | Replaces the old API key environment setting. `SMARTLIVING_API_KEY` remains a fallback. |
| `AXELERA_API_BASE_URL`, `AXELERA_DEVICE_ID`, `AXELERA_SYNC_TOKEN` | New Android sync configuration names. Existing `SMARTLIVING_*` names remain accepted. |

Existing MongoDB keys, Paystack metadata keys, payment IDs, the Android package identifier, logger names, and the live hostname remain compatible. New Paystack requests also include `axelera_customer_id` and `axelera_agent_id`. Those operational identifiers should be migrated separately with their consumers and historical records.
