# IPON

Use Node 24. Run `npm ci`, then `npm run build`. Express serves the Vite build from client/dist. Rebuild after editing the React client.

## Development

After configuring Supabase below, run `npm run dev` and open http://127.0.0.1:3000. Express serves the API and Vite together. Client edits reload automatically without a build. Restart the command after editing server.js or .env.

## Local preview

Run `npm run demo` and open http://127.0.0.1:3001. Switch between Alex and Sam to try independent draws in week four. Jo can create a group or join using the code on the Group tab. This loopback-only demo uses temporary PGlite storage and simulated accounts. Restarting clears its data. Never expose the demo publicly.

## Connect Supabase

1. Run the contents of `supabase/migrations/202612290001_ipon.sql` once in the project's Supabase SQL Editor. It creates a private schema and an authenticated RPC.
2. Copy `.env.example` to `.env`. Fill in SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY. Use the browser-safe sb_publishable_ key only. Express returns both values to React.
3. Enable email/password authentication and allow http://127.0.0.1:3000 as a confirmation redirect in Supabase Auth. Set the site URL to the app's address.
4. Enable **Confirm email** before accepting registrations. The access checks rely on Supabase verifying mailbox ownership. If confirmation was previously disabled, verify ownership of any existing admin identity first.
5. Run `supabase/migrations/202612290002_admin.sql` once in the SQL Editor. Existing confirmed IPON participants retain access.
6. Start `npm run dev` and open http://127.0.0.1:3000. Register and confirm the owner email configured in the second migration or sign in with its existing account. Open **Admin · Manage access** to add approved emails. Share the group code separately.

The list controls app access, including direct calls to the savings RPC. Supabase Auth still allows registration. Removing an address prevents future access while preserving savings records. No invitation emails are sent. In the local demo Alex is the admin.

The first Sunday on or after the second member joins starts week one in Manila. Each account joins one group. Later members can catch up. Members see the group's deposits and draws. The app records self-reported savings and never moves funds.

For hosting, set HOST to the required bind address and configure the public HTTPS origin in Supabase Auth. Keep the demo disabled.

## Tests

`npm test` runs the migration against in-memory PostgreSQL via PGlite with simulated Supabase identities. Hosted email delivery, Auth and PostgREST require a configured project for end-to-end testing.
