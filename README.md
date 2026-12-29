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

## Discord setup

In VIETNAM, create a private category for challenge participants. Allow chat in general-chat and achievements. Disable Send Messages for ordinary members in the other notification channels. Members with access can see names, amounts and savings totals.

Under Server Settings → Integrations → Webhooks, create one IPON webhook per destination. Select the correct channel, save, then copy the URL directly into Supabase Vault. Never commit these values.

| Channel | Vault secret |
| --- | --- |
| raffle-results | ipon_discord_draw |
| savings | ipon_discord_save |
| reminders | ipon_discord_reminders |
| achievements | ipon_discord_achievements |

Set `ipon_discord_group_code` to the Vietnam 2027 invite code from IPON’s Group tab. The optional `ipon_discord_webhook` is a fallback for unconfigured routes. Event-specific secrets take priority over shared channels.

Run `supabase/migrations/202612290004_discord_embeds.sql` in Supabase SQL Editor after migrations 001 and 002. It replaces 003 if present. Sunday draw and Friday pending reminders run at 9 AM Manila time for weeks 1–52 when there is outstanding activity. Milestones occur every ₱10,000. Completion requires all members to finish. Existing events are not replayed.

Check that all six rows show true for both group_found and webhook_format_ok. This checks configuration without contacting Discord. For separate channels per event, use these overrides.

| Secret | Notification |
| --- | --- |
| ipon_discord_draw | Raffle result |
| ipon_discord_save | Savings confirmation |
| ipon_discord_sunday | Sunday draw reminder |
| ipon_discord_pending | Friday pending reminder |
| ipon_discord_milestone | Group milestone |
| ipon_discord_complete | Group completion |

To disable all notifications, remove the group code secret. The queue records attempts, not delivery guarantees. Check request IDs in ipon.discord_events against net._http_response for delivery failures. Failed deliveries are not automatically retried.

## Trip and savings upgrade

Run `supabase/migrations/202612290005_features.sql` once in Supabase SQL Editor after the Discord setup. Existing groups and draws stay intact. Apply 005 again if reinstalling the older Discord migration. Refresh IPON after running it.

- Set the departure date and manage accounts under **Admin · Trip & members**. Pausing preserves the member, existing deposits and share of the goal. Restoring access reapproves the email.
- Record extras in **Home → My savings**. Extras count in balances and monthly charts. The raffle progress bar, Discord milestones, streaks and completion track the original 52 tickets.
- Under a member, correct an accidental save by returning the ticket to pending. Void incorrect extras and record a replacement. Both reversals require a reason. The administrator can inspect the correction log.
- Enter a consenting member's numeric Discord user ID to enable Friday mentions for pending tickets. Clear the field to opt out. Only active members are eligible, with up to 80 mentions per reminder.
- Password recovery uses the current app origin. Allow the live origin with a trailing slash and any development origins you use under Supabase Auth redirect URLs. Confirm the recovery email template uses the confirmation link.

## Cloudflare Turnstile

1. Create a Managed widget in Cloudflare Turnstile for `ipon-system-seven.vercel.app`. Leave pre-clearance off.
2. Set the public `TURNSTILE_SITE_KEY` in Vercel Production and redeploy. Verify that the widget loads on the sign-in page.
3. In Supabase Authentication, enable CAPTCHA protection, select Turnstile and enter the matching secret there only. Test a sign-in in another browser before ending the admin session.

Supabase verifies tokens for password sign-in, registration and password recovery. Google uses its own OAuth flow. All clients sharing this Supabase project must supply valid tokens once enforcement is enabled. Use a separate development widget for local testing.

## Swaps and rerolls

Run `supabase/migrations/202612300006_swaps.sql` in Supabase SQL Editor after 002 and any installed 005 upgrade. If adding 005 later, rerun 006 afterward.

Choose **Save later** on a draw, then open **To save** or **History**. Offer another member a trade of different pending tickets from the same week. Either member can end a request before acceptance. Requests expire if a ticket changes, gets saved or would duplicate a later draw. Swaps do not consume rerolls.

Each member gets two rerolls per Manila calendar month without rollover. A reroll replaces a pending amount with an unused amount and returns the previous ticket to the pool. Once all 52 tickets have been drawn, no replacement remains. See **History → Draw changes** for completed exchanges. Discord's original draw announcements remain unchanged.

## Raffle settings

Run `supabase/migrations/202612300007_schedule.sql` in the SQL Editor after 002 and any other installed updates. If enabling Discord for the first time later, reapply 007 after 004. Open **Raffle settings** as the admin once a second member joins.

The first date is editable before week one opens. The selected weekday controls subsequent draws. Start now opens week one immediately. Unlock next week releases just the next scheduled draw early for everyone. Advance mode lets each member draw one week ahead after the first unlock. Pausing suspends new draws and reminders while the calendar continues, so missed weeks are available on resume. Saved amounts and existing draws remain intact.

Discord checks every five minutes. The draw reminder follows the scheduled opening or 9 AM local time, whichever is later. Pending reminders run at 9 AM two days before the next deadline. The schedule activity panel shows the last 25 changes.

## Local verification

`npm test` runs the migration against in-memory PostgreSQL via PGlite with simulated Supabase identities. Hosted email delivery, Auth and PostgREST require a configured project for end-to-end testing.
