# Supabase authentication

The Supabase-managed PostgreSQL database is named `postgres`. Application tables
live in the schema `Axelera-Trading-Plus`:

- `users`: profiles, bcrypt password hashes, linked role groups, account flags,
  and session revocation versions. Existing MongoDB IDs remain text IDs.
- `login_logs`: append-only login and role-switch audit events. Event metadata
  is stored in the `details` JSONB column.

`public.users` and `public.login_logs` are simple, updatable API views with
`security_invoker=true`. This avoids changing the project's exposed schemas.
The views and underlying tables are restricted to the backend `service_role`;
the underlying tables also have RLS enabled with no public policies. The
publishable key cannot read users or hashes.

## Runtime settings

Set these in local `.env` and separately in Render's Environment settings:

```dotenv
SUPABASE_URL=https://nnqmlvwatuduzaitlbay.supabase.co
SUPABASE_SECRET_KEY=<server-only secret key from the project dashboard>
```

`SUPABASE_SERVICE_ROLE_KEY` is accepted as a legacy alternative to
`SUPABASE_SECRET_KEY`. Keep either server key out of Git and browser code.
`SUPABASE_KEY` remains the publishable client configuration and is not used for
authentication-table access.

`db.py` is Supabase-only. `supabase` and `client` refer to the same server-side
Supabase client, with sessions disabled. `db` is a lazy SQL table registry backed
by that client. `get_supabase_admin()` and
`get_supabase()` return that client. Use `get_supabase_public()` explicitly when
a publishable client is required. There is no connection ping at import time.

Authentication always selects Supabase; `AUTH_DATABASE_BACKEND` is obsolete and
cannot enable an alternate backend. Missing server credentials raise a clear
configuration error. No alternate database connection or fallback is available.

## Migration status

The initial schema is versioned in
`supabase/migrations/20261029014144_axelera_authentication.sql`. CYBOK's supplied
executive profile was inserted separately through MCP with its original ID and
bcrypt hash. No plaintext password was supplied or reset, and the hash is not
stored in a seed file in this repository.

Login, role-profile selection, session identity checks, and Flask-Login user
reloads use Supabase. Password verification remains
in Flask using bcrypt; this is not a migration to Supabase Auth.

Other routes still contain MongoDB query syntax, including registration, password resets,
user/profile administration, account blocking controls, and historical audit
reports/enrichment workers. Migrate these before enabling account management for
additional SQL users. Changes to a MongoDB user do not change the SQL profile.
Until then, manage the SQL account flags directly in Supabase. The old connection
has been removed from `db.py`, so unconverted queries cannot run against the SQL
client. Named table declarations (`db['users']`, `db.users`) resolve to Supabase
references so `app.py` can import. Index declarations are recorded in
`db.pending_indexes` for explicit migration review; they do not execute DDL at
startup. This does not translate `find`, `aggregate`, or other document query
operations, create missing tables, or populate business data. Convert those
queries before using their features in production. Existing
accounts must be copied into SQL before they can authenticate.

## Validation

Run isolated login and revocation tests without production writes:

```powershell
python -m pytest tests/test_login_performance.py tests/test_account_access.py -q
```

Live verification reads the supplied account with the server key and confirms
that publishable-key queries cannot access it. A successful sign-in with the
supplied bcrypt hash still requires the user's original plaintext password;
that password cannot be recovered from the hash.
